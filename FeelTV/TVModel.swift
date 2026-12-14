import AVFoundation
import Network
import Observation
import QuartzCore
import UIKit

/// Feel TV's player. While the app is open it waits on the local network for Feel on an
/// iPhone; the iPhone sends the song and the controls, and the TV plays it, turns the record
/// and blinks the lights on the beat (the same way the iPhone app does).
@MainActor
@Observable
final class TVModel {
    var track = ""
    var isPlaying = false
    /// Goes up each time the light from the iPhone arrives: the screen glows.
    /// How far the note side is scrolled: 0 top, 1 bottom. The iPhone's scrolling and the
    /// remote's up and down both move it.
    var noteScroll: Double = 0
    /// The note side's scrollable height in points, set by the view; the remote steps by it.
    @ObservationIgnored var noteMax: CGFloat = 0
    var glow = 0 { didSet { lastGlow = Date() } }
    @ObservationIgnored private var lastGlow = Date.distantPast
    /// The fresh-start light plays 2 s after launch; no second light right on top of it.
    @ObservationIgnored private let startedAt = Date()
    /// The linked phone said it is a real iPhone (not the simulator).
    @ObservationIgnored private var phoneIsReal = false
    /// The first song's light has played; it plays once per fresh start.
    @ObservationIgnored private var songLightPlayed = false
    /// Seconds into the song, for the turning record.
    var current: TimeInterval = 0
    /// The three rows of lights, as in the iPhone's Volume card.
    var lit: [Int] = [0, 0, 0]
    var phoneConnected = false
    /// The iPhone's screen while both apps are open; nil when no iPhone is connected.
    var mirror: MirrorState?
    /// When `mirror` arrived (the position counts on from then while playing).
    var mirrorAt = Date()
    var note = ""
    var grid: [[Int]] = []
    /// When anything last arrived from the iPhone; updates that stop mean the link is down.
    var lastHeard = Date()

    /// Seconds into the song as the iPhone shows it now.
    func mirrorPosition(at now: Date) -> Double {
        guard let m = mirror else { return current }
        // While this TV plays the sound, its own player is the clock.
        if isPlaying { return current }
        let p = m.position + (m.isPlaying ? now.timeIntervalSince(mirrorAt) : 0)
        return m.duration > 0 ? min(p, m.duration) : p
    }

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var file: FileHandle?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var expected = 0
    @ObservationIgnored private var received = 0
    @ObservationIgnored private var ready = false
    /// A play request that arrived before the song finished arriving: where, and when it was asked.
    @ObservationIgnored private var pendingPlay: (position: Double, asked: Date)?
    /// This TV plays the sound (from the first song the iPhone hands over until it takes it back).
    @ObservationIgnored private var soundSession = false
    /// The music waits for the light to finish when the TV starts playing.
    @ObservationIgnored private var playNotBefore = Date.distantPast
    @ObservationIgnored private var playToken = 0
    @ObservationIgnored private var loop = false
    @ObservationIgnored private var envelope: [Float] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    // Beat detection, as in the iPhone app.
    @ObservationIgnored private var avg: Float = 0
    @ObservationIgnored private var dev: Float = 0
    @ObservationIgnored private var lastBeat: TimeInterval = 0
    @ObservationIgnored private var beatStart: TimeInterval = 0
    @ObservationIgnored private var beatLen: TimeInterval = 0.5

