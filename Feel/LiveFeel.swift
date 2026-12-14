import ActivityKit
import Foundation
import WidgetKit

/// Starts Feel's Live Activity while the app is open (the island hides it until you leave)
/// and keeps it current. Hidden from the island's close button until Feel is opened again.
@MainActor
enum LiveFeel {
    private static var activity: Activity<FeelActivityAttributes>?
    private static var hidden = false
    private static var lastWidgetState: FeelActivityAttributes.ContentState?

    static func show(_ state: FeelActivityAttributes.ContentState) {
        // The Home Screen widget shows the same, whether or not the island is hidden.
        if state != lastWidgetState {
            lastWidgetState = state
            FeelShared.save(state)
            WidgetCenter.shared.reloadTimelines(ofKind: FeelShared.widgetKind)
            // The goals widget carries Play/Pause and the volume too.
            WidgetCenter.shared.reloadTimelines(ofKind: FeelShared.goalsWidgetKind)
        }
        guard !hidden, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(state: state, staleDate: nil)
        if activity == nil {
            activity = Activity<FeelActivityAttributes>.activities.first { $0.activityState == .active }
        }
        if let activity, activity.activityState == .active {
            Task { await activity.update(content) }
        } else {
            activity = try? Activity.request(attributes: FeelActivityAttributes(), content: content)
        }
    }

    /// The island's close button: removes it now; Feel keeps playing.
    static func hide() {
        hidden = true
        activity = nil
        Task {
            for a in Activity<FeelActivityAttributes>.activities {
                await a.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    /// Opening Feel again lets the island come back when you leave.
    static func appOpened() { hidden = false }
}
