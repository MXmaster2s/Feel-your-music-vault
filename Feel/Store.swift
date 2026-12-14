import Observation
import StoreKit
import UserNotifications

/// Two ways to unlock Feel (prices set in App Store Connect; Apple sets the other regions):
/// the monthly subscription, $4.99 a month after a 7-day free trial, and Lifetime, $29.99 once.
/// Apple takes the commitment, runs the trial and charges; the app only asks StoreKit whether
/// either is owned.
@MainActor
@Observable
final class Store {
    static let productID = "fyi.roh.feel.monthly"
    static let lifetimeID = "fyi.roh.feel.lifetime"

    /// The monthly subscription.
    var product: Product?
    /// Lifetime: one payment, never renews.
    var lifetime: Product?
    /// Feel was bought for life (so there is no subscription to manage).
    var ownsLifetime = false
    var isSubscribed = false
    /// True once the current entitlements have been read at least once.
    var checked = false
    var eligibleForTrial = true
    var busy = false
    var message: String?
    var canPay: Bool { AppStore.canMakePayments }

    @ObservationIgnored private var updates: Task<Void, Never>?

    init() {
        // Purchases made elsewhere (another device, Family Sharing, a renewal) arrive here.
        updates = Task.detached { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
        Task { await load() }
        // The trial (or subscription) started from Feel's page in the App Store: the App Store
        // opens Feel and hands it the purchase to finish here.
        intents = Task { [weak self] in
            for await intent in PurchaseIntent.intents {
                await self?.purchase(intent.product)
            }
        }
    }

    @ObservationIgnored private var intents: Task<Void, Never>?

    func load() async {
        message = nil
        do {
            let all = try await Product.products(for: [Self.productID, Self.lifetimeID])
            product = all.first { $0.id == Self.productID }
            lifetime = all.first { $0.id == Self.lifetimeID }
            if let sub = product?.subscription { eligibleForTrial = await sub.isEligibleForIntroOffer }
        } catch {}
        if product == nil { message = "Feel couldn't reach the App Store. Check your connection and try again." }
        await refresh()
    }

    func refresh() async {
        var active = false
        var forLife = false
        var trialEnd: Date?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil else { continue }
            if t.productID == Self.lifetimeID {
                forLife = true
            } else if t.productID == Self.productID, (t.expirationDate ?? .distantFuture) > Date() {
                active = true
                if t.offerType == .introductory { trialEnd = t.expirationDate }
            }
        }
        ownsLifetime = forLife
        isSubscribed = active || forLife
        checked = true
        await scheduleTrialReminder(endingAt: trialEnd)
    }

    private static let trialReminderID = "feel.trial.reminder"
    /// Days before the first charge that Feel's own reminder arrives.
    static let reminderLead = 2

    /// The promise on the paywall: a notification from Feel two days before the trial turns into
    /// a paid month, saying the price, the date, and how to cancel. Apple's own emails are not
    /// guaranteed for a 7-day trial, so Feel does not rely on them.
    private func scheduleTrialReminder(endingAt end: Date?) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.trialReminderID])
        guard let end else { return }
        let fire = end.addingTimeInterval(-Double(Self.reminderLead) * 86_400)
        guard fire > Date() else { return }
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let price = product?.displayPrice ?? ""
        let content = UNMutableNotificationContent()
        content.title = "Your Feel trial ends in \(Self.reminderLead) days"
        content.body = "On \(end.formatted(date: .abbreviated, time: .shortened)), \(price)/\(periodWord) will be charged to your Apple Account. To stop it, cancel in Settings > your name > Subscriptions before then."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: fire.timeIntervalSinceNow, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: Self.trialReminderID, content: content, trigger: trigger))
    }

    /// The trial's length in days (7 for a one-week trial).
    var trialDays: Int? {
        guard trialLength != nil, let p = product?.subscription?.introductoryOffer?.period else { return nil }
        switch p.unit {
        case .day: return p.value
        case .week: return p.value * 7
        case .month: return p.value * 30
        case .year: return p.value * 365
        @unknown default: return nil
        }
    }

    func purchase(_ chosen: Product? = nil) async {
        guard let product = chosen ?? product else { return }
        busy = true
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                if case .verified(let t) = verification { await t.finish() }
                await refresh()
            case .pending:
                message = "Your purchase is waiting for approval."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            message = "The purchase didn't go through. Please try again."
        }
    }

    func restore() async {
        busy = true
        defer { busy = false }
        try? await AppStore.sync()
        await refresh()
        if !isSubscribed { message = "No Feel purchase or active subscription was found for this Apple Account." }
    }

    /// "7-day" for a one-week trial, "1-month" for a month, and so on.
    var trialLength: String? {
        guard eligibleForTrial, let offer = product?.subscription?.introductoryOffer,
              offer.paymentMode == .freeTrial else { return nil }
        let p = offer.period
        switch p.unit {
        case .day: return "\(p.value)-day"
        case .week: return "\(p.value * 7)-day"
        case .month: return "\(p.value)-month"
        case .year: return "\(p.value)-year"
        @unknown default: return nil
        }
    }

    /// "month" for a monthly plan.
    var periodWord: String {
        switch product?.subscription?.subscriptionPeriod.unit {
        case .day?: return "day"
        case .week?: return "week"
        case .year?: return "year"
        default: return "month"
        }
    }
}
