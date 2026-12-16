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

    /// Rohit's own songs, made with ElevenLabs: $2 each, bought once and kept for life. The
    /// files ship inside Feel (Originals/) and play only once bought. The first, Spark, is free.
    struct Original: Identifiable, Hashable {
        let id: String
        let title: String
        /// The song's file name inside Originals/ (without .mp3); its note (.md) and film (.mp4) share it.
        let file: String
        /// Given away: its button shows the song's price struck through, then "Free" (owner, 16 Dec).
        var free = false
        /// The file inside the app, or nil when this build does not carry it.
        var url: URL? { Bundle.main.url(forResource: file, withExtension: "mp3", subdirectory: "Originals") }
        /// The song's film: silent, played in time with the song when the screen is pulled down.
        var video: URL? { Bundle.main.url(forResource: file, withExtension: "mp4", subdirectory: "Originals") }
        /// What "hear the lyrics" shows for this song: Rohit's note about the film it scores.
        var note: String {
            Bundle.main.url(forResource: file, withExtension: "md", subdirectory: "Originals")
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        }
    }
    /// Only songs that come with their film are sold (owner, 14 Dec): Mirror of Nobility and
    /// Sunlight Through the Trees wait until they have theirs.
    static let originals: [Original] = [
        // Product ID kept from its first name, Ascend Through Knowing (IDs never change).
        .init(id: "fyi.roh.feel.song.ascend_through_knowing", title: "Spark", file: "Spark", free: true),
    ]
    /// The songs this build carries.
    static var originalsInApp: [Original] { originals.filter { $0.url != nil } }
    /// Each song's product, by product ID (for its price in the buyer's currency).
    var songs: [String: Product] = [:]
    /// The songs this Apple Account owns.
    var ownedSongs: Set<String> = []
    /// Free songs this person has taken (kept on this device).
    var takenFree: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "feel.freeSongs") ?? [])
    func owns(_ song: Original) -> Bool { ownedSongs.contains(song.id) || takenFree.contains(song.id) }
    func takeFree(_ song: Original) {
        guard song.free else { return }
        takenFree.insert(song.id)
        UserDefaults.standard.set(Array(takenFree), forKey: "feel.freeSongs")
    }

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
            let all = try await Product.products(for: [Self.productID, Self.lifetimeID] + Self.originals.map(\.id))
            product = all.first { $0.id == Self.productID }
            lifetime = all.first { $0.id == Self.lifetimeID }
            songs = Dictionary(uniqueKeysWithValues: all.filter { p in Self.originals.contains { $0.id == p.id } }.map { ($0.id, $0) })
            if let sub = product?.subscription { eligibleForTrial = await sub.isEligibleForIntroOffer }
        } catch {}
        if product == nil { message = "Feel couldn't reach the App Store. Check your connection and try again." }
        await refresh()
    }

    func refresh() async {
        var active = false
        var forLife = false
        var trialEnd: Date?
        var owned: Set<String> = []
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil else { continue }
            if Self.originals.contains(where: { $0.id == t.productID }) {
                owned.insert(t.productID)
            } else if t.productID == Self.lifetimeID {
                forLife = true
            } else if t.productID == Self.productID, (t.expirationDate ?? .distantFuture) > Date() {
                active = true
                if t.offerType == .introductory { trialEnd = t.expirationDate }
            }
        }
        ownsLifetime = forLife
        ownedSongs = owned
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
        guard await NotifyAsk.shared.ask(NotifyAsk.trialReason) else { return }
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

    /// Buys the chosen product (the monthly plan when none is given). True once it is owned.
    @discardableResult
    func purchase(_ chosen: Product? = nil) async -> Bool {
        guard let product = chosen ?? product else { return false }
        busy = true
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                if case .verified(let t) = verification { await t.finish() }
                await refresh()
                return true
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
        return false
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