    init() {
        UIApplication.shared.isIdleTimerDisabled = true
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        start()
        // "Still here", every 2 seconds: the iPhone notices a link tvOS killed in the background
        // (it gets no error for minutes) and connects again.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let c = self.connection, self.phoneConnected else { return }
                TVFrame.send(TVMessage(kind: .hello, name: UIDevice.current.name), on: c)
            }
        }
    }

    /// Announces Feel TV on the local network under the Apple TV's name. A copy running in the
    /// simulator says so, so the iPhone prefers a real Apple TV.
    private func start() {
        listener?.cancel()
        guard let l = try? NWListener(using: .tcp) else { return }
        #if targetEnvironment(simulator)
        let txt = NWTXTRecord(["sim": "1"])
        #else
        let txt = NWTXTRecord(["sim": "0"])
        #endif
        l.service = NWListener.Service(name: UIDevice.current.name, type: FeelTVService.type, domain: nil, txtRecord: txt)
        l.newConnectionHandler = { [weak self] c in
            MainActor.assumeIsolated { self?.accept(c) }
        }
        l.start(queue: .main)
        listener = l
    }

    /// Back in front after AirPlay, the Home Screen or sleep: listen again if tvOS closed the
    /// listener, and forget a screen copy that is no longer coming.
    func becameActive() {
        updateIdle()
        if listener?.state != .ready { start() }
        if let c = connection, c.state != .ready {
            c.cancel()
            connection = nil
            phoneConnected = false
        }
        if connection == nil { mirror = nil }
    }

    /// A press on the Apple TV remote goes to the iPhone, which stays in charge of the song, so
    /// both screens change together.
    /// Up and down on the remote: on the note side they scroll the note (up at the top turns the
    /// card back); on the player side they turn the card over.
    func move(down: Bool) {
        guard mirror?.flipped == true, noteMax > 0 else { remote("flip"); return }
        if !down && noteScroll <= 0.001 { remote("flip"); return }
        let step = 320 / noteMax
        noteScroll = min(max(noteScroll + (down ? step : -step), 0), 1)
    }

    func remote(_ action: String) {
        guard let c = connection, phoneConnected else { return }
        TVFrame.send(TVMessage(kind: .remote, name: action), on: c)
    }

    private func accept(_ c: NWConnection) {
        // One iPhone at a time: while a real iPhone is linked and still talking (heard in the
        // last 5 seconds), any other is turned away. A simulator, or an older Feel that does not
        // say what it is, gives way to the newcomer. Two phones taking turns made the screen
        // jump between them every second or two.
        if let current = connection, current.state == .ready, phoneIsReal,
           Date().timeIntervalSince(lastHeard) < 5 {
            c.cancel()
            return
        }
        phoneIsReal = false
        connection?.cancel()
        connection = c
        c.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.connection === c else { return }
                switch state {
                case .ready:
                    self.phoneConnected = true
                    TVFrame.send(TVMessage(kind: .hello, name: UIDevice.current.name), on: c)
                case .failed, .cancelled:
                    self.phoneConnected = false
                default: break
                }
            }
        }
        c.start(queue: .main)
        TVFrame.receive(on: c, frame: { [weak self] type, data in
            MainActor.assumeIsolated { self?.handle(type: type, data: data) }
        }, closed: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.connection === c else { return }
                self.phoneConnected = false
                self.mirror = nil
                self.stop()
            }
        })
    }

    private func handle(type: UInt8, data: Data) {
        lastHeard = Date()
        if type == TVFrame.chunk {
            file?.write(data)
            received += data.count
            if received >= expected, expected > 0 { finishFile() }
            return
        }
        guard let m = try? JSONDecoder().decode(TVMessage.self, from: data) else { return }
        switch m.kind {
        case .glow:
            glow += 1
        case .load:
            // The sound comes to this TV: the light plays first, here, then the music.
            if !soundSession {
                soundSession = true
                glow += 1
                playNotBefore = Date().addingTimeInterval(TVModel.lightLength)
            }
            beginFile(name: m.name ?? "", size: m.size ?? 0)
        case .play:
            let asked = (position: m.position ?? 0, asked: Date())
            if ready { startAfterLight(asked) } else { pendingPlay = asked }
        case .pause:
            pendingPlay = nil
            playToken += 1
            player.pause()
            if let p = m.position { seek(p) }
            isPlaying = false
            updateIdle()
        case .seek:
            if let p = m.position { seek(p) }
        case .loop:
            loop = m.loop ?? false
        case .volume:
            player.volume = min(max(m.volume ?? 1, 0), 1)
        case .stop:
            soundSession = false
            stop()
        case .mirror:
            // The first song from the iPhone: the light plays here once (AirPlay brings the sound
            // a second or two later, so the light leads it). Never again until Feel TV is opened
            // fresh: over AirPlay the iPhone's play state flickers while it buffers, which made
            // the light repeat every second or two.
            if !songLightPlayed, let new = m.mirror, new.isPlaying, !soundSession,
               Date().timeIntervalSince(lastGlow) > 2, Date().timeIntervalSince(startedAt) > 2.5 {
                songLightPlayed = true
                glow += 1
            }
            if let s = m.mirror?.noteScroll, s != mirror?.noteScroll { noteScroll = s }
            mirror = m.mirror
            mirrorAt = Date()
            if let lights = m.mirror?.lit { lit = lights }
        case .note:
            if (m.text ?? "") != note { noteScroll = 0 }
            note = m.text ?? ""
        case .grid:
            grid = m.grid ?? []
        case .hello:
            phoneIsReal = m.text == "iphone"
        case .remote:
            break
        }
    }

    // MARK: The song

    private func beginFile(name: String, size: Int) {
        player.pause()
        isPlaying = false
        ready = false
        pendingPlay = nil
        try? file?.close()
        if let old = fileURL { try? FileManager.default.removeItem(at: old) }
        let ext = (name as NSString).pathExtension.isEmpty ? "mp3" : (name as NSString).pathExtension
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("feeltv-\(UUID().uuidString).\(ext)")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        file = try? FileHandle(forWritingTo: url)
        fileURL = url
        expected = size
        received = 0
        track = name
        current = 0
        lit = [0, 0, 0]
        envelope = []
    }

    private func finishFile() {
        try? file?.close()
        file = nil
        guard let url = fileURL else { return }
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reachedEnd() }
        }
        ready = true
        Task.detached(priority: .utility) { [weak self] in
            let loud = FrequencyMap.envelope(url: url, rate: 50)
            await MainActor.run { self?.envelope = loud }
        }
        if let p = pendingPlay {
            pendingPlay = nil
            startAfterLight(p)
        }
    }

    /// How long the light takes (up from the bottom, then the flare).
    static let lightLength: TimeInterval = 1.3

    /// Plays once the light has finished, from where the iPhone's song is by then (it keeps
    /// running silently on the iPhone, so both stay in step).
    private func startAfterLight(_ p: (position: Double, asked: Date)) {
        playToken += 1
        let token = playToken
        let wait = playNotBefore.timeIntervalSinceNow
        guard wait > 0 else { play(from: p.position + Date().timeIntervalSince(p.asked)); return }
        Task {
            try? await Task.sleep(for: .seconds(wait))
            guard token == playToken else { return }
            play(from: p.position + Date().timeIntervalSince(p.asked))
        }
    }

    private func play(from position: Double) {
        seek(position)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
        isPlaying = true
        startTimer()
        updateIdle()
    }

    private func seek(_ t: Double) {
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        current = t
    }

    private func reachedEnd() {
        if loop {
            player.seek(to: .zero)
            player.play()
        } else {
            isPlaying = false
            player.seek(to: .zero)
            current = 0
            updateIdle()
        }
    }

    private func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        ready = false
        track = ""
        current = 0
        lit = [0, 0, 0]
        timer?.invalidate()
        timer = nil
        updateIdle()
    }

    /// The Apple TV never dims or sleeps while Feel TV is open, playing or not.
    private func updateIdle() {
        UIApplication.shared.isIdleTimerDisabled = true
    }

    // MARK: Lights on the beat

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        let t = player.currentTime().seconds
        if t.isFinite { current = t }
        let now = CACurrentMediaTime()
        if isPlaying, !envelope.isEmpty {
            let i = Int(current * 50)
            let level = i >= 0 && i < envelope.count ? envelope[i] : 0
            let beat = level > avg + dev * 1.4 && level > 0.12 && now - lastBeat > 0.28
            avg = avg * 0.95 + level * 0.05
            dev = dev * 0.95 + abs(level - avg) * 0.05
            if beat {
                if lastBeat > 0 {
                    let gap = now - lastBeat
                    if gap > 0.25 && gap < 1.5 { beatLen = beatLen * 0.6 + gap * 0.4 }
                }
                lastBeat = now
                beatStart = now
            }
        }
        // Lights come from the iPhone while its updates arrive; otherwise from this TV's own sound.
        guard mirror == nil || Date().timeIntervalSince(lastHeard) > 2 else { return }
        let ph = beatStart > 0 && isPlaying ? (now - beatStart) / beatLen : 1
        let next: [Int] = ph >= 1 ? [0, 0, 0] : [
            ph < 0.5 ? 6 : 0,
            ph < 0.5 ? 3 : 6,
            ph < 1.0 / 3 ? 2 : (ph < 2.0 / 3 ? 4 : 6),
        ]
        if next != lit { lit = next }
    }
}
