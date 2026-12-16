import Foundation
import Network
import Observation
import UserNotifications
import UIKit
import QuartzCore

/// Feel TV, as seen from the iPhone: the Apple TVs on the Wi-Fi where Feel TV is open, and the
/// one Feel is playing on. While connected, Feel TV plays the song (the iPhone sends it the file)
/// and the iPhone keeps every control; its own player runs silently in step so the screen,
/// record and lights stay as they are.
@MainActor
@Observable
final class FeelTVLink {
    static let shared = FeelTVLink()

    struct TV: Identifiable, Equatable {
        let name: String
        let endpoint: NWEndpoint
        /// Feel TV running in the Apple TV simulator on a Mac (for testing), not a real TV.
        let isSimulator: Bool
        var id: String { name }
        static func == (a: TV, b: TV) -> Bool { a.name == b.name }

        /// tvOS gives apps only the generic name "Apple TV"; when exactly one Apple TV is on
        /// the Wi-Fi, its own name (Mom's Room) comes from its AirPlay advert.
        @MainActor var displayName: String {
            let appleTVs = AirPlayDirectory.shared.devices.filter { $0.model.lowercased().hasPrefix("appletv") }
            if !isSimulator, appleTVs.count == 1 { return appleTVs[0].name }
            return name
        }
    }

    /// Feel TV is on the App Store. Until it is, the iPhone app never mentions it (the guide,
    /// the reminder to install it); the link itself still works with a Feel TV built from source.
    static let onAppStore = false

    /// Apple TVs with Feel TV open right now.
    private(set) var tvs: [TV] = []
    /// The Feel TV copying the iPhone's screen (connected by itself while both apps are open).
    private(set) var connected: TV?
    private(set) var connecting: TV?
    /// The sound plays on that TV (after a tap on Feel TV); otherwise on the iPhone.
    private(set) var soundOnTV = false

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var connection: NWConnection?
    /// Called when the sound should move to the TV (the player starts the song there).
    @ObservationIgnored var onSoundToTV: (() -> Void)?
    /// Called when the sound comes back to the iPhone (tap again, or the TV went away).
    @ObservationIgnored var onSoundBack: (() -> Void)?
    /// Called when a TV connects: send it everything the screen shows now.
    @ObservationIgnored var onMirrorStart: (() -> Void)?
    /// Called every 2 seconds while connected: the screen again, so the TV knows the link is up.
    @ObservationIgnored var onHeartbeat: (() -> Void)?
    /// A press on the Apple TV remote: toggle, back, forward, flip or loop.
    @ObservationIgnored var onRemote: ((String) -> Void)?

