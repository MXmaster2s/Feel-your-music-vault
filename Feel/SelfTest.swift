#if DEBUG
import Foundation
import QuartzCore

/// Run from the Mac on a real iPhone with the launch argument `-selfTestDelay`: plays the song,
/// has Feel TV play along, moves the delay through its range and prints each step. Debug builds
/// only; never in a TestFlight or App Store build.
@MainActor
enum SelfTest {
    static func log(_ s: String) {
        print("FEELTEST \(s)")
        fflush(stdout)
        // Also kept in Documents/selftest.log, which the Mac can read from the simulator.
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("selftest.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data((s + "\n").utf8)); try? h.close()
        } else {
            try? Data((s + "\n").utf8).write(to: url)
        }
    }

    static func runDelay() async {
        let m = PlayerModel.shared, link = FeelTVLink.shared
        try? await Task.sleep(for: .seconds(3))
        log("start; route=\(m.outputName) bluetooth=\(m.onBluetooth) song=\(m.trackName)")
        for i in 0..<40 {
            if link.connected != nil { break }
            try? await Task.sleep(for: .milliseconds(500))
            if i % 6 == 5 { log("waiting for Feel TV; found \(link.tvs.count)") }
        }
        log("feelTV=\(link.connected?.displayName ?? "none")")
        if !m.isPlaying { m.togglePlay() }
        try? await Task.sleep(for: .seconds(3))
        log("playing=\(m.isPlaying) at \(String(format: "%.1f", m.current))")
        m.playAlongNow()
        try? await Task.sleep(for: .seconds(3))
        log("soundOnTV=\(link.soundOnTV) playsAlong=\(m.playsAlong) showDelay=\(m.showTVDelay) delay=\(m.tvDelayMs)")
        let before = m.tvDelayMs
        for d in [1, 1, 1, -1, 10, 10, -10, 100, -100, 2000, -3000] {
            m.nudgeTVDelay(d)
            try? await Task.sleep(for: .milliseconds(300))
            log("nudge \(d) -> \(m.tvDelayMs) ms")
        }
        m.nudgeTVDelay(before - m.tvDelayMs)
        try? await Task.sleep(for: .seconds(3))
        log("delay back to \(m.tvDelayMs); playing=\(m.isPlaying) at \(String(format: "%.1f", m.current)); soundOnTV=\(link.soundOnTV)")
        if m.isPlaying { m.togglePlay() }
        m.showTVDelay = false
        if link.soundOnTV { link.stopSound() }
        log("done")
    }

    /// Both devices playing: Feel TV connected, the song running, Feel TV playing along.
    private static func playAlong() async -> Bool {
        let m = PlayerModel.shared, link = FeelTVLink.shared
        try? await Task.sleep(for: .seconds(3))
        log("start; route=\(m.outputName) bluetooth=\(m.onBluetooth) song=\(m.trackName)")
        for i in 0..<40 {
            if link.connected != nil { break }
            try? await Task.sleep(for: .milliseconds(500))
            if i % 6 == 5 { log("waiting for Feel TV; found \(link.tvs.count)") }
        }
        guard link.connected != nil else { log("no Feel TV; stopping"); return false }
        log("feelTV=\(link.connected?.displayName ?? "none")")
        if !m.isPlaying { m.togglePlay() }
        try? await Task.sleep(for: .seconds(3))
        m.playAlongNow()
        try? await Task.sleep(for: .seconds(4))
        log("playing=\(m.isPlaying) soundOnTV=\(link.soundOnTV) playsAlong=\(m.playsAlong) delay=\(m.tvDelayMs)")
        return m.playsAlong && m.isPlaying
    }

    private static func ms(_ s: Double?) -> String { s.map { String(format: "%.1f ms", $0 * 1000) } ?? "none" }

