import AVFoundation
import Observation
import QuartzCore

/// Listens with the iPhone's microphone while Feel TV and the Bluetooth speaker both play, and
/// works out the delay that makes them arrive together where the iPhone is held.
///
/// It listens twice, about three seconds each: first with the TV silent (only the speaker is
/// heard), then with the iPhone's own sound silent (only the TV is heard). Each time it finds
/// the heard sound inside the song (see `DelayMath`) and so knows how late that device is
/// against the iPhone's own place in the song. The difference between the two is what the
/// delay has to make up. Nothing is recorded to a file or leaves the iPhone; the sound is
/// thrown away as soon as the two numbers are known.
@MainActor
@Observable
final class DelayListener {
    static let shared = DelayListener()

    enum Step: Equatable { case idle, asking, speaker, tv, working }
    var step: Step = .idle
    /// The microphone is in use or about to be (the player leaves the audio route alone meanwhile).
    var busy: Bool { step != .idle && step != .asking }

    struct Heard: Equatable {
        /// How late each arrives against the iPhone's place in the song, in seconds.
        var speakerLate: Double
        var tvLate: Double
        /// How clearly each was found (see `DelayMath.Found.clarity`).
        var speakerClarity: Float
        var tvClarity: Float
        /// The delay that brings the TV in line with the speaker, in milliseconds.
        var suggested: Int
    }
    var heard: Heard?
    /// Why the last listen gave no answer, in words for the screen.
    var problem: String?

    /// Above this a sound was really found; below it the microphone heard something else.
    static let clear: Float = 12