    func start() {
        guard browser == nil else { return }
        AirPlayDirectory.shared.start()
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: FeelTVService.type, domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let found: [TV] = results.compactMap { r in
                guard case let .service(name, _, _, _) = r.endpoint else { return nil }
                var sim = false
                if case let .bonjour(txt) = r.metadata { sim = txt.dictionary["sim"] == "1" }
                return TV(name: name, endpoint: r.endpoint, isSimulator: sim)
            }
            MainActor.assumeIsolated {
                guard let self else { return }
                // A real iPhone uses only real Apple TVs, and Feel in the iPhone simulator only
                // Feel TV in the Apple TV simulator, so a test never takes over someone's TV.
                #if targetEnvironment(simulator)
                let mine = found.filter { $0.isSimulator }
                #else
                let mine = found.filter { !$0.isSimulator }
                #endif
                self.tvs = mine.sorted { $0.name < $1.name }
                self.connectIfNeeded()
            }
        }
        b.start(queue: .main)
        browser = b
        // A dropped link heals itself: while Feel TV is listed and not connected, try again.
        retry = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.connectIfNeeded() }
        }
        heartbeat = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.connected != nil else { return }
                // Silent for 7 seconds: the link is dead even if iOS has not said so. Start again.
                if Date().timeIntervalSince(self.lastHeardFromTV) > 7 {
                    self.dropConnection()
                    self.connectIfNeeded()
                    return
                }
                self.askClock()
                self.onHeartbeat?()
            }
        }
    }

    // MARK: One clock for both devices

    /// Answers to "what does your clock say?": when asked (iPhone clock), how long the answer
    /// took, and the TV's clock minus the iPhone's as that answer puts it.
    @ObservationIgnored private var clockAnswers: [(asked: Double, took: Double, apart: Double)] = []
    /// The TV's clock minus the iPhone's, in seconds: from the quickest answer of the last 40
    /// seconds (the quicker the answer, the less the Wi-Fi could have bent it). Nil until Feel TV
    /// has answered (an older Feel TV never does, and is then started the old way).
    var clockApart: Double? {
        let now = CACurrentMediaTime()
        return clockAnswers.filter { now - $0.asked < 40 }.min { $0.took < $1.took }?.apart
    }
    /// How quick the quickest recent answer was, in seconds (the clock is known to half of it).
    var clockTook: Double? {
        let now = CACurrentMediaTime()
        return clockAnswers.filter { now - $0.asked < 40 }.map(\.took).min()
    }
    /// A moment on the iPhone's clock, as the TV's clock shows it.
    func tvClock(_ phoneTime: Double) -> Double? { clockApart.map { phoneTime + $0 } }
    /// How far off Feel TV found itself at the last check (seconds; its own report).
    @ObservationIgnored var lastTVDrift: Double?
    @ObservationIgnored var tvDriftReports = 0

    private func askClock() {
        guard let c = connection, connected != nil else { return }
        TVFrame.send(TVMessage(kind: .clock, t0: CACurrentMediaTime()), on: c)
    }

    private func clockAnswered(_ m: TVMessage, at now: Double) {
        guard let t0 = m.t0, let tv = m.at, now >= t0 else { return }
        let took = now - t0
        clockAnswers.append((t0, took, tv - (t0 + took / 2)))
        if clockAnswers.count > 40 { clockAnswers.removeFirst(clockAnswers.count - 40) }
    }

    @ObservationIgnored private var retry: Timer?
    @ObservationIgnored private var heartbeat: Timer?
    /// When Feel TV last said anything ("still here" every 2 seconds).
    @ObservationIgnored private var lastHeardFromTV = Date()

    /// Both apps open: connect by itself, so the TV copies the screen. An advert that briefly
    /// disappears (tvOS hides it while Feel TV is not in front) does not end a working link;
    /// only a broken connection does. A real Apple TV is preferred over the simulator.
    private func connectIfNeeded() {
        guard connecting == nil, let best = tvs.first else { return }
        if connected == nil {
            connect(best)
        } else if let c = connected, c.isSimulator, !best.isSimulator {
            connect(best)
        }
    }

    /// Tapping Feel TV: the sound moves to the TV, or (when already there) back to the iPhone.
    /// The TV keeps copying the screen either way.
    func toggle(_ tv: TV) {
        guard connected == tv else {
            pendingSound = true
            connect(tv)
            return
        }
        if soundOnTV {
            soundOnTV = false
            send(TVMessage(kind: .stop))
            onSoundBack?()
        } else {
            soundOnTV = true
            onSoundToTV?()
        }
    }

    /// The iPhone's sound left AirPlay for a Bluetooth device: Feel TV goes on playing the song
    /// itself, from the same place, while the iPhone plays on Bluetooth.
    func startAlong() {
        guard connected != nil, !soundOnTV else { return }
        soundOnTV = true
        onSoundToTV?()
    }

    /// The sound went back to AirPlay (or Feel TV's own copy is no longer wanted): Feel TV stops
    /// its copy, so the song is never heard twice from the same TV.
    func stopSound() {
        guard soundOnTV else { return }
        soundOnTV = false
        send(TVMessage(kind: .stop))
        onSoundBack?()
    }

    @ObservationIgnored private var pendingSound = false

    private func connect(_ tv: TV) {
        connection?.cancel()
        connected = nil
        connecting = tv
        // Keep-alive probes notice a link that died silently (TV asleep, out of Wi-Fi) within seconds.
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 4
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        let c = NWConnection(to: tv.endpoint, using: NWParameters(tls: nil, tcp: tcp))
        connection = c
        c.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.connection === c else { return }
                switch state {
                case .ready:
                    self.connecting = nil
                    self.lastHeardFromTV = Date()
                    self.connected = tv
                    #if targetEnvironment(simulator)
                    let kind = "simulator"
                    #else
                    let kind = "iphone"
                    #endif
                    self.send(TVMessage(kind: .hello, name: UIDevice.current.name, text: kind))
                    // Six quick questions about the TV's clock, so the first song starts in step.
                    self.clockAnswers = []
                    Task { @MainActor [weak self] in
                        for _ in 0..<6 {
                            self?.askClock()
                            try? await Task.sleep(for: .milliseconds(120))
                        }
                    }
                    self.onMirrorStart?()
                    if self.pendingSound {
                        self.pendingSound = false
                        self.soundOnTV = true
                        self.onSoundToTV?()
                    }
                case .failed, .cancelled:
                    self.connecting = nil
                    self.dropConnection()
                default: break
                }
            }
        }
        c.start(queue: .main)
        TVFrame.receive(on: c, frame: { [weak self] type, data in
            let now = CACurrentMediaTime()
            MainActor.assumeIsolated { self?.lastHeardFromTV = Date() }
            guard type == TVFrame.control, let m = try? JSONDecoder().decode(TVMessage.self, from: data) else { return }
            MainActor.assumeIsolated {
                switch m.kind {
                case .clock: self?.clockAnswered(m, at: now)
                case .sync:
                    self?.lastTVDrift = m.position
                    self?.tvDriftReports += 1
                case .remote: if let action = m.name { self?.onRemote?(action) }
                default: break
                }
            }
        }, closed: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.connection === c else { return }
                self.dropConnection()
            }
        })
    }

    /// The TV went away (Feel TV closed, or off the network): sound back on the iPhone.
    private func dropConnection() {
        connection?.cancel()
        connection = nil
        connected = nil
        pendingSound = false
        filmOnTV = nil
        clockAnswers = []
        if soundOnTV {
            soundOnTV = false
            onSoundBack?()
        }
    }

    func send(_ m: TVMessage) {
        guard let c = connection, connected != nil else { return }
        // Sound messages only while the TV plays the sound; the screen copy always.
        let sound: Set<TVMessage.Kind> = [.play, .pause, .seek, .loop, .volume, .load, .sync]
        if sound.contains(m.kind) && !soundOnTV { return }
        #if DEBUG
        if PlayerModel.quietTest, m.kind == .volume {
            TVFrame.send(TVMessage(kind: .volume, volume: 0), on: c)
            return
        }
        #endif
        TVFrame.send(m, on: c)
    }

    func sendSong(_ url: URL, name: String) {
        guard let c = connection, connected != nil, soundOnTV else { return }
        TVFrame.sendFile(url, name: name, on: c)
    }

    // MARK: The song's film

    /// The film Feel TV was sent on this connection (its name and size): it goes once.
    @ObservationIgnored private var filmOnTV: String?
    @ObservationIgnored private var filmRun = 0

    /// Sends the song's film to Feel TV, a piece at a time, so the TV can show it while the
    /// song keeps playing (the film has no sound of its own). `folder` is the Music Vault when
    /// the film lives in it: it is read while the folder's access is open.
    func sendFilm(_ url: URL, folder: URL?) {
        guard let c = connection, connected != nil else { return }
        let name = url.lastPathComponent
        filmRun += 1
        let run = filmRun
        Task.detached(priority: .userInitiated) { [weak self] in
            let scoped = folder.flatMap { url.path.hasPrefix($0.path) && $0.startAccessingSecurityScopedResource() ? $0 : nil }
            // An iCloud film may not be on the iPhone yet: a coordinated read brings it down.
            var err: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { _ in }
            let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
            guard size > 0, let handle = try? FileHandle(forReadingFrom: url) else {
                scoped?.stopAccessingSecurityScopedResource()
                return
            }
            let key = "\(name)|\(size)"
            await MainActor.run {
                guard let self, self.connection === c, self.filmRun == run, self.filmOnTV != key else {
                    try? handle.close()
                    scoped?.stopAccessingSecurityScopedResource()
                    return
                }
                self.filmOnTV = key
                TVFrame.send(TVMessage(kind: .film, name: name, size: size), on: c)
                TVFrame.stream(handle, type: TVFrame.film, on: c, keepGoing: { [weak self] in
                    MainActor.assumeIsolated { self?.connection === c && self?.filmOnTV == key }
                }, done: { [weak self] sent in
                    try? handle.close()
                    scoped?.stopAccessingSecurityScopedResource()
                    MainActor.assumeIsolated {
                        if !sent, self?.filmOnTV == key { self?.filmOnTV = nil }
                    }
                })
            }
        }
    }

    // MARK: Notices

    // MARK: The reminder to open Feel TV

    /// Sound was just sent to an AirPlay device. Five seconds later, if it went to an Apple TV
    /// and Feel TV is not open on the network, a notification suggests opening (or installing)
    /// it. The iPhone cannot tell "not installed" from "not open", so it says both.
    func remindIfAppleTVWithoutFeelTV(outputIcon: @escaping () -> String) {
        guard FeelTVLink.onAppStore else { return }
        Task {
            try? await Task.sleep(for: .seconds(5))
            let onAirPlay = AVAudioRouteCheck.isAirPlay
            let appleTVNearby = AirPlayDirectory.shared.devices.contains { $0.model.lowercased().hasPrefix("appletv") }
            let notAppleTV: Set<String> = ["homepod.fill", "homepod.mini.fill", "homepod.2.fill", "homepod.mini.2.fill",
                                           "homepod.and.homepodmini.fill", "hifispeaker.fill", "tv.fill",
                                           "desktopcomputer", "laptopcomputer", "headphones", "iphone"]
            guard onAirPlay, appleTVNearby, tvs.isEmpty, connected == nil, !notAppleTV.contains(outputIcon()) else { return }
            let center = UNUserNotificationCenter.current()
            guard await NotifyAsk.shared.allowed() else { return }
            let content = UNMutableNotificationContent()
            content.title = "Feel on your Apple TV"
            content.body = "Open Feel on your Apple TV to see the record and lights there. Not installed yet? Get Feel from the App Store on your Apple TV."
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "feel.tv.hint", content: content, trigger: nil))
        }
    }
}

import AVFoundation

enum AVAudioRouteCheck {
    static var isAirPlay: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }
}

/// Shows Feel's own notifications (the Feel TV hint) as banners even while Feel is open.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
