#if DEBUG
import Foundation

/// Run from the Mac on a real iPhone with the launch argument `-selfTestDelay`: plays the song,
/// has Feel TV play along, moves the delay through its range and prints each step. Debug builds
/// only; never in a TestFlight or App Store build.
@MainActor
enum SelfTest {
    static func log(_ s: String) {
        print("FEELTEST \(s)")
        fflush(stdout)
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
}
#endif
