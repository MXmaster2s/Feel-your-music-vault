import ActivityKit
import AppIntents
import Foundation

/// The Live Activity Feel keeps running: it shows in the Dynamic Island once you leave the app,
/// and on the Lock Screen and in Notification Center, laid out the same way in both.
struct FeelActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var track: String
        var isPlaying: Bool
        var volume: Double
        var hasFolder: Bool
        /// SF Symbol of where the sound goes (airplayaudio, headphones, iphone…).
        var outputIcon: String
        /// A Play/Pause press still reaching the speaker: the ring around the button fills from
        /// `pressStart` to `pressEnd`, as it does in the app.
        var pressStart: Date?
        var pressEnd: Date?
        /// For the large Home Screen widget (optional so older saved states still read).
        var loop: Bool? = nil
        var duration: Double? = nil
        /// Seconds into the song at `asOf`; while playing, the widget counts on from there.
        var elapsed: Double? = nil
        var asOf: Date? = nil
    }
}

/// The latest state, shared with the Home Screen widget through the app group.
enum FeelShared {
    static let group = "group.fyi.roh.feel"
    static let widgetKind = "FeelWidget"
    /// The goals widget (Home Screen and Lock Screen).
    static let goalsWidgetKind = "FeelGoals"
    /// The goals set on the back of the card (up to two), for the goals widget.
    static func saveGoals(_ goals: [String]) { UserDefaults(suiteName: group)?.set(goals, forKey: "goals") }
    static func loadGoals() -> [String] { UserDefaults(suiteName: group)?.stringArray(forKey: "goals") ?? [] }
    private static let key = "state"
    static func save(_ state: FeelActivityAttributes.ContentState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults(suiteName: group)?.set(data, forKey: key)
    }
    static func load() -> FeelActivityAttributes.ContentState? {
        guard let data = UserDefaults(suiteName: group)?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(FeelActivityAttributes.ContentState.self, from: data)
    }
}

/// Links from the Live Activity's buttons into the app.
enum FeelLink {
    static let folder = URL(string: "feel://folder")!
    static let mp3 = URL(string: "feel://mp3")!
    static let bluetooth = URL(string: "feel://bluetooth")!
    /// The goals widget: Feel opens on "set your goal".
    static let goals = URL(string: "feel://goals")!
}

/// Play/Pause from the Dynamic Island or the Lock Screen. A Live Activity intent runs inside the
/// app's own process, where the player is. It stays until the press has reached the speaker, so
/// the app keeps running long enough to clear the filling ring.
struct TogglePlayIntent: LiveActivityIntent, AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Play or pause"
    init() {}
    func perform() async throws -> some IntentResult {
        await MainActor.run { FeelRemote.toggle?() }
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(100))
            if await MainActor.run(body: { FeelRemote.waiting?() ?? false }) == false { break }
        }
        return .result()
    }
}

/// Volume down or up by 10%.
struct VolumeIntent: LiveActivityIntent, AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Change volume"
    @Parameter(title: "Louder") var up: Bool
    init() {}
    init(up: Bool) { self.up = up }
    func perform() async throws -> some IntentResult {
        let step = up ? 0.1 : -0.1
        await MainActor.run { FeelRemote.volume?(step) }
        return .result()
    }
}

/// Removes the Live Activity; Feel keeps running. It comes back the next time Feel is opened
/// and left.
struct HideIslandIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Hide Feel from the Dynamic Island"
    init() {}
    func perform() async throws -> some IntentResult {
        await MainActor.run { FeelRemote.hide?() }
        return .result()
    }
}

/// Loop on or off, from the large Home Screen widget.
struct LoopIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Loop the song"
    init() {}
    func perform() async throws -> some IntentResult {
        await MainActor.run { FeelRemote.loop?() }
        return .result()
    }
}

/// Set by the app; empty in the widget extension.
@MainActor
enum FeelRemote {
    static var toggle: (() -> Void)?
    static var waiting: (() -> Bool)?
    static var volume: ((Double) -> Void)?
    static var hide: (() -> Void)?
    static var loop: (() -> Void)?
}
