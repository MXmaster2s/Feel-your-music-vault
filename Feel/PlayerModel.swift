import AVFoundation
import UIKit
import MediaPlayer
import Observation
import QuartzCore
import MediaAccessibility
import WidgetKit

/// Plays one track, reads the note beside it, and drives the three rows of lights.
@MainActor
@Observable
final class PlayerModel {
    /// The one player: the app's screen, the widget and the Live Activity all drive this.
    static let shared = PlayerModel()
    /// Goes up when the sound moves to an AirPlay device; the screen sends a light to the island.
    var airPlayArrivals = 0
    var trackName = "No track" { didSet { if trackName != oldValue { updateLive() } } }
    var lyrics = ""
    /// The "Rebuilding Feel" guide, shown on the back at launch until a song plays or is picked.
    var guide = ""
    var hasPlayed = false
    /// What the back of the card shows: the guide until a song's note is picked or the song first
    /// plays, then the .md with the song's name, whole. It is never cleared when Play is pressed.
    var showGuide = true
    var revealedWords = 0
    var backText: String {
        if lyrics.isEmpty || (showGuide && !hasPlayed) { return guide.isEmpty ? lyrics : guide }
        return lyrics
    }
    /// While the song plays, this many words of the note are lit, one more per light loop (beat);
    /// nil shows the whole note lit.
    var litWords: Int? { hasPlayed && !lyrics.isEmpty ? revealedWords : nil }
    @ObservationIgnored private var lastWordAt: TimeInterval = 0
    /// When each word of the note is sung, in seconds, from a .lrc file with the song's name
    /// (see `TimedLyrics`). Empty: no timing is known, and one word lights per beat.
    @ObservationIgnored private var wordTimes: [Double] = []
    /// The words follow the singing (a .lrc is beside the song), not the beat.
    var wordsAreTimed = false
    private func setNote(_ text: String, times: [Double] = []) {
        lyrics = text
        wordTimes = times
        wordsAreTimed = !times.isEmpty
        revealedWords = 0
    }
    /// Words sung by `t`: the last word whose time has come (binary search).
    private func wordsSung(by t: Double) -> Int {
        var lo = 0, hi = wordTimes.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if wordTimes[mid] <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    var isPlaying = false { didSet { if isPlaying != oldValue { updateLive() } } }
    /// A Play/Pause press still reaching the speaker (AirPlay to an Apple TV takes seconds):
    /// the button's border fills over `length` seconds and disappears once the sound has changed.
    struct Press: Equatable {
        var start: Date
        var length: TimeInterval
        /// Pausing: the ring runs backwards, the song being taken back from the speaker.
        var reverse = false
    }
    var press: Press? { didSet { if press != oldValue { updateLive() } } }
    @ObservationIgnored private var pressID = 0
    var current: TimeInterval = 0
    var duration: TimeInterval = 0
    /// The goals set on the back of the card: up to two, 100 characters each, kept between
    /// launches, shown as cards one below the other. Setting one puts the current song on loop:
    /// the music plays until the goals are done.
    var goals: [String] = PlayerModel.loadGoals() {
        didSet {
            UserDefaults.standard.set(goals, forKey: "feel.goals")
            if goals != oldValue { saveGoalsForWidget() }
        }
    }
    /// The goals widget on the Home Screen and Lock Screen shows the same goals.
    private func saveGoalsForWidget() {
        FeelShared.saveGoals(goals)
        WidgetCenter.shared.reloadTimelines(ofKind: FeelShared.goalsWidgetKind)
    }
    static let goalLimit = 100
    static let maxGoals = 2
    /// The first goal (older code paths and the Live Activity read one goal).
    var goal: String { goals.first ?? "" }
    private static func loadGoals() -> [String] {
        if let g = UserDefaults.standard.stringArray(forKey: "feel.goals") { return g }
        // From 2.0 builds before two goals: the single goal moves over.
        let one = UserDefaults.standard.string(forKey: "feel.goal") ?? ""
        return one.isEmpty ? [] : [one]
    }
    /// Goes up each time the song reaches its end (and starts again on loop).
    var loopsCompleted = 0
    /// A goal set before the current one: the list under step 3, newest first.
    struct PastGoal: Codable, Identifiable, Hashable {
        var id = UUID()
        var text: String
        var date: Date
        /// Marked done with the current goal card's done button (nil or false: replaced by a new goal).
        var done: Bool? = nil
        /// What was written about the goal while it was being worked on. Never changed again.
        var details: String? = nil
    }
    /// What is written about each current goal (its details), by the goal's text. A goal that
    /// is done takes its details with it to the past goals, where nothing can be changed.
    var goalDetails: [String: String] = (UserDefaults.standard.dictionary(forKey: "feel.goalDetails") as? [String: String]) ?? [:] {
        didSet { UserDefaults.standard.set(goalDetails, forKey: "feel.goalDetails") }
    }
    /// Short on purpose: a goal's details stay one small page.
    static let detailLimit = 500
    func setDetails(_ text: String, for goal: String) {
        guard goals.contains(goal) else { return }
        let t = String(text.prefix(Self.detailLimit))
        let empty = t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if goalDetails[goal] != (empty ? nil : t) { goalDetails[goal] = empty ? nil : t }
    }
    var pastGoals: [PastGoal] = (UserDefaults.standard.data(forKey: "feel.pastGoals")
        .flatMap { try? JSONDecoder().decode([PastGoal].self, from: $0) }) ?? [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(pastGoals), forKey: "feel.pastGoals") }
    }
    func removePastGoal(_ g: PastGoal) { pastGoals.removeAll { $0.id == g.id } }
    /// A goal is done: it joins the past goals, marked done, and its place is free.
    func completeGoal(_ text: String) {
        guard let i = goals.firstIndex(of: text) else { return }
        goals.remove(at: i)
        let details = goalDetails.removeValue(forKey: text)
        pastGoals.insert(PastGoal(text: text, date: Date(), done: true, details: details), at: 0)
        if pastGoals.count > 50 { pastGoals.removeLast(pastGoals.count - 50) }
    }

    /// Adds a goal (while fewer than two are set) and puts the song on loop.
    @discardableResult
    func addGoal(_ text: String) -> Bool {
        let t = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.goalLimit))
        guard !t.isEmpty, goals.count < Self.maxGoals, !goals.contains(t) else { return false }
        goals.append(t)
        loop = true
        return true
    }

    var loop = false {
        didSet {
            guard loop != oldValue else { return }
            syncLoopQueue()
            updateLive()
            FeelTVLink.shared.send(TVMessage(kind: .loop, loop: loop))
        }
    }
    /// The iPhone's volume, so it is the volume of whatever Feel plays on (speaker, headphones,
    /// Apple TV, HomePod). The player itself stays at full.
    var volume: Float = 0.9 {
        didSet {
            if FeelTVLink.shared.soundOnTV {
                FeelTVLink.shared.send(TVMessage(kind: .volume, volume: volume))
            } else if !volumeFromSystem {
                SystemVolume.shared.set(volume)
            }
            if Int((volume * 10).rounded()) != Int((oldValue * 10).rounded()) { updateLive() }
        }
    }
    @ObservationIgnored private var volumeFromSystem = false
    @ObservationIgnored private var volumeObserver: NSKeyValueObservation?

    /// Volume buttons, Control Center or the device itself changed the volume: the line follows.
    private func systemVolumeChanged(_ v: Float) {
        guard abs(v - volume) > 0.004 else { return }
        volumeFromSystem = true
        volume = v
        volumeFromSystem = false
    }
    var hasLoaded = false
    /// The audio files of the opened folder, listed by the "Pick an MP3 file" button.
    var folderTracks: [URL] = [] { didSet { if folderTracks.isEmpty != oldValue.isEmpty { updateLive() } } }
    var currentTrack: URL?
    /// Where the sound is going right now (iPhone speaker, AirPods, a Bluetooth speaker…).
    var outputName = "iPhone"

    // MARK: Feel TV plays along

    /// The iPhone's sound goes to a Bluetooth device. With Feel TV playing the song too, both
    /// play together (iOS sends an app's sound to one output only, so the Apple TV plays its
    /// own copy through Feel TV).
    var onBluetooth: Bool {
        #if DEBUG
        // The simulator has no Bluetooth: `-pretendBluetooth` lets Feel TV's play-along be tested there.
        if Self.pretendBluetooth { return true }
        #endif
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains {
            [.bluetoothA2DP, .bluetoothLE, .bluetoothHFP].contains($0.portType)
        }
    }
    #if DEBUG
    static let pretendBluetooth = CommandLine.arguments.contains("-pretendBluetooth")
    /// `-quietTest`: the self-tests run without a sound from the iPhone or Feel TV.
    static let quietTest = CommandLine.arguments.contains("-quietTest")
    #endif
    /// The same, kept for the screen (set whenever the route is read).
    var bluetoothNow = false
    /// The last card shows Feel TV's delay: both devices play, or they just started to.
    var delayOnCard: Bool { (FeelTVLink.shared.soundOnTV && bluetoothNow) || showTVDelay }

    // For DelayListener: the song's file and exact place, and the iPhone's own sound off and on.
    var songFile: URL? { playFile }
    var exactPosition: Double { player.map { Self.seconds($0.currentTime()) } ?? current }
    func muteOwnSound(_ muted: Bool) { player?.volume = muted ? 0 : 1 }
    /// Feel TV and the iPhone's Bluetooth device both play the song.
    var playsAlong: Bool { FeelTVLink.shared.soundOnTV && onBluetooth }
    /// How far Feel TV plays behind the iPhone, in milliseconds, 1 ms steps: above 0 the TV
    /// waits (a Bluetooth speaker is late), below 0 it plays ahead (a TV or sound bar that is
    /// itself late). Three seconds either way.
    static let tvDelayRange = -3000...3000
    var tvDelayMs: Int = min(max(UserDefaults.standard.object(forKey: "feel.tvDelayMs") as? Int ?? 150,
                                 PlayerModel.tvDelayRange.lowerBound), PlayerModel.tvDelayRange.upperBound) {
        didSet {
            // Never assign tvDelayMs in here: in an @Observable class a property set inside its
            // own didSet calls didSet again, without end (the crash in build 9). Changes come
            // through setTVDelay and nudgeTVDelay, which keep the value in range.
            guard tvDelayMs != oldValue else { return }
            UserDefaults.standard.set(tvDelayMs, forKey: "feel.tvDelayMs")
            sendTVDelaySoon()
        }
    }
    /// Moves Feel TV's delay by `ms` milliseconds, staying in range.
    func nudgeTVDelay(_ ms: Int) { setTVDelay(tvDelayMs + ms) }
    /// Sets Feel TV's delay, staying in range.
    func setTVDelay(_ ms: Int) {
        let next = min(max(ms, Self.tvDelayRange.lowerBound), Self.tvDelayRange.upperBound)
        if next != tvDelayMs { tvDelayMs = next }
    }
    @ObservationIgnored private var delaySend: Task<Void, Never>?
    /// Heard almost at once: Feel TV moves to the new distance from the iPhone. While the dial
    /// turns, the TV is told at most eight times a second (each telling is a small jump in its
    /// sound), and always once more when the dial stops.
    private func sendTVDelaySoon() {
        guard delaySend == nil else { return }
        delaySend = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self else { return }
            self.delaySend = nil
            if self.playsAlong, self.isPlaying { FeelTVLink.shared.send(self.tvMoment(.seek)) }
        }
    }
    /// When the song was last heard playing, and when the sound last went by AirPlay.
    @ObservationIgnored private var lastHeardPlaying = Date.distantPast
    @ObservationIgnored private var lastAirPlayAt = Date.distantPast
    @ObservationIgnored private var userPausedAt = Date.distantPast

    /// Feel TV plays its own copy along with the iPhone's Bluetooth device, and the last card
    /// shows the delay until it is set. Also from the Feel TV button while on Bluetooth.
    func playAlongNow() {
        let link = FeelTVLink.shared
        guard link.connected != nil else { return }
        if link.soundOnTV { startOnTV() } else { link.startAlong() }
        showTVDelay = true
    }

    /// Feel TV and Bluetooth just started playing together: the last card shows the delay until
    /// it is set with the tick.
    var showTVDelay = false
    /// Where Feel TV should be when the iPhone is at `t`: behind (or ahead) by the delay while
    /// both play. On loop the place wraps round the song's end, as the song itself does.
    func tvPosition(_ t: Double) -> Double {
        guard playsAlong else { return t }
        let p = t - Double(tvDelayMs) / 1000
        guard loop, duration > 0 else { return p }
        let m = p.truncatingRemainder(dividingBy: duration)
        return m < 0 ? m + duration : m
    }
    /// On loop, one of the two devices is past the song's end and the other is not yet (they
    /// play the delay apart), or either is within a moment of it. Each device steps over the
    /// end by itself without a gap, and a song's stated length can be a frame (26 ms for an
    /// MP3) off its real one, so no check is sent until both are clear of the end.
    private func tvNearLoopPoint(_ t: Double) -> Bool {
        guard loop, duration > 0 else { return false }
        let tv = t - (playsAlong ? Double(tvDelayMs) / 1000 : 0)
        return min(t, tv) < 0.15 || max(t, tv) > duration - 0.15
    }
    /// "The song is at this place at this moment", for Feel TV: the place the TV should be at
    /// (the iPhone's, moved by the delay) and the moment as the TV's own clock shows it. Feel
    /// TV starts its sound for exactly that moment, so the distance between the two devices
    /// is the same after every play, seek and loop (an older Feel TV gets the place alone).
    private func tvMoment(_ kind: TVMessage.Kind, place: Double? = nil) -> TVMessage {
        let now = CACurrentMediaTime()
        let t = place ?? player.map { Self.seconds($0.currentTime()) } ?? current
        return TVMessage(kind: kind, position: tvPosition(t), at: FeelTVLink.shared.tvClock(now))
    }
    /// Play was pressed and the iPhone's own sound is still starting: Feel TV is told the
    /// moment once the song is really running here (see `tick`).
    @ObservationIgnored private var tvPlayPending = false
    @ObservationIgnored private var lastTVSync: TimeInterval = 0
    /// The iPhone is heard unless Feel TV alone has the sound.
    private func applyTVVolume() {
        guard FeelTVLink.shared.soundOnTV, !DelayListener.shared.busy else { return }
        player?.volume = onBluetooth ? 1 : 0
    }
    var outputIcon = "iphone" { didSet { if outputIcon != oldValue { updateLive() } } }
    /// When the sound moved to AirPlay (nil on any other output).
    @ObservationIgnored private var airPlaySince: Date?
    /// Goes up each time the person picks a folder or file (not the bundled copy).
    var loadCount = 0

    /// Which lights are on in each of the three rows: bit i is light i (0...5).
    var masks: [Int] = [0, 0, 0]
    /// How many lights are on in each row (0...6).
    var lit: [Int] { masks.map(\.nonzeroBitCount) }

    // MARK: Lights that follow the sound, calm mode, vibration

    /// How strongly the bass, the middle and the top of the sound stand out, 50 times a second
    /// (see `FrequencyMap.lightLevels`): one row of lights each.
    @ObservationIgnored private var bandLevels: [[Float]] = []
    /// Each row's level as shown: up at once, down over a third of a second.
    @ObservationIgnored private var shown: [Float] = [0, 0, 0]
    /// The order in which each row's six lights come on: `order[r][i]` is light i's turn.
    /// Shuffled on every beat, so no two beats light the same places.
    @ObservationIgnored private var order: [[Int]] = (0..<3).map { _ in Array(0..<6).shuffled() }
    /// When each light last went on or off.
    @ObservationIgnored private var changedAt = [[TimeInterval]](repeating: [TimeInterval](repeating: 0, count: 6), count: 3)
    @ObservationIgnored private var lastLightsAt: TimeInterval = 0
    /// A light keeps its state at least this long, so no light goes on more than three times a
    /// second: the limit accessibility guidance sets for flashing (WCAG 2.3.1, Apple's HIG).
    /// Twice as long in the calm mode.
    private var lightHold: TimeInterval { calm ? 0.34 : 0.17 }

    /// Calm lights: on with iOS's Reduce Motion or Dim Flashing Lights, or Feel's own switch in
    /// the Settings app. Lights fade instead of snapping, flash at half the rate, and the hole
    /// screen stops at half brightness.
    var calm = PlayerModel.readCalm()
    private static func readCalm() -> Bool {
        UIAccessibility.isReduceMotionEnabled || MADimFlashingLightsEnabled()
            || UserDefaults.standard.bool(forKey: "calmLights")
    }
    /// A tap in the hand on every beat (and a lighter one on the sound's bright hits), so the
    /// song is felt as well as seen. On unless switched off in the Settings app.
    var vibrate = PlayerModel.readVibrate()
    private static func readVibrate() -> Bool {
        UserDefaults.standard.object(forKey: "vibrateOnBeat") as? Bool ?? true
    }
    @ObservationIgnored private let thump = UIImpactFeedbackGenerator(style: .heavy)
    @ObservationIgnored private let lightTap = UIImpactFeedbackGenerator(style: .light)
    @ObservationIgnored private var lastTickAt: TimeInterval = 0
    @ObservationIgnored private var lastTop: Float = 0
    @ObservationIgnored private var settingsObservers: [NSObjectProtocol] = []
    private func watchSettings() {
        let refresh: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let c = Self.readCalm(), v = Self.readVibrate()
                if c != self.calm { self.calm = c }
                if v != self.vibrate { self.vibrate = v }
            }
        }
        let nc = NotificationCenter.default
        settingsObservers = [
            nc.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main, using: refresh),
            nc.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main, using: refresh),
            nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main, using: refresh),
        ]
    }
    /// The first moments of a beat (the beat border is a little wider then).
    var onBeat: Bool { isPlaying && CACurrentMediaTime() - beatStart < 0.12 }

    // MARK: The beat, kept for the light shows

    /// One beat heard: when (this iPhone's clock), where in the song, how long the beat was
    /// then, and how strongly the bass, the middle and the top stood out on it.
    struct Beat {
        var index: Int
        var at: TimeInterval
        var position: TimeInterval
        var length: TimeInterval
        var bands: [Float]
    }
    /// The last beats, oldest first: the hole screen and the frequency grid draw from them.
    @ObservationIgnored private(set) var beatLog: [Beat] = []
    @ObservationIgnored private var beatIndex = 0

    /// Something heard in the song: a beat, or a hit of one of its parts.
    struct Hit {
        var index: Int
        var position: TimeInterval
    }
    /// The song's four clocks, the last hits of each, oldest first: the bass (0), the middle
    /// (1) and the top (2) each strike when that part of the sound jumps out, and the beat (3)
    /// is the beat. Hits of one clock are at least 0.34 s apart.
    @ObservationIgnored private(set) var hitLog: [[Hit]] = [[], [], [], []]
    @ObservationIgnored private var hitAt: [TimeInterval] = [0, 0, 0, 0]
    @ObservationIgnored private var hitWas: [Float] = [0, 0, 0]
    /// Where the song was at the latest hit of any clock.
    @ObservationIgnored private(set) var lastHitPosition: TimeInterval = 0
    /// The song's parts are measured, as of the latest beat (so the hole screen changes over
    /// on a beat too).
    @ObservationIgnored private(set) var holeBands = false
    /// Goes up on every hit of any clock. Everything on the hole screen changes only when
    /// this does, so nothing there ever moves between the song's own hits.
    var pulse = 0
    private func logHit(_ clock: Int, _ now: TimeInterval) {
        guard now - hitAt[clock] >= 0.34 || now < hitAt[clock] else { return }
        hitAt[clock] = now
        hitLog[clock].append(Hit(index: (hitLog[clock].last?.index ?? 0) + 1, position: current))
        if hitLog[clock].count > 16 { hitLog[clock].removeFirst(hitLog[clock].count - 16) }
        lastHitPosition = current
        pulse += 1
    }
    /// A part of the sound jumping out (from under half-way to over it) is a hit of that part.
    private func hearHits(_ now: TimeInterval) {
        guard bandsMeasured else { return }
        for r in 0..<3 {
            let l = bandLevel(r)
            if l >= 0.5, hitWas[r] < 0.5 { logHit(r, now) }
            hitWas[r] = l
        }
    }
    /// Each row's level as the lights show it (0…1): up at once, down over a third of a second.
    var bandGlow: [Float] { shown }
    /// How strongly a part of the sound (0 bass, 1 middle, 2 top) stands out at a place in the
    /// song, 0…1: the strongest moment of the 80 ms that follow, so a hit is never missed.
    func bandLevel(_ r: Int, at position: TimeInterval) -> Float {
        guard r < bandLevels.count else { return 0 }
        let i = Int(position * Self.envelopeRate)
        var best: Float = 0
        for k in i...(i + 4) where k >= 0 && k < bandLevels[r].count { best = max(best, bandLevels[r][k]) }
        return best
    }
    /// The song's three parts are measured (until then the lights follow the loudness only).
    var bandsMeasured: Bool { bandLevels.count >= 3 }
    /// Playing right now (the lights only move while the song does).
    var lightsRunning: Bool { running }
    private func logBeat(_ now: TimeInterval) {
        // Never two within a third of a second (a beat tapped faster by hand is every second
        // one here).
        if let last = beatLog.last, now - last.at < 0.34, now >= last.at { return }
        holeBands = bandsMeasured
        logHit(3, now)
        beatIndex += 1
        beatLog.append(Beat(index: beatIndex, at: now, position: current, length: beatLen,
                            bands: [bandLevel(0), bandLevel(1), bandLevel(2)]))
        if beatLog.count > 16 { beatLog.removeFirst(beatLog.count - 16) }
    }

    private func clearLights() {
        if masks != [0, 0, 0] { masks = [0, 0, 0] }
        shown = [0, 0, 0]
    }
    /// The song's frequency map: columns over time, 7 bands each (row 0 = lowest), levels 0...4.
    var heatmap: [[Int]] = []

    /// Tap tempo: how long the tap window lasts, and the seconds left while it runs.
    var tapSeconds = 10
    /// How far the skip buttons move the song: 1 to 10 seconds, kept between launches.
    var skipSeconds: Int = {
        let v = UserDefaults.standard.integer(forKey: "feel.skipSeconds")
        return (1...10).contains(v) ? v : 10
    }() { didSet { UserDefaults.standard.set(skipSeconds, forKey: "feel.skipSeconds") } }
    /// Moves the song `skipSeconds` back or ahead.
    func skip(forward: Bool) {
        let d = Double(skipSeconds) * (forward ? 1 : -1)
        seek(to: min(max(current + d, 0), max(duration - 0.5, 0)))
    }
    var tapRemaining: Int?

    /// AVPlayer, not AVAudioPlayer: only AVPlayer takes part in AirPlay 2, so holding the
    /// iPhone near a HomePod can hand the song over.
    @ObservationIgnored private var player: AVPlayer?
    /// Ties the player to iOS's Now Playing, so the system knows which player is Feel's song:
    /// what AirPlay 2 and Transfer to HomePod act on. Its own info centre and remote commands
    /// replace the shared ones.
    @ObservationIgnored private var nowPlaying: MPNowPlayingSession?
    /// The song as a file Feel owns (AVPlayer plays files, and the picked one may be out of reach later).
    @ObservationIgnored private var playFile: URL?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    /// How loud the song is, 50 times a second, read from the file when it loads: the beat
    /// lights follow it, also while the sound plays on an AirPlay device.
    @ObservationIgnored private var envelope: [Float] = []
    private static let envelopeRate = 50.0
    @ObservationIgnored private(set) var folderURL: URL?
    @ObservationIgnored private var folderNotes: [URL] = []
    /// The .lrc files in the Music Vault (lyrics with the time of each line).
    @ObservationIgnored private var folderTimed: [URL] = []
    /// Videos in the Music Vault; one with a song's name is that song's film.
    var folderVideos: [URL] = []

    /// The film of the song playing: a bought song's own, or the Music Vault video with the
    /// song's name. Silent; it plays in time with the song.
    var currentFilm: URL? {
        guard let t = currentTrack else { return nil }
        if let o = Store.originalsInApp.first(where: { $0.url?.lastPathComponent == t.lastPathComponent }) { return o.video }
        let name = t.deletingPathExtension().lastPathComponent.lowercased()
        return folderVideos.first { $0.deletingPathExtension().lastPathComponent.lowercased() == name }
    }
    /// The Music Vault folder, for reading a film inside it.
    var vaultFolder: URL? { folderURL }
    @ObservationIgnored private var routeObserver: NSObjectProtocol?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var tapTimer: Timer?
    // All three rows run one loop per beat and finish it together:
    // row 1 on then off (halves), row 2 lights 3 then 6 (halves), row 3 lights 2, 4, 6 (thirds).
    @ObservationIgnored private var beatStart: TimeInterval = 0
    @ObservationIgnored private var beatLen: TimeInterval = 0.5
    /// The comet round a goal's card: how far round the edge it is (0..<1). One lap takes the
    /// whole number of beats nearest to 4 seconds (8 beats at 120 a minute, 6 at 90), and it
    /// passes a beat mark on every beat, so it always travels with the song. It rests when the
    /// song does.
    var cometPhase: Double = 0
    var cometBeats: Int { max(1, Int((4 / max(beatLen, 0.2)).rounded())) }
    @ObservationIgnored private var cometFix: Double = 0
    @ObservationIgnored private var lastCometTick: TimeInterval = 0

    /// One lap of the beat border around a button or text: the song's beat, halved or doubled
    /// into 0.45-0.9 s, so the animations across Feel move with the music and never take a second.
    var ringLap: TimeInterval {
        var l = beatLen > 0 ? beatLen : 0.5
        while l > 0.9 { l /= 2 }
        while l < 0.45 { l *= 2 }
        return l
    }
    @ObservationIgnored private var analysisID = 0
    @ObservationIgnored private var avg: Float = 0
    @ObservationIgnored private var dev: Float = 0
    @ObservationIgnored private var lastBeat: TimeInterval = 0
    @ObservationIgnored private var taps: [TimeInterval] = []
    @ObservationIgnored private var tapEnd: TimeInterval = 0
    @ObservationIgnored private var period: TimeInterval = 0
    @ObservationIgnored private var nextBeat: TimeInterval = 0

    init() {
        // A goal still set from last time keeps its song on loop.
        loop = !goals.isEmpty
        // Long-form audio: the route AirPlay 2 devices (Apple TV, HomePod) are offered on.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        // A queue player, so a song on loop starts again with no gap: a copy of it waits in the
        // queue and follows the last sample at once (see syncLoopQueue).
        let p = AVQueuePlayer()
        p.actionAtItemEnd = .pause
        p.volume = 1
        // Sound only, sent as AirPlay audio: an Apple TV then shows its music screen with Feel's
        // picture and song, instead of an empty video player (a black screen).
        p.allowsExternalPlayback = false
        player = p
        nowPlaying = MPNowPlayingSession(players: [p])
        loadBundled()
        restoreVault()
        updateRoute()
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            let previous = (note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription)?.outputs ?? []
            let before = previous.contains { $0.portType == .airPlay }
            let beforeBT = previous.contains { [.bluetoothA2DP, .bluetoothLE, .bluetoothHFP].contains($0.portType) }
            MainActor.assumeIsolated { self?.routeChanged(reason: reason, wasAirPlay: before, wasBluetooth: beforeBT) }
        }
        setupRemoteCommands()
        systemVolumeChanged(AVAudioSession.sharedInstance().outputVolume)
        volumeObserver = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] s, _ in
            let v = s.outputVolume
            Task { @MainActor in self?.systemVolumeChanged(v) }
        }
        AirPlayDirectory.shared.onChange = { [weak self] in self?.updateRoute() }
        watchSettings()
        saveGoalsForWidget()
        FeelTVLink.shared.onSoundToTV = { [weak self] in self?.startOnTV() }
        FeelTVLink.shared.onSoundBack = { [weak self] in self?.player?.volume = 1 }
    }

    /// Sound moved to an AirPlay device (the system picker, or holding the iPhone near a HomePod
    /// or Apple TV): play there, and show the light flying to the island.
    private func routeChanged(reason: AVAudioSession.RouteChangeReason?, wasAirPlay: Bool, wasBluetooth: Bool) {
        updateRoute()
        let nowAirPlay = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
        let link = FeelTVLink.shared
        // (Noted here, on a route change, never in the 60-a-second tick: asking the audio system
        // for its route that often costs frames.)
        if wasAirPlay || nowAirPlay { lastAirPlayAt = Date() }
        // From AirPlay (the Apple TV) to a Bluetooth device while Feel TV is open: the TV keeps the
        // song going with its own copy, the iPhone plays on Bluetooth from the same place, and the
        // last card opens on Feel TV's delay until it is set.
        // A switch of output can pause the player (iOS stops sound when a device goes away):
        // if the song was playing a moment ago, it carries on on the new output.
        if let p = player, p.rate == 0, Date().timeIntervalSince(lastHeardPlaying) < 1.5,
           Date().timeIntervalSince(userPausedAt) > 2 {
            isPlaying = true
            p.play()
            startTimer()
        }
        // Feel is listening with the microphone (the delay is being measured), or both devices
        // already play together and the Bluetooth device only changed its description (the
        // microphone going on or off does that): where the song plays has not changed.
        if DelayListener.shared.busy || (wasBluetooth && onBluetooth && link.soundOnTV) { return }
        // Onto a Bluetooth device while Feel TV is open and the song plays (straight from the Apple
        // TV, or by way of the iPhone's speaker): Feel TV plays along with its own copy.
        if onBluetooth, link.connected != nil, isPlaying, wasAirPlay || link.soundOnTV || Date().timeIntervalSince(lastAirPlayAt) < 60 {
            playAlongNow()
            return
        }
        // Back on AirPlay: the TV plays the iPhone's AirPlay sound, so its own copy stops.
        if nowAirPlay && link.soundOnTV { link.stopSound() }
        guard nowAirPlay, !wasAirPlay else { return }
        // The light goes at once, also while iOS's own device list is still open (iOS draws that
        // list outside Feel and keeps it open after a pick; Feel cannot close it).
        announceArrival()
    }

    @ObservationIgnored private var routeAtOpen: String?
    @ObservationIgnored private var lastArrival = Date.distantPast

    private static var currentRouteID: String {
        AVAudioSession.sharedInstance().currentRoute.outputs.map(\.uid).joined(separator: "+")
    }

    func routePickerOpened() {
        routePickerOpen = true
        routeAtOpen = Self.currentRouteID
    }

    /// The system device list (opened from the last card) is on screen.
    @ObservationIgnored var routePickerOpen = false

    /// Feel TV connected: the light flies up and the island opens ("Playing on Feel TV"), the TV
    /// glows as the light reaches it, then the song plays there. The iPhone's own player keeps
    /// running silently, in step, so its screen and controls work as always.
    private func startOnTV() {
        let link = FeelTVLink.shared
        applyTVVolume()
        airPlayArrivals += 1
        // Feel TV plays its own light before the music starts; it only needs the song.
        if let f = playFile { link.sendSong(f, name: trackName) }
        link.send(TVMessage(kind: .loop, loop: loop))
        link.send(TVMessage(kind: .volume, volume: volume))
        if isPlaying { link.send(tvMoment(.play)) } else { togglePlay() }
    }

    func routePickerClosed() {
        // The list closed: if a device was picked while it was open, the light goes now.
        let wasOpen = routePickerOpen
        routePickerOpen = false
        let airPlay = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
        if wasOpen && airPlay && Self.currentRouteID != routeAtOpen { announceArrival() }
    }

    /// The light flies to the island and flashes there; only then does the song start, so the
    /// AirPlay device (the TV) lights up after the island.
    private func announceArrival() {
        // One light per move, whichever signal (route change or the list closing) comes first.
        guard Date().timeIntervalSince(lastArrival) > 6 else { return }
        lastArrival = Date()
        airPlayArrivals += 1
        FeelTVLink.shared.remindIfAppleTVWithoutFeelTV { [weak self] in self?.outputIcon ?? "" }
        guard !isPlaying else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            if !isPlaying { togglePlay() }
        }
    }

    /// Lock Screen, Control Center, AirPlay hand-off and headphone buttons control Feel.
    private func setupRemoteCommands() {
        guard let c = nowPlaying?.remoteCommandCenter else { return }
        c.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in if self?.isPlaying == false { self?.togglePlay() } }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in if self?.isPlaying == true { self?.togglePlay() } }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlay() }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            Task { @MainActor in self?.seek(to: t) }
            return .success
        }
        // The Apple TV remote, Lock Screen and Control Center: next and previous song in the
        // folder, or 15-second skips when there is no folder; repeat turns loop on and off.
        c.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.step(1) }
            return .success
        }
        c.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.step(-1) }
            return .success
        }
        c.skipForwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.preferredIntervals = [15]
        c.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in if let self { self.seek(to: min(self.current + 15, self.duration)) } }
            return .success
        }
        c.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in if let self { self.seek(to: max(self.current - 15, 0)) } }
            return .success
        }
        c.changeRepeatModeCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            let on = e.repeatType != .off
            Task { @MainActor in self?.loop = on }
            return .success
        }
    }

    /// The next (1) or previous (-1) song in the folder; keeps playing if it was playing.
    /// "Previous" more than 3 seconds into a song goes back to its start, as in Music.
    func step(_ by: Int) {
        if by < 0 && current > 3 { seek(to: 0); return }
        guard folderTracks.count > 1 else { return }
        let i = currentTrack.flatMap { folderTracks.firstIndex(of: $0) } ?? 0
        let next = folderTracks[(i + by + folderTracks.count) % folderTracks.count]
        openTrack(next, play: isPlaying)
    }

    /// What iOS shows as Feel's song: its name, length and where it is.
    func updateNowPlaying() {
        let title = NowPlayingArt.title(for: trackName)
        if title != artTitle { makeArtwork(title) }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "Feel",
            MPMediaItemPropertyAlbumTitle: folderURL?.lastPathComponent ?? "Feel",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.map { Self.seconds($0.currentTime()) } ?? current,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        if let item = player?.currentItem, item.externalMetadata.isEmpty { item.externalMetadata = externalMetadata(title) }
        if #available(iOS 26.0, *), let animatedArtwork { info[MPNowPlayingInfoProperty1x1AnimatedArtwork] = animatedArtwork }
        if let track = currentTrack, let i = folderTracks.firstIndex(of: track) {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = i
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = folderTracks.count
        }
        nowPlaying?.nowPlayingInfoCenter.nowPlayingInfo = info
        if let c = nowPlaying?.remoteCommandCenter {
            let folder = folderTracks.count > 1
            c.nextTrackCommand.isEnabled = folder
            c.previousTrackCommand.isEnabled = folder
            c.skipForwardCommand.isEnabled = !folder
            c.skipBackwardCommand.isEnabled = !folder
            c.changeRepeatModeCommand.currentRepeatType = loop ? .one : .off
        }
    }

    @ObservationIgnored private var artTitle = ""
    @ObservationIgnored private var artPNG: Data?

    /// The song's name, "Feel" and the record picture, carried with the stream itself: what an
    /// Apple TV shows if it plays the song in its own player.
    private func externalMetadata(_ title: String) -> [AVMetadataItem] {
        func item(_ id: AVMetadataIdentifier, _ value: NSCopying & NSObjectProtocol, _ type: String? = nil) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value
            m.extendedLanguageTag = "und"
            if let type { m.dataType = type }
            return m.copy() as! AVMetadataItem
        }
        var items = [item(.commonIdentifierTitle, title as NSString),
                     item(.commonIdentifierArtist, "Feel" as NSString),
                     item(.iTunesMetadataTrackSubTitle, "Feel" as NSString),
                     item(.commonIdentifierAlbumName, (folderURL?.lastPathComponent ?? "Feel") as NSString)]
        if let png = artPNG { items.append(item(.commonIdentifierArtwork, png as NSData, kCMMetadataBaseDataType_PNG as String)) }
        return items
    }
    @ObservationIgnored private var artwork: MPMediaItemArtwork?
    /// An MPMediaItemAnimatedArtwork (iOS 26 and later).
    @ObservationIgnored private var animatedArtwork: Any?

    /// Feel's record with the song's name, as a still and (where iOS takes it) as a turning video.
    private func makeArtwork(_ title: String) {
        artTitle = title
        let still = NowPlayingArt.still(title: title, side: 1024)
        artPNG = still.pngData()
        player?.currentItem?.externalMetadata = externalMetadata(title)
        artwork = MPMediaItemArtwork(boundsSize: still.size) { _ in still }
        animatedArtwork = nil
        if #available(iOS 26.0, *),
           MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork) {
            animatedArtwork = MPMediaItemAnimatedArtwork(
                artworkID: "feel-record-v1-\(title)",
                previewImageRequestHandler: { _, done in done(still) },
                videoAssetFileURLRequestHandler: { _, done in NowPlayingArt.video(title: title) { done($0) } })
        }
    }

    /// Reads the current output; the system route picker changes it, this only reports it.
    func updateRoute() {
        applyTVVolume()
        let bt = onBluetooth
        if bt != bluetoothNow { bluetoothNow = bt }
        let outs = AVAudioSession.sharedInstance().currentRoute.outputs
        let out = outs.first
        if out?.portType != .airPlay { airPlaySince = nil }
        outputName = out?.portName ?? "iPhone"
        switch out?.portType {
        case .bluetoothA2DP?, .bluetoothHFP?, .bluetoothLE?, .headphones?: outputIcon = "headphones"
        case .airPlay?:
            // The button says "AirPlay" beside the symbol of the device itself. iOS names the
            // output only "AirPlay": the device's own advert tells which kind of device it is.
            let dir = AirPlayDirectory.shared
            dir.start()
            if airPlaySince == nil { airPlaySince = Date() }
            let airplay = outs.filter { $0.portType == .airPlay }
            let found = airplay.map { dir.playing(portName: $0.portName, uid: $0.uid, since: airPlaySince) }
            outputName = "AirPlay"
            let symbols = found.map { d in d.map { AirPlayDirectory.symbol(model: $0.model, name: $0.name) } ?? "airplayaudio" }
            let kinds = Set(symbols)
            if symbols.count > 1 && kinds == ["homepod.fill"] { outputIcon = "homepod.2.fill" }
            else if symbols.count > 1 && kinds == ["homepod.mini.fill"] { outputIcon = "homepod.mini.2.fill" }
            else if symbols.count > 1 && kinds == ["homepod.fill", "homepod.mini.fill"] { outputIcon = "homepod.and.homepodmini.fill" }
            else { outputIcon = symbols.first ?? "airplayaudio" }
        case .builtInSpeaker?, .builtInReceiver?, nil: outputIcon = "iphone"
        default: outputIcon = "hifispeaker.fill"
        }
    }


    // MARK: Loading

    /// The song and note copied into the app, so it opens ready to play.
    func loadBundled() {
        let notes = Bundle.main.urls(forResourcesWithExtension: "md", subdirectory: nil) ?? []
        // Until a song's own note is open, the back of the card explains how to use Feel.
        guide = Guide.howTo
        let songNotes = notes
        if let mp3 = Bundle.main.urls(forResourcesWithExtension: "mp3", subdirectory: nil)?.first {
            loadAudio(url: mp3)
            let lrc = Bundle.main.urls(forResourcesWithExtension: "lrc", subdirectory: nil) ?? []
            if let timed = Self.note(for: mp3, in: lrc).flatMap({ try? Data(contentsOf: $0) })
                .flatMap({ TimedLyrics.decode($0) }).map({ TimedLyrics.parse($0) }), !timed.times.isEmpty {
                setNote(timed.text, times: timed.times)
            } else {
                setNote(Self.note(for: mp3, in: songNotes).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
            }
        }
    }

    /// The .md with the same name as the song; none when no note has that name, so the back of
    /// the card shows how to use Feel instead of another song's note.
    nonisolated static func note(for track: URL, in notes: [URL]) -> URL? {
        let name = track.deletingPathExtension().lastPathComponent.lowercased()
        return notes.first { $0.deletingPathExtension().lastPathComponent.lowercased() == name }
    }

    // MARK: Music Vault (a folder picked once, remembered with a bookmark)

    private static let vaultKey = "musicVaultBookmark"

    /// Picked from the Files picker: remembered, listed, and its first song opened.
    func openFolder(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        if let data = try? url.bookmarkData() { UserDefaults.standard.set(data, forKey: Self.vaultKey) }
        folderURL = url
        refreshVault()
        if let first = folderTracks.first { openTrack(first) }
        hasLoaded = true
        loadCount += 1
    }

    /// Reopens the remembered folder at launch, so its songs are listed without picking again.
    func restoreVault() {
        guard let data = UserDefaults.standard.data(forKey: Self.vaultKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        else { return }
        if stale {
            let ok = url.startAccessingSecurityScopedResource()
            if let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: Self.vaultKey) }
            if ok { url.stopAccessingSecurityScopedResource() }
        }
        folderURL = url
        refreshVault()
    }

    /// Lists the folder's .mp3 files (and its notes). iCloud files that are not downloaded yet
    /// show up as ".name.icloud" placeholders; they are listed under their real name.
    func refreshVault() {
        guard let url = folderURL else { return }
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        let files: [URL] = items.map { item in
            let name = item.lastPathComponent
            guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return item }
            return item.deletingLastPathComponent().appendingPathComponent(String(name.dropFirst().dropLast(7)))
        }
        folderNotes = files
            .filter { ["md", "markdown"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        folderTimed = files.filter { $0.pathExtension.lowercased() == "lrc" }
        // A video with a song's name plays, silent, in time with that song (like its .md note).
        folderVideos = files.filter { ["mp4", "m4v", "mov"].contains($0.pathExtension.lowercased()) }
        folderTracks = files
            .filter { ["mp3", "wav"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Plays one song from the folder and puts the .md with the same name on the back of the
    /// card. Reading goes through a file coordinator, which downloads iCloud files first.
    func openTrack(_ track: URL, play: Bool = false) {
        let folder = folderURL
        let notes = folderNotes
        let timedNotes = folderTimed
        Task.detached(priority: .userInitiated) { [weak self] in
            let ok = folder?.startAccessingSecurityScopedResource() ?? false
            defer { if ok { folder?.stopAccessingSecurityScopedResource() } }
            let audio = PlayerModel.coordinatedRead(track)
            let text = PlayerModel.note(for: track, in: notes)
                .flatMap { PlayerModel.coordinatedRead($0) }
                .flatMap { String(data: $0, encoding: .utf8) }
            // A .lrc with the song's name: its words, each with the moment it is sung.
            let timed = PlayerModel.note(for: track, in: timedNotes)
                .flatMap { PlayerModel.coordinatedRead($0) }
                .flatMap { TimedLyrics.decode($0) }
                .map { TimedLyrics.parse($0) }
            await MainActor.run {
                guard let self else { return }
                self.currentTrack = track
                if let audio { self.loadAudio(data: audio, url: track) }
                if audio != nil && play { self.togglePlay() }
                if let timed, !timed.times.isEmpty { self.setNote(timed.text, times: timed.times) }
                else { self.setNote(text ?? "") }
                self.showGuide = false
            }
        }
    }

    nonisolated static func coordinatedRead(_ url: URL) -> Data? {
        var out: Data?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in
            out = try? Data(contentsOf: u)
        }
        return out
    }

    func openAudio(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        currentTrack = url
        loadAudio(url: url)
        // The note beside it, when the file sits in the opened folder; otherwise none.
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        let note = folderNotes.first { $0.deletingPathExtension().lastPathComponent.lowercased() == name }
        let timedNote = folderTimed.first { $0.deletingPathExtension().lastPathComponent.lowercased() == name }
        let folderOK = folderURL?.startAccessingSecurityScopedResource() ?? false
        let timed = timedNote.flatMap { Self.coordinatedRead($0) }.flatMap { TimedLyrics.decode($0) }.map { TimedLyrics.parse($0) }
        if let timed, !timed.times.isEmpty { setNote(timed.text, times: timed.times) }
        else { setNote(note.flatMap { Self.coordinatedRead($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? "") }
        if folderOK { folderURL?.stopAccessingSecurityScopedResource() }
        showGuide = false
        hasLoaded = true
        loadCount += 1
    }

    /// One of Rohit's songs, bought in Feel: plays on loop, as the purchase promises.
    func playOriginal(_ url: URL, note: String) {
        openAudio(url)
        setNote(note)
        loop = true
        if !isPlaying { togglePlay() }
    }

    private func loadAudio(url: URL) {
        guard let data = try? Data(contentsOf: url) else { return }
        loadAudio(data: data, url: url)
    }

    private func loadAudio(data: Data, url: URL) {
        let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("feel-play-\(UUID().uuidString).\(ext)")
        guard (try? data.write(to: file)) != nil else { return }
        player?.pause()
        stopTimer()
        if let old = playFile { try? FileManager.default.removeItem(at: old) }
        playFile = file
        let item = SongItem.make(file)
        let p = player ?? AVQueuePlayer()
        if let q = p as? AVQueuePlayer {
            q.removeAllItems()
            q.insert(item, after: nil)
        } else {
            p.replaceCurrentItem(with: item)
        }
        player = p
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        // Any copy of this song ending (the first play or a looped copy).
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let ended = note.object as? AVPlayerItem
            let url = (ended?.asset as? AVURLAsset)?.url
            MainActor.assumeIsolated {
                guard let self, url != nil, url == self.playFile else { return }
                self.reachedEnd(ended: ended)
            }
        }
        syncLoopQueue()
        analyse(file: file)
        trackName = url.lastPathComponent
        FeelTVLink.shared.sendSong(file, name: url.lastPathComponent)
        duration = 0
        current = 0
        isPlaying = false
        beatStart = 0
        clearLights()
        hasPlayed = false
        revealedWords = 0
        let asset = item.asset
        Task { [weak self] in
            guard let d = try? await asset.load(.duration), let self, self.player?.currentItem === item else { return }
            self.duration = Self.seconds(d)
            self.updateLive()
        }
    }

    /// The song ended: start again when looping, otherwise stop at its beginning (as before).
    private func reachedEnd(ended: AVPlayerItem? = nil) {
        guard let p = player else { return }
        loopsCompleted += 1
        // On loop the queued copy already took over without a gap; queue the next one.
        if loop, let q = p as? AVQueuePlayer, q.items().contains(where: { $0 !== ended }) {
            syncLoopQueue()
            return
        }
        if let q = p as? AVQueuePlayer, q.currentItem == nil, let f = playFile {
            q.insert(SongItem.make(f), after: nil)
        }
        p.seek(to: .zero)
        if loop {
            p.play()
        } else {
            p.pause()
            isPlaying = false
            current = 0
        }
    }

    /// On loop, one copy of the song waits after the playing one, so the queue moves on to it
    /// at the last sample (gapless; a song made to loop, like Rohit's songs, never pauses).
    /// Off loop, the queue holds only the playing song and stops at its end as before.
    private func syncLoopQueue() {
        guard let q = player as? AVQueuePlayer, let file = playFile, let cur = q.currentItem else { return }
        q.actionAtItemEnd = loop ? .advance : .pause
        let later = q.items().filter { $0 !== cur }
        if loop {
            if later.isEmpty {
                let copy = SongItem.make(file)
                copy.externalMetadata = cur.externalMetadata
                q.insert(copy, after: cur)
            }
        } else {
            later.forEach { q.remove($0) }
        }
    }

    nonisolated private static func seconds(_ t: CMTime) -> TimeInterval {
        t.seconds.isFinite ? t.seconds : 0
    }

    /// Playing, or asked to play and waiting for the output (an AirPlay device) to be ready.
    private var running: Bool { (player?.rate ?? 0) != 0 }

    /// Builds the frequency map and the loudness map off the main thread from Feel's copy of the song.
    private func analyse(file: URL) {
        analysisID += 1
        let id = analysisID
        heatmap = []
        envelope = []
        bandLevels = []
        Task.detached(priority: .utility) { [weak self] in
            let loud = FrequencyMap.envelope(url: file, rate: PlayerModel.envelopeRate)
            await MainActor.run {
                guard let self, self.analysisID == id else { return }
                self.envelope = loud
            }
            let bands = FrequencyMap.lightLevels(url: file, rate: PlayerModel.envelopeRate)
            await MainActor.run {
                guard let self, self.analysisID == id else { return }
                self.bandLevels = bands
            }
            let grid = FrequencyMap.compute(url: file, columns: 120)
            await MainActor.run {
                guard let self, self.analysisID == id else { return }
                self.heatmap = grid
            }
        }
    }

    /// How loud the song is right now (0…1), from the loudness map.
    private func level(at t: TimeInterval) -> Float {
        guard !envelope.isEmpty else { return 0 }
        let i = Int(t * Self.envelopeRate)
        return i >= 0 && i < envelope.count ? envelope[i] : 0
    }

    // MARK: Playback

    func togglePlay() {
        guard let p = player else { return }
        if isPlaying {
            p.pause()
            isPlaying = false
            userPausedAt = Date()
            FeelTVLink.shared.send(TVMessage(kind: .pause, position: tvPosition(Self.seconds(p.currentTime()))))
            if tapRemaining == nil { stopTimer() }
            clearLights()
            // The ring runs backwards while the song is taken back from the speaker (sound
            // already sent to an AirPlay device keeps playing for its buffer's length).
            let w = max(Self.outputWait(), 1.0)
            pressID += 1
            press = Press(start: Date(), length: w, reverse: true)
            let id = pressID
            Task {
                try? await Task.sleep(for: .seconds(w / 2))
                if pressID == id { press = nil }
            }
        } else {
            isPlaying = true
            hasPlayed = true
            let start = Date()
            if Self.outputWait() > 0.2 { begin(start: start, wait: max(Self.outputWait(), 2)) }
            Task {
                // Turning the audio on can take seconds while an AirPlay device connects:
                // done off the main thread so the screen never freezes.
                await Task.detached { try? AVAudioSession.sharedInstance().setActive(true) }.value
                guard isPlaying, player === p else { return }
                p.play()
                // With one clock for both devices, Feel TV is told once the song really runs
                // here; an older Feel TV is told now.
                if FeelTVLink.shared.clockApart != nil { tvPlayPending = true }
                else { FeelTVLink.shared.send(tvMoment(.play)) }
                if let np = nowPlaying { Task { _ = await np.becomeActiveIfPossible() } }
                startTimer()
                settle(start: start, wait: Date().timeIntervalSince(start) + Self.outputWait())
            }
        }
    }

    /// Keeps the Live Activity (Dynamic Island, Lock Screen) in step, also while Feel is in the background.
    func updateLive() {
        updateNowPlaying()
        LiveFeel.show(.init(track: trackName, isPlaying: isPlaying, volume: Double(volume),
                            hasFolder: !folderTracks.isEmpty, outputIcon: outputIcon, pressStart: press?.start,
                            pressEnd: press.map { $0.start.addingTimeInterval($0.length) },
                            loop: loop, duration: duration,
                            elapsed: player.map { Self.seconds($0.currentTime()) } ?? current, asOf: Date()))
    }

    /// How long sound takes to reach the current output (about 2 s for AirPlay, near 0 for the speaker).
    private static func outputWait() -> TimeInterval {
        let s = AVAudioSession.sharedInstance()
        let airPlay = s.currentRoute.outputs.contains { $0.portType == .airPlay }
        return max(s.outputLatency, airPlay ? 2 : 0)
    }

    private func begin(start: Date, wait: TimeInterval) {
        pressID += 1
        press = Press(start: start, length: wait)
    }

    /// Shows the filling border until `wait` seconds after `start`, then clears it.
    private func settle(start: Date, wait: TimeInterval) {
        let left = wait - Date().timeIntervalSince(start)
        guard left > 0.2 else { press = nil; return }
        if press == nil || press?.start != start { begin(start: start, wait: wait) } else { press?.length = wait }
        let id = pressID
        Task {
            try? await Task.sleep(for: .seconds(left))
            if pressID == id { press = nil }
        }
    }

    @ObservationIgnored private var seekLiveTask: Task<Void, Never>?

    func seek(to t: TimeInterval) {
        let timed = FeelTVLink.shared.clockApart != nil && running
        if !timed { FeelTVLink.shared.send(TVMessage(kind: .seek, position: tvPosition(t))) }
        // The widget's time follows once the line stops moving (not on every step of a drag).
        seekLiveTask?.cancel()
        seekLiveTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { updateLive() }
        }
        player?.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] done in
            // The song is at its new place here: Feel TV goes to the same moment (the last of
            // a run of seeks only; the ones a drag overtook report `false`).
            guard done, timed else { return }
            Task { @MainActor in
                guard let self else { return }
                FeelTVLink.shared.send(self.tvMoment(.seek))
            }
        }
        current = t
        updateNowPlaying()
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let playing = running
        #if DEBUG
        if Self.quietTest { player?.volume = 0 }
        #endif
        if let p = player {
            current = Self.seconds(p.currentTime())
            if p.rate != 0 { lastHeardPlaying = Date() }
        }
        if loop { syncLoopQueue() }
        // Feel TV: told the moment once the song runs here after Play, then every 2 seconds so
        // it can check itself (two devices' clocks drift a few milliseconds a minute).
        if playing, FeelTVLink.shared.soundOnTV, let p = player, p.timeControlStatus == .playing {
            if tvPlayPending {
                tvPlayPending = false
                lastTVSync = now
                FeelTVLink.shared.send(tvMoment(.play))
            } else if now - lastTVSync > 2, !tvNearLoopPoint(Self.seconds(p.currentTime())) {
                lastTVSync = now
                FeelTVLink.shared.send(tvMoment(.sync))
            }
        }
        // The goal cards' comet moves with the song: one lap in `cometBeats` beats, and each
        // beat's correction is spread over the next frames so it never jumps.
        let dt = lastCometTick > 0 ? min(now - lastCometTick, 0.1) : 0
        lastCometTick = now
        if playing {
            let lap = Double(cometBeats) * max(beatLen, 0.2)
            let fix = cometFix * min(dt * 8, 1)
            cometFix -= fix
            var next = (cometPhase + dt / lap + fix).truncatingRemainder(dividingBy: 1)
            if next < 0 { next += 1 }
            cometPhase = next
        }
        // Stopped at the song's end (also after a seek to the very end, which AVPlayer does not
        // report as an end): loop or stop as at the end.
        if !playing && isPlaying {
            if duration > 0 && current >= duration - 0.25 { reachedEnd() } else { isPlaying = false }
            if isPlaying { return }
        }
        if !playing && tapRemaining == nil {
            stopTimer()
            clearLights()
            return
        }
        if playing && tapRemaining == nil {
            if period > 0 {
                if now >= nextBeat {
                    beat(now)
                    nextBeat += period
                    if nextBeat < now { nextBeat = now + period }
                }
            } else {
                let level = level(at: current)
                // Beats at least a third of a second apart: nothing in Feel flashes more than
                // three times a second.
                let isBeat = level > avg + dev * 1.4 && level > 0.12 && now - lastBeat > 0.34
                avg = avg * 0.95 + level * 0.05
                dev = dev * 0.95 + abs(level - avg) * 0.05
                if isBeat { beat(now) }
            }
        }
        // The hits of the song's three parts: the hole screen's other clocks.
        if playing { hearHits(now) }
        if wordsAreTimed {
            // The words follow the singing: every word whose time has come is lit (a jump back
            // in the song unlights them again).
            let sung = wordsSung(by: current + 0.06)
            if sung != revealedWords { revealedWords = sung }
        } else if playing && now - lastWordAt > 0.8 {
            // If no beat is heard for a while, keep the words coming at an easy pace.
            revealedWords += 1
            lastWordAt = now
        }
        updateLights(now)
    }

    /// Starts one light loop. Its length follows the beat: the tapped period, or the
    /// smoothed gap between detected beats.
    private func beat(_ now: TimeInterval) {
        if running && !wordsAreTimed {
            revealedWords += 1
            lastWordAt = now
        }
        // The beat in the hand: harder when the bass is strong. (Only while Feel is on screen;
        // iOS gives no vibration to an app in the background.)
        if running, vibrate, UIApplication.shared.applicationState == .active {
            let bass = bandLevel(0)
            thump.impactOccurred(intensity: CGFloat(0.6 + 0.4 * bass))
            thump.prepare()
        }
        shuffleLights()
        if period > 0 {
            // A tapped beat faster than three a second lights every second beat.
            var len = period
            while len < 0.34 { len *= 2 }
            beatLen = len
        } else if lastBeat > 0 {
            let gap = now - lastBeat
            if gap > 0.25 && gap < 1.5 { beatLen = beatLen * 0.6 + gap * 0.4 }
        }
        lastBeat = now
        beatStart = now
        logBeat(now)
        // The comet belongs on a beat mark (there are `cometBeats` of them round the edge):
        // steer it to the nearest one.
        let n = Double(cometBeats)
        cometFix = (cometPhase * n).rounded() / n - cometPhase
        updateLights(now)
    }

    /// How strongly a part of the sound (0 bass, 1 middle, 2 top) stands out right now, 0…1.
    private func bandLevel(_ r: Int) -> Float {
        guard r < bandLevels.count else { return 0 }
        let i = Int(current * Self.envelopeRate)
        return i >= 0 && i < bandLevels[r].count ? bandLevels[r][i] : 0
    }

    /// A new order for the lights that are off, on every beat: the lights already on keep the
    /// first turns (so none jumps), the others draw lots for what comes on next.
    private func shuffleLights() {
        for r in 0..<3 {
            let on = (0..<6).filter { masks[r] >> $0 & 1 == 1 }.sorted { order[r][$0] < order[r][$1] }
            let off = (0..<6).filter { masks[r] >> $0 & 1 == 0 }.shuffled()
            for (turn, i) in (on + off).enumerated() { order[r][i] = turn }
        }
    }

    /// The three rows. With the song's sound measured, each row follows one part of it: the
    /// bass, the middle (voice and instruments) and the top (cymbals), so the lights move the
    /// way the music does. While the beat is tapped by hand (or before the song is measured),
    /// they run the tapped loop: row 1 on then off, row 2 in halves, row 3 in thirds.
    /// Either way, which lights come on is drawn afresh each beat, and no light changes more
    /// often than `lightHold` allows.
    private func updateLights(_ now: TimeInterval) {
        let dt = lastLightsAt > 0 ? min(now - lastLightsAt, 0.1) : 0
        lastLightsAt = now
        var want = [0, 0, 0]
        if period > 0 || tapRemaining != nil || bandLevels.count < 3 {
            let ph = beatStart > 0 ? (now - beatStart) / beatLen : 1
            if ph < 1 {
                want = [ph < 0.5 ? 6 : 0, ph < 0.5 ? 3 : 6, ph < 1.0 / 3 ? 2 : (ph < 2.0 / 3 ? 4 : 6)]
            }
        } else if running {
            for r in 0..<3 {
                shown[r] = max(bandLevel(r), shown[r] - Float(dt) * 3.2)
                want[r] = Int((shown[r] * 6).rounded())
            }
            // The bright hits of the sound (a cymbal, a snare), lighter in the hand than the
            // beat, at most four a second and never on top of a beat.
            let top = bandLevel(2)
            if vibrate, top > 0.8, lastTop <= 0.8, now - lastTickAt > 0.25, now - lastBeat > 0.1,
               UIApplication.shared.applicationState == .active {
                lightTap.impactOccurred(intensity: 0.45)
                lightTap.prepare()
                lastTickAt = now
            }
            lastTop = top
        }
        var next = masks
        for r in 0..<3 {
            for i in 0..<6 {
                let on = order[r][i] < want[r]
                let isOn = masks[r] >> i & 1 == 1
                if on != isOn, now - changedAt[r][i] >= lightHold {
                    next[r] ^= 1 << i
                    changedAt[r][i] = now
                }
            }
        }
        if next != masks { masks = next }
    }

    // MARK: Tap tempo

    /// Tap along for `tapSeconds`; the taps then set the beat of the lights.
    func tap() {
        let now = CACurrentMediaTime()
        if tapRemaining == nil {
            taps = []
            tapEnd = now + Double(tapSeconds)
            tapRemaining = tapSeconds
            tapTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tapTick() }
            }
        }
        taps.append(now)
        beat(now)
        if timer == nil { startTimer() }
    }

    /// Forgets the tapped beat (and any tapping in progress): the lights follow the music again,
    /// and the tap time goes back to 10 seconds.
    func resetBeat() {
        tapTimer?.invalidate()
        tapTimer = nil
        tapRemaining = nil
        taps = []
        period = 0
        nextBeat = 0
        lastBeat = 0
        beatStart = 0
        beatLen = 0.5
        avg = 0
        dev = 0
        tapSeconds = 10
        clearLights()
        if !running { stopTimer() }
    }

    private func tapTick() {
        let left = Int(ceil(tapEnd - CACurrentMediaTime()))
        if left <= 0 { endTaps() } else { tapRemaining = left }
    }

    private func endTaps() {
        tapTimer?.invalidate()
        tapTimer = nil
        tapRemaining = nil
        if taps.count > 2 {
            let gaps = zip(taps.dropFirst(), taps).map { $0 - $1 }.sorted()
            period = gaps[gaps.count / 2]
            nextBeat = taps[taps.count - 1] + period
            let now = CACurrentMediaTime()
            while nextBeat < now { nextBeat += period }
        } else {
            period = 0
        }
        taps = []
    }
}