    /// Listens and sets `heard` or `problem`. Needs the song playing on both devices.
    func listen() async {
        let model = PlayerModel.shared, link = FeelTVLink.shared
        guard step == .idle else { return }
        heard = nil
        problem = nil
        guard model.isPlaying, model.playsAlong, let file = model.songFile else {
            problem = "Play the song on Feel TV and your Bluetooth speaker first."
            return
        }
        step = .asking
        guard await AVAudioApplication.requestRecordPermission() else {
            step = .idle
            problem = "Feel needs the microphone to listen. Allow it in Settings, under Feel."
            return
        }
        step = .speaker
        let session = AVAudioSession.sharedInstance()
        let engine = AVAudioEngine()
        let tape = MicTape()
        var marks: (a0: Double, pA: Double, a1: Double, b0: Double, pB: Double, b1: Double)?
        do {
            // The microphone on, the song still going to the Bluetooth speaker (A2DP), and no
            // voice processing between the room and the samples.
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.allowBluetoothA2DP])
            try session.setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw NSError(domain: "feel.listen", code: 1) }
            tape.rate = format.sampleRate
            input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, when in tape.add(buffer, when: when) }
            try engine.start()

            // 1. The TV silent: only the speaker is in the room. (Waits let each device play
            //    out what it already holds: a Bluetooth speaker keeps about half a second.)
            link.send(TVMessage(kind: .volume, volume: 0))
            model.muteOwnSound(false)
            try await Task.sleep(for: .milliseconds(1000))
            let a0 = CACurrentMediaTime(), pA = model.exactPosition
            try await Task.sleep(for: .milliseconds(2600))
            let a1 = CACurrentMediaTime()
            // 2. The iPhone's sound silent: only the TV is in the room.
            step = .tv
            link.send(TVMessage(kind: .volume, volume: model.volume))
            model.muteOwnSound(true)
            try await Task.sleep(for: .milliseconds(1400))
            let b0 = CACurrentMediaTime(), pB = model.exactPosition
            try await Task.sleep(for: .milliseconds(2600))
            let b1 = CACurrentMediaTime()
            marks = (a0, pA, a1, b0, pB, b1)
            // A moment more, so the last buffer is on the tape.
            try await Task.sleep(for: .milliseconds(200))
        } catch {
            problem = "Feel couldn't use the microphone just now. Try again."
        }
        // Everything back as it was, whatever happened.
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        model.muteOwnSound(false)
        link.send(TVMessage(kind: .volume, volume: model.volume))
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try? session.setActive(true)

        if let m = marks {
            step = .working
            let delay = Double(model.tvDelayMs) / 1000
            let loop = model.loop, duration = model.duration
            let found = await Task.detached(priority: .userInitiated) {
                // The speaker: from a little early (never, in practice) to a second and a half late.
                let s = Self.late(tape: tape, from: m.a0, to: m.a1, position: m.pA, file: file,
                                  lags: -0.15...1.5, loop: loop, duration: duration)
                // The TV: around where the delay puts it, with room for its own lag (a sound
                // bar, or HomePods it plays through).
                let t = Self.late(tape: tape, from: m.b0, to: m.b1, position: m.pB, file: file,
                                  lags: (delay - 0.6)...(delay + 2.6), loop: loop, duration: duration)
                return (s, t)
            }.value
            switch found {
            case let (s?, t?) where s.clarity >= Self.clear && t.clarity >= Self.clear:
                let want = model.tvDelayMs + Int(((s.late - t.late) * 1000).rounded())
                let r = PlayerModel.tvDelayRange
                heard = Heard(speakerLate: s.late, tvLate: t.late, speakerClarity: s.clarity, tvClarity: t.clarity,
                              suggested: min(max(want, r.lowerBound), r.upperBound))
            case let (s, t):
                lastClarity = (s?.clarity ?? 0, t?.clarity ?? 0)
                let speakerOK = (s?.clarity ?? 0) >= Self.clear
                problem = speakerOK
                    ? "Feel couldn't hear the TV clearly. Turn it up, hold the iPhone where you listen, and try again."
                    : "Feel couldn't hear your speaker clearly. Turn it up, keep the room quiet, and try again."
            }
        }
        // The route settles (turning the microphone off changes its description once more).
        try? await Task.sleep(for: .milliseconds(700))
        step = .idle
    }

    /// How clearly the speaker and the TV were found the last time it failed (for the self-test).
    @ObservationIgnored var lastClarity: (speaker: Float, tv: Float) = (0, 0)

    /// How late the sound on the tape between `from` and `to` is, against a song that was at
    /// `position` at `from`.
    nonisolated private static func late(tape: MicTape, from: Double, to: Double, position: Double, file: URL,
                                         lags: ClosedRange<Double>, loop: Bool, duration: Double) -> (late: Double, clarity: Float)? {
        guard let cut = tape.cut(from: from, to: to) else { return nil }
        let heard = DelayMath.resample(cut, from: tape.rate)
        let length = to - from
        // The song from the earliest place the heard sound could come from to the latest.
        let start = position - lags.upperBound
        let song = slice(file, from: start, seconds: length + (lags.upperBound - lags.lowerBound) + 0.05,
                         loop: loop, duration: duration)
        let shifts = 0...Int((lags.upperBound - lags.lowerBound) * DelayMath.rate)
        guard let f = DelayMath.locate(heard, in: song, range: shifts) else { return nil }
        return (lags.upperBound - Double(f.offset) / DelayMath.rate, f.clarity)
    }

    /// `seconds` of the song from `from` (which may lie before its beginning or run past its
    /// end: on loop the song wraps round, otherwise that part is silence), as mono at
    /// `DelayMath.rate`.
    nonisolated private static func slice(_ file: URL, from: Double, seconds: Double, loop: Bool, duration: Double) -> [Float] {
        guard let f = try? AVAudioFile(forReading: file) else { return [] }
        let sr = f.processingFormat.sampleRate
        let total = Int(f.length)
        let count = Int(seconds * sr)
        var mono = [Float](repeating: 0, count: count)
        var at = Int((from * sr).rounded())
        var filled = 0
        let chans = Int(f.processingFormat.channelCount)
        while filled < count {
            var src = at
            if loop, total > 0 { src = ((src % total) + total) % total }
            if src < 0 {
                // Before the song begins: silence up to its first sample.
                let skip = min(-src, count - filled)
                filled += skip; at += skip
                continue
            }
            if src >= total { break }
            let want = min(count - filled, total - src)
            guard let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(want)) else { break }
            f.framePosition = AVAudioFramePosition(src)
            guard (try? f.read(into: buf, frameCount: AVAudioFrameCount(want))) != nil,
                  buf.frameLength > 0, let ch = buf.floatChannelData else { break }
            let got = Int(buf.frameLength)
            for c in 0..<chans {
                for i in 0..<got { mono[filled + i] += ch[c][i] / Float(chans) }
            }
            filled += got; at += got
        }
        return DelayMath.resample(mono, from: sr)
    }
}

/// What the microphone hears, kept in memory while Feel listens, with the moment each piece
/// was heard (the iPhone's clock), so a stretch of it can be cut out by time.
final class MicTape: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    /// Where a piece that began at `time` starts in `samples`.
    private var marks: [(time: Double, index: Int)] = []
    var rate: Double = 48000

    func add(_ buffer: AVAudioPCMBuffer, when: AVAudioTime) {
        guard let ch = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength)
        let time = when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime)
            : CACurrentMediaTime() - Double(n) / rate
        lock.lock(); defer { lock.unlock() }
        marks.append((time, samples.count))
        samples.append(contentsOf: UnsafeBufferPointer(start: ch[0], count: n))
    }

    /// The samples heard between two moments, or nil when the tape does not cover them.
    func cut(from: Double, to: Double) -> [Float]? {
        lock.lock(); defer { lock.unlock() }
        func index(_ t: Double) -> Int? {
            guard let m = marks.last(where: { $0.time <= t }) else { return nil }
            return m.index + Int(((t - m.time) * rate).rounded())
        }
        guard let a = index(from), let b = index(to), a >= 0, b <= samples.count, b - a > 1024 else { return nil }
        return Array(samples[a..<b])
    }
}
