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
    /// Which lights are on in each row, as the iPhone shows them (nil: fill from the left).
    var masks: [Int]?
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
    /// The song is played as one long item: the song laid end to end many times (see
    /// `longItem`). On loop the player simply runs on into the next copy, with no hand-over
    /// between items, so the TV keeps its exact place against the iPhone over the song's end
    /// (two items in a queue lost a fifth of a second there when started for a set moment).
    @ObservationIgnored private let player: AVQueuePlayer = {
        let p = AVQueuePlayer()
        // The sound starts at the exact moment asked for (see `schedule`), never "when ready".
        p.automaticallyWaitsToMinimizeStalling = false
        p.actionAtItemEnd = .pause
        return p
    }()
    /// The song's own length, and how many copies of it the playing item holds.
    @ObservationIgnored private var duration: Double = 0
    @ObservationIgnored private var durationTime = CMTime.zero
    @ObservationIgnored private var copies = 1
    @ObservationIgnored private var songItem: AVPlayerItem?
    /// Where the song is: the player's time within the copy it is in.
    private var place: Double {
        let t = player.currentTime().seconds
        guard t.isFinite else { return current }
        return duration > 0 ? t.truncatingRemainder(dividingBy: duration) : t
    }
    /// This TV's clock, in seconds (the clock AVPlayer times its sound by).
    private static var clock: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
    @ObservationIgnored private var file: FileHandle?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var expected = 0
    @ObservationIgnored private var received = 0
    @ObservationIgnored private var ready = false
    /// A play request that arrived before the song finished arriving: where, and when it was asked.
    @ObservationIgnored private var pendingPlay: (position: Double, asked: Date, at: Double?)?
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
                self.clearFilm()
                self.stop()
            }
        })
    }

    private func handle(type: UInt8, data: Data) {
        lastHeard = Date()
        if type == TVFrame.film {
            filmFile?.write(data)
            filmReceived += data.count
            let p = filmExpected > 0 ? Double(filmReceived) / Double(filmExpected) : 0
            if p - filmProgress >= 0.01 || p >= 1 { filmProgress = min(p, 1) }
            if filmReceived >= filmExpected, filmExpected > 0 { finishFilm() }
            return
        }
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
            let asked = (position: m.position ?? 0, asked: Date(), at: m.at)
            if ready { startAfterLight(asked) } else { pendingPlay = asked }
        case .pause:
            pendingPlay = nil
            playToken += 1
            player.pause()
            if let p = m.position { seek(p) }
            isPlaying = false
            updateIdle()
        case .seek:
            guard let p = m.position else { break }
            if isPlaying, let at = m.at { schedule(position: p, at: at) } else { seek(p) }
        case .loop:
            loop = m.loop ?? false
            applyLoopEnd()
        case .clock:
            // Answered at once: the iPhone works out how far the two clocks are apart.
            if let c = connection { TVFrame.send(TVMessage(kind: .clock, at: Self.clock, t0: m.t0), on: c) }
        case .sync:
            guard isPlaying, let p = m.position, let at = m.at else { break }
            // Where the song should be now against where it is; over a looped song's end the
            // shorter way round counts.
            var off = place - (p + (Self.clock - at))
            if duration > 0 {
                off = off.truncatingRemainder(dividingBy: duration)
                if off > duration / 2 { off -= duration }
                if off < -duration / 2 { off += duration }
            }
            if let c = connection { TVFrame.send(TVMessage(kind: .sync, position: off), on: c) }
            // Out of line by more than 12 ms (clocks drift a little over minutes): step back.
            if abs(off) > 0.012 { schedule(position: p, at: at) }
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
            masks = m.mirror?.masks
        case .note:
            if (m.text ?? "") != note { noteScroll = 0 }
            note = m.text ?? ""
        case .grid:
            grid = m.grid ?? []
        case .hello:
            phoneIsReal = m.text == "iphone"
        case .film:
            beginFilm(name: m.name ?? "", size: m.size ?? 0)
        case .remote:
            break
        }
    }

    // MARK: The song's film

    /// The iPhone has the song's film open (its screen was pulled down): this TV shows it too.
    var showFilm: Bool { mirror?.film == true }
    /// The film, once all of it has arrived from the iPhone. It has no sound: the song goes on
    /// playing wherever it plays, and the film keeps to the song's time.
    var filmURL: URL?
    /// How much of the film has arrived, 0…1.
    var filmProgress: Double = 0
    @ObservationIgnored private var filmFile: FileHandle?
    @ObservationIgnored private var filmTemp: URL?
    @ObservationIgnored private var filmExpected = 0
    @ObservationIgnored private var filmReceived = 0

    private func beginFilm(name: String, size: Int) {
        clearFilm()
        guard size > 0 else { return }
        let ext = (name as NSString).pathExtension.isEmpty ? "mp4" : (name as NSString).pathExtension
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("feeltv-film-\(UUID().uuidString).\(ext)")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        filmFile = try? FileHandle(forWritingTo: url)
        filmTemp = url
        filmExpected = size
    }

    private func finishFilm() {
        try? filmFile?.close()
        filmFile = nil
        filmURL = filmTemp
    }

    private func clearFilm() {
        try? filmFile?.close()
        filmFile = nil
        filmURL = nil
        if let old = filmTemp { try? FileManager.default.removeItem(at: old) }
        filmTemp = nil
        filmExpected = 0
        filmReceived = 0
        filmProgress = 0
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
        player.removeAllItems()
        songItem = nil
        duration = 0
        durationTime = .zero
        copies = 1
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        // The playing item reached its end: the song's end off loop, or (hours in) the last copy.
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let ended = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, let ended, ended === self.songItem else { return }
                self.reachedEnd()
            }
        }
        Task.detached(priority: .utility) { [weak self] in
            let loud = FrequencyMap.envelope(url: url, rate: 50)
            await MainActor.run { self?.envelope = loud }
        }
        Task { [weak self] in
            let long = await Self.longItem(url)
            guard let self, self.fileURL == url else { return }
            self.songItem = long.item
            self.duration = long.length.seconds
            self.durationTime = long.length
            self.copies = long.copies
            self.player.insert(long.item, after: nil)
            self.applyLoopEnd(at: 0)
            self.ready = true
            if let p = self.pendingPlay {
                self.pendingPlay = nil
                self.startAfterLight(p)
            }
        }
    }

    /// The song laid end to end, for about three hours of playing: one item, one timeline, so
    /// a loop is only the player running on. Opened with exact timing (see `SongItem`). A file
    /// that cannot be laid out this way plays as it is, and starts again at its end.
    private static func longItem(_ url: URL) async -> (item: AVPlayerItem, length: CMTime, copies: Int) {
        let asset = SongItem.asset(url)
        let whole = (try? await asset.load(.duration)) ?? .zero
        guard whole.seconds.isFinite, whole.seconds > 0.5,
              let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let range = try? await track.load(.timeRange),
              abs(range.start.seconds) < 0.001, range.duration.seconds > 0.5 else {
            return (AVPlayerItem(asset: asset), whole.seconds.isFinite ? whole : .zero, 1)
        }
        let length = range.duration
        let comp = AVMutableComposition()
        guard let into = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            return (AVPlayerItem(asset: asset), length, 1)
        }
        let n = min(max(Int(3 * 3600 / length.seconds), 2), 600)
        var made = 0
        for i in 0..<n {
            do {
                try into.insertTimeRange(range, of: track, at: CMTimeMultiply(length, multiplier: Int32(i)))
                made += 1
            } catch { break }
        }
        guard made >= 2 else { return (AVPlayerItem(asset: asset), length, 1) }
        return (AVPlayerItem(asset: comp), length, made)
    }

    /// On loop the long item runs on through its copies; off loop it ends where the copy being
    /// played ends (`at`: the player's time, when it was just moved there).
    private func applyLoopEnd(at time: Double? = nil) {
        guard let item = songItem, duration > 0 else { return }
        player.actionAtItemEnd = .pause
        if loop, copies > 1 {
            item.forwardPlaybackEndTime = .invalid
        } else {
            let t = time ?? player.currentTime().seconds
            let k = min(max(Int(((t.isFinite ? t : 0) + 0.001) / duration), 0), copies - 1)
            item.forwardPlaybackEndTime = CMTimeMultiply(durationTime, multiplier: Int32(k + 1))
        }
    }

    /// How long the light takes (up from the bottom, then the flare).
    static let lightLength: TimeInterval = 1.3

    /// Plays once the light has finished, from where the iPhone's song is by then (it keeps
    /// running silently on the iPhone, so both stay in step).
    private func startAfterLight(_ p: (position: Double, asked: Date, at: Double?)) {
        playToken += 1
        let token = playToken
        let wait = playNotBefore.timeIntervalSinceNow
        guard wait > 0 else { play(p); return }
        Task {
            try? await Task.sleep(for: .seconds(wait))
            guard token == playToken else { return }
            play(p)
        }
    }

    private func play(_ p: (position: Double, asked: Date, at: Double?)) {
        try? AVAudioSession.sharedInstance().setActive(true)
        if let at = p.at {
            schedule(position: p.position, at: at)
        } else {
            // An iPhone that does not send the moment (an older Feel): from where its song is by now.
            seek(p.position + Date().timeIntervalSince(p.asked))
            player.play()
        }
        isPlaying = true
        startTimer()
        updateIdle()
    }

    /// Plays so that the song is at `position` at the moment `at` on this TV's clock: the sound
    /// is handed to the player for a moment a fifth of a second from now, with the place the
    /// song will have reached by then. How long the message took to arrive, and how long the
    /// player takes to find the place, no longer matter.
    private func schedule(position: Double, at: Double) {
        var start = Self.clock + 0.2
        var place = position + (start - at)
        if loop, duration > 0 {
            place = place.truncatingRemainder(dividingBy: duration)
            if place < 0 { place += duration }
        } else if place < 0 {
            // Before the song's beginning: it begins that much later.
            start -= place
            place = 0
        }
        if duration > 0, place >= duration { return }
        if let item = player.currentItem, item.status == .readyToPlay {
            player.setRate(1, time: CMTime(seconds: place, preferredTimescale: 48000),
                           atHostTime: CMTime(seconds: start, preferredTimescale: 1_000_000_000))
        } else {
            seek(place)
            player.play()
        }
        applyLoopEnd(at: place)
        current = place
    }

    private func seek(_ t: Double) {
        player.seek(to: CMTime(seconds: t, preferredTimescale: 48000), toleranceBefore: .zero, toleranceAfter: .zero)
        applyLoopEnd(at: t)
        current = t
    }

    private func reachedEnd() {
        if loop {
            // The last copy ended (hours in), or a file that plays as it is: from the start.
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            applyLoopEnd(at: 0)
            player.play()
        } else {
            isPlaying = false
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            applyLoopEnd(at: 0)
            current = 0
            updateIdle()
        }
    }

    private func stop() {
        player.pause()
        player.removeAllItems()
        songItem = nil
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
        current = place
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
        masks = nil
        let ph = beatStart > 0 && isPlaying ? (now - beatStart) / beatLen : 1
        let next: [Int] = ph >= 1 ? [0, 0, 0] : [
            ph < 0.5 ? 6 : 0,
            ph < 0.5 ? 3 : 6,
            ph < 1.0 / 3 ? 2 : (ph < 2.0 / 3 ? 4 : 6),
        ]
        if next != lit { lit = next }
    }
}
