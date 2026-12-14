import Foundation
import UserNotifications

/// One local notification a day. Its time is set in the Settings app (Apps > Feel > Reminder),
/// 9:00 PM unless changed; "Off" stops it. Feel reschedules it each time it opens.
enum Reminder {
    /// Minutes after midnight, or -1 for off. Written by Settings.bundle.
    static let key = "reminderMinutes"
    static let defaultMinutes = 21 * 60
    private static let id = "feel.daily"

    static func registerDefault() {
        UserDefaults.standard.register(defaults: [key: defaultMinutes])
    }

    /// Schedules the daily reminder when notifications are allowed. With `ask`, Feel's own card
    /// asks first (after the first goal is set); otherwise nothing is asked.
    @MainActor
    static func schedule(ask: Bool = false) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let minutes = UserDefaults.standard.integer(forKey: key)
        guard minutes >= 0 else { return }
        let ok = ask ? await NotifyAsk.shared.ask(NotifyAsk.reminderReason) : await NotifyAsk.shared.allowed()
        guard ok else { return }
        let content = UNMutableNotificationContent()
        content.body = "Remember how you feel, play that music from your iPhone folder now."
        content.sound = .default
        var when = DateComponents()
        when.hour = minutes / 60
        when.minute = minutes % 60
        let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: true)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
