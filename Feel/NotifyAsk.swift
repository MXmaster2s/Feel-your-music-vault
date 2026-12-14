import SwiftUI
import UserNotifications

/// Feel asks before Apple does. Apple's notification alert cannot be changed by any app (its
/// "Don't Allow" is always the highlighted button), so Feel first shows its own small card, at the
/// moment a notification would help, saying exactly what it will send, with Allow as the main
/// button and Not now beside it. Only Allow brings up Apple's alert.
@MainActor
@Observable
final class NotifyAsk {
    static let shared = NotifyAsk()
    /// Feel's card is on screen, with this reason.
    var showing = false
    var reason = ""
    @ObservationIgnored private var waiter: CheckedContinuation<Bool, Never>?
    private static let notNowKey = "feel.notifyNotNow"

    static let reminderReason = "At 9 PM, Feel can remind you to play your music and come back to your goal. Change the time or turn it off in Settings."
    static let trialReason = "Two days before your free trial ends, Feel will tell you the price and the date, so nothing is charged by surprise."

    /// Notifications are already allowed (no question asked).
    func allowed() async -> Bool {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }

    /// Allowed already, or asked now with Feel's card first. "Not now" waits a week before
    /// Feel asks again; a refusal in Apple's alert is final (Settings can change it).
    func ask(_ why: String) async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        switch status {
        case .authorized, .provisional, .ephemeral: return true
        case .denied: return false
        default: break
        }
        if let last = UserDefaults.standard.object(forKey: Self.notNowKey) as? Date,
           Date().timeIntervalSince(last) < 7 * 86_400 { return false }
        guard waiter == nil else { return false }
        reason = why
        withAnimation(.spring(duration: 0.4)) { showing = true }
        let yes = await withCheckedContinuation { waiter = $0 }
        withAnimation(.easeOut(duration: 0.25)) { showing = false }
        guard yes else {
            UserDefaults.standard.set(Date(), forKey: Self.notNowKey)
            return false
        }
        try? await Task.sleep(for: .milliseconds(300))
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
    }

    func answer(_ yes: Bool) {
        waiter?.resume(returning: yes)
        waiter = nil
    }
}

/// Feel's own card before Apple's alert.
struct NotifyAskCard: View {
    var ask = NotifyAsk.shared
    var body: some View {
        ZStack(alignment: .bottom) {
            if ask.showing {
                Color.black.opacity(0.25).ignoresSafeArea()
                    .onTapGesture { ask.answer(false) }
                    .transition(.opacity)
                VStack(alignment: .leading, spacing: 14) {
                    Image(systemName: "bell")
                        .font(.system(size: 22, weight: .semibold))
                    Text("Can Feel remind you?")
                        .font(.system(size: 22, weight: .bold))
                    Text(ask.reason)
                        .font(.system(size: 16))
                        .foregroundStyle(Palette.soft)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("You decide. You can change this any time in Settings.")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.soft)
                    HStack(spacing: 10) {
                        Button { ask.answer(false) } label: {
                            Text("Not now").frame(maxWidth: .infinity).frame(height: 50)
                                .foregroundStyle(Palette.ink)
                                .background(Palette.bg, in: Capsule())
                        }
                        Button { ask.answer(true) } label: {
                            Text("Allow").fontWeight(.semibold).frame(maxWidth: .infinity).frame(height: 50)
                                .foregroundStyle(Palette.onInk)
                                .background(Palette.ink, in: Capsule())
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                    .font(.system(size: 17))
                    .buttonStyle(.plain)
                }
                .foregroundStyle(Palette.ink)
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(ask.showing)
    }
}