    /// `-selfTestSync`: the two clocks and how far off Feel TV finds itself, through plays,
    /// seeks, a delay change and a pause. No microphone.
    static func runSync() async {
        let m = PlayerModel.shared, link = FeelTVLink.shared
        guard await playAlong() else { return }
        log("clock: apart=\(ms(link.clockApart)) quickest answer=\(ms(link.clockTook))")
        func watch(_ label: String, seconds: Int) async {
            let before = link.tvDriftReports
            var worst = 0.0, last: Double?
            for _ in 0..<(seconds * 2) {
                try? await Task.sleep(for: .milliseconds(500))
                if let d = link.lastTVDrift, link.tvDriftReports > before { worst = max(worst, abs(d)); last = d }
            }
            log("\(label): reports=\(link.tvDriftReports - before) last=\(ms(last)) worst=\(String(format: "%.1f ms", worst * 1000))")
        }
        await watch("steady", seconds: 8)
        link.lastTVDrift = nil
        m.seek(to: min(m.current + 20, max(m.duration - 30, 0)))
        try? await Task.sleep(for: .seconds(3))
        await watch("after seek", seconds: 6)
        m.nudgeTVDelay(137)
        try? await Task.sleep(for: .seconds(3))
        await watch("after delay +137 (now \(m.tvDelayMs))", seconds: 6)
        m.nudgeTVDelay(-137)
        m.togglePlay()
        try? await Task.sleep(for: .seconds(2))
        m.togglePlay()
        try? await Task.sleep(for: .seconds(4))
        await watch("after pause and play", seconds: 6)
        // Through the end of the song and round to its start, as on loop.
        let wasLoop = m.loop
        m.loop = true
        link.lastTVDrift = nil
        m.seek(to: max(m.duration - 6, 0))
        try? await Task.sleep(for: .seconds(2))
        // The iPhone's own step over the end, against the clock: its place 1 s before the end
        // and 2 s after it should be exactly that much clock time apart.
        let t1 = m.exactPosition, h1 = CACurrentMediaTime()
        var seen = link.tvDriftReports
        var signed: [String] = []
        var worstLoop = 0.0
        var lastT = t1, lastH = h1
        var odd: [String] = []
        for _ in 0..<240 {
            try? await Task.sleep(for: .milliseconds(50))
            let t = m.exactPosition, h = CACurrentMediaTime()
            var step = t - lastT
            if step < -m.duration / 2 { step += m.duration }
            if abs(step - (h - lastH)) > 0.03 {
                odd.append(String(format: "%.2f->%.2f in %.0f ms (playing=%@)", lastT, t, (h - lastH) * 1000, m.isPlaying ? "y" : "n"))
            }
            lastT = t; lastH = h
            if link.tvDriftReports > seen, let d = link.lastTVDrift {
                seen = link.tvDriftReports
                worstLoop = max(worstLoop, abs(d))
                signed.append(String(format: "%.1f@%.1f", d * 1000, m.exactPosition))
            }
        }
        let t2 = m.exactPosition, h2 = CACurrentMediaTime()
        let slip = ((t2 < t1 ? t2 + m.duration : t2) - t1) - (h2 - h1)
        log("iPhone steps that did not match the clock: \(odd.isEmpty ? "none" : odd.joined(separator: "; "))")
        log("through the loop (loop=\(m.loop)): TV reports (ms@iPhone place) \(signed.joined(separator: " ")) worst=\(String(format: "%.1f ms", worstLoop * 1000)); iPhone's own step against the clock \(String(format: "%.1f ms", slip * 1000))")
        log("after the loop: iPhone at \(String(format: "%.1f", m.current)) s of \(String(format: "%.1f", m.duration)) s, playing=\(m.isPlaying)")
        m.loop = wasLoop
        log("clock: apart=\(ms(link.clockApart)) quickest answer=\(ms(link.clockTook))")
        if m.isPlaying { m.togglePlay() }
        m.showTVDelay = false
        if link.soundOnTV { link.stopSound() }
        log("done")
    }

    /// `-selfTestLights`: watches the three rows for 20 seconds of the song and counts how
    /// often any one light comes on within a second (the limit is three), and how many
    /// different pictures the lights made.
    static func runLights() async {
        let m = PlayerModel.shared
        try? await Task.sleep(for: .seconds(3))
        if !m.isPlaying { m.togglePlay() }
        try? await Task.sleep(for: .seconds(3))
        var last = m.masks
        var ons: [[Double]] = Array(repeating: [], count: 18)
        var pictures = Set<[Int]>()
        var changes = 0
        // The hole screen: 240 pills (12 columns of 20 rows), each with its own lights.
        let pills = (0..<240).map { ($0 % 12 - 6, $0 / 12 - 6) }
        var holeLast = pills.map { m.holeMask(column: $0.0, row: $0.1, favour: 1) }
        var holeOns: [[Double]] = Array(repeating: [], count: pills.count * 6)
        var holePulse = m.pulse
        var offBeat = 0, holeChanges = 0, pulses = 0
        var together: [Int] = []
        let start = CACurrentMediaTime()
        while CACurrentMediaTime() - start < 20 {
            try? await Task.sleep(for: .milliseconds(6))
            let tt = CACurrentMediaTime()
            let holeNow = pills.map { m.holeMask(column: $0.0, row: $0.1, favour: 1) }
            if holeNow != holeLast {
                // A change while the half-beat count stood still would be a change off the beat.
                if m.pulse == holePulse { offBeat += 1 } else { pulses += 1 }
                var changed = 0
                for (k, (a, z)) in zip(holeLast, holeNow).enumerated() where a != z {
                    changed += 1
                    let cameOn = z & ~a
                    for bit in 0..<6 where cameOn & (1 << bit) != 0 { holeOns[k * 6 + bit].append(tt) }
                }
                together.append(changed)
                holeChanges += 1
                holeLast = holeNow
            }
            holePulse = m.pulse
            let now = m.masks
            guard now != last, now.count == 3, last.count == 3 else { last = now; continue }
            let t = CACurrentMediaTime()
            for r in 0..<3 {
                let cameOn = now[r] & ~last[r]
                for b in 0..<6 where cameOn & (1 << b) != 0 { ons[r * 6 + b].append(t) }
            }
            pictures.insert(now)
            changes += 1
            last = now
        }
        var worst = 0
        for t in ons {
            for (i, a) in t.enumerated() { worst = max(worst, t[i...].prefix { $0 - a < 1 }.count) }
        }
        let perRow = (0..<3).map { r in (0..<6).reduce(0) { $0 + ons[r * 6 + $1].count } }
        log("lights: song=\(m.trackName) calm=\(m.calm) changes=\(changes) different pictures=\(pictures.count) lights on per row=\(perRow) most flashes of one light in a second=\(worst)")
        var holeWorst = 0
        for t in holeOns {
            for (i, a) in t.enumerated() { holeWorst = max(holeWorst, t[i...].prefix { $0 - a < 1 }.count) }
        }
        let share = together.isEmpty ? 0 : together.reduce(0, +) * 100 / (together.count * pills.count)
        let alike = Dictionary(grouping: holeLast, by: { $0 }).values.map(\.count).max() ?? 0
        let lit = holeLast.reduce(0) { $0 + $1.nonzeroBitCount } * 100 / (pills.count * 6)
        log("hole screen: 240 pills; changes=\(holeChanges) on a hit=\(pulses) between hits=\(offBeat); hits heard (bass, middle, top, beat)=\(m.hitLog.map { $0.last?.index ?? 0 }); pills changing at one hit=\(share)% on average; most pills alike at the end=\(alike); lights on at the end=\(lit)%; most flashes of one light in a second=\(holeWorst)")
        if m.isPlaying { m.togglePlay() }
        log("done")
    }

    /// `-selfTestListen`: listens, uses the suggested delay, listens again; the second listen
    /// should find both in step.
    static func runListen() async {
        let m = PlayerModel.shared, link = FeelTVLink.shared, ear = DelayListener.shared
        guard await playAlong() else { return }
        let before = m.tvDelayMs
        for round in 1...2 {
            log("listen \(round): delay=\(m.tvDelayMs); listening (the microphone question may be on the iPhone's screen)")
            await ear.listen()
            if let h = ear.heard {
                log("listen \(round): speaker late \(ms(h.speakerLate)) (clarity \(String(format: "%.0f", h.speakerClarity))), TV late \(ms(h.tvLate)) (clarity \(String(format: "%.0f", h.tvClarity))), suggested \(h.suggested) ms")
                m.setTVDelay(h.suggested)
                try? await Task.sleep(for: .seconds(4))
            } else {
                log("listen \(round): no answer: \(ear.problem ?? "?") clarity speaker=\(ear.lastClarity.speaker) tv=\(ear.lastClarity.tv)")
                break
            }
        }
        log("delay was \(before), is \(m.tvDelayMs); playing=\(m.isPlaying)")
        if m.isPlaying { m.togglePlay() }
        m.showTVDelay = false
        if link.soundOnTV { link.stopSound() }
        log("done")
    }
}

import SwiftUI

/// `-widgetPreview`: the goals widget's bodies at their Home Screen and Lock Screen sizes,
/// drawn inside the app so they can be checked on the simulator.
struct WidgetPreview: View {
    private let playing = FeelState(track: "my-music.mp3", isPlaying: true, volume: 0.6, hasFolder: true,
                                    outputIcon: "iphone", pressStart: nil, pressEnd: nil)
    private let two = ["Finish the first chapter of my book", "Run 5 km without stopping before Sunday morning"]
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack(spacing: 14) {
                    box(GoalsWidgetBody(goals: two, state: playing, small: true), w: 158, h: 158)
                    box(GoalsWidgetBody(goals: [], state: playing, small: true), w: 158, h: 158)
                }
                box(GoalsWidgetBody(goals: two, state: playing), w: 338, h: 158)
                box(GoalsWidgetBody(goals: [two[0]], state: playing), w: 338, h: 158)
                box(GoalsWidgetBody(goals: [], state: playing), w: 338, h: 158)
                GoalsLockBody(goals: two).foregroundStyle(.white).frame(width: 160, height: 60)
                    .padding(6).background(Color(white: 0.3), in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(.top, 70)
            .frame(maxWidth: .infinity)
        }
        .background(Color(white: 0.5))
    }
    private func box(_ v: some View, w: CGFloat, h: CGFloat) -> some View {
        v.padding(16).frame(width: w, height: h).background(.black, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
#endif
