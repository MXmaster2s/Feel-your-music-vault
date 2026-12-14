import StoreKit
import SwiftUI

/// Shown until Feel is unlocked. Two plans: Lifetime (one payment, the best deal) and Monthly
/// (a gentle start: 7 days free before anything is charged). Prices, the trial and the period
/// all come from StoreKit (never typed in), and the screen states what Apple requires: price,
/// period, that the subscription renews, and how to cancel.
struct Paywall: View {
    @Bindable var store: Store
    @Environment(\.screenCorner) private var screen
    private let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    private let privacy = URL(string: "https://feelmusic.app/privacy/")!
    @State private var redeeming = false
    /// Monthly is chosen at first: it starts with the free trial, so nothing is charged today.
    @State private var plan: Plan = .monthly
    enum Plan { case lifetime, monthly }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 22) {
                    Image("Logo")
                        .resizable()
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color(white: 0.2), lineWidth: 1))
                        .padding(.top, 40)
                    VStack(spacing: 6) {
                        Text("Feel").font(.system(size: 34, weight: .bold)).italic()
                        Text("Your private music folder, seen and heard.")
                            .font(.system(size: 16))
                            .foregroundStyle(Color(white: 0.6))
                            .multilineTextAlignment(.center)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        feature("folder.fill", "Open your own music folder and its notes")
                        feature("opticaldisc.fill", "Watch each song turn and light up on the beat")
                        feature("target", "Set a goal and loop one song until it's done")
                        feature("lock.fill", "Private: nothing leaves your device")
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(white: 0.07), in: screenRounded(screen, inset: 24))

                    purchaseArea

                    if store.canPay { codeRow }

                    if let message = store.message {
                        Text(message)
                            .font(.system(size: 14))
                            .foregroundStyle(Color(white: 0.7))
                            .multilineTextAlignment(.center)
                    }

                    HStack(spacing: 18) {
                        Button("Restore Purchases") { Task { await store.restore() } }
                        Link("Terms of Use", destination: terms)
                        Link("Privacy Policy", destination: privacy)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(white: 0.6))
                    .padding(.bottom, 30)
                }
                .padding(.horizontal, 24)
                .foregroundStyle(.white)
            }
        }
        .disabled(store.busy)
        // Apple's own sheet for entering an offer code (such as a free first year).
        .offerCodeRedemption(isPresented: $redeeming) { _ in
            Task { await store.refresh() }
        }
    }

    /// A field-like button that opens Apple's code sheet.
    private var codeRow: some View {
        HStack(spacing: 12) {
            Button { redeeming = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "ticket")
                    Text("Redeem code")
                    Spacer(minLength: 0)
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(white: 0.85))
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(Color(white: 0.07), in: Capsule())
                .overlay(Capsule().stroke(Color(white: 0.25), lineWidth: 1))
            }
            .accessibilityHint("Opens Apple's sheet to enter an offer code")
        }
    }

    @ViewBuilder private var purchaseArea: some View {
        if !store.canPay {
            Text("Purchases are turned off on this device (Screen Time or a work profile). Ask the device's owner to allow them, then come back.")
                .font(.system(size: 14))
                .foregroundStyle(Color(white: 0.7))
                .multilineTextAlignment(.center)
        } else if let monthly = store.product {
            let lifetime = store.lifetime
            let chosen = plan == .lifetime ? (lifetime ?? monthly) : monthly
            VStack(spacing: 12) {
                if let lifetime {
                    planCard(.lifetime, title: "Lifetime", price: "\(lifetime.displayPrice) once", badge: "Best deal",
                             line: "Pay once and Feel is yours for good. \(monthsWorth(lifetime, monthly))")
                }
                planCard(.monthly, title: "Monthly", price: "\(monthly.displayPrice)/mo", badge: nil,
                         line: store.trialLength.map { "Good to get started: \($0) free trial. Nothing is charged to your Apple Account before it ends." }
                            ?? "Good to get started. Cancel anytime.")
                Button { Task { await store.purchase(chosen) } } label: {
                    HStack {
                        if store.busy { ProgressView().tint(.black) }
                        Text(buttonTitle(chosen, monthly: monthly))
                            .font(.system(size: 17, weight: .bold))
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Color(white: 0.95), in: screenRounded(screen, inset: 24))
                }
                .padding(.top, 4)
                if chosen.id == Store.productID, let days = store.trialDays {
                    TrialFlow(days: days, lead: Store.reminderLead,
                              price: "\(monthly.displayPrice)/\(store.periodWord == "month" ? "mo" : store.periodWord)")
                        .padding(.vertical, 6)
                }
                Text(finePrint(chosen))
                    .font(.system(size: 12))
                    .foregroundStyle(Color(white: 0.55))
                    .multilineTextAlignment(.center)
            }
        } else {
            Button { Task { await store.load() } } label: {
                Text("Try again")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Color(white: 0.95), in: screenRounded(screen, inset: 24))
            }
        }
    }

    /// One plan to choose: a dark card that turns white-edged when chosen.
    private func planCard(_ p: Plan, title: String, price: String, badge: String?, line: String) -> some View {
        let on = plan == p
        return Button { withAnimation(.easeOut(duration: 0.2)) { plan = p } } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(on ? Color.white : Color(white: 0.4))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(title).font(.system(size: 17, weight: .bold))
                        if let badge {
                            Text(badge)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color(white: 0.95), in: Capsule())
                        }
                        Spacer(minLength: 8)
                        Text(price).font(.system(size: 17, weight: .bold))
                    }
                    Text(line)
                        .font(.system(size: 14))
                        .foregroundStyle(Color(white: 0.65))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(.white)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(white: on ? 0.11 : 0.06), in: screenRounded(screen, inset: 24))
            .overlay(screenRounded(screen, inset: 24).stroke(on ? Color(white: 0.9) : Color(white: 0.2), lineWidth: on ? 2 : 1))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// "The price of 6 months." Lifetime against the monthly price, from the App Store's prices.
    private func monthsWorth(_ lifetime: Product, _ monthly: Product) -> String {
        guard monthly.price > 0 else { return "" }
        let n = Int((NSDecimalNumber(decimal: lifetime.price / monthly.price).doubleValue).rounded())
        return n > 1 ? "The price of \(n) months." : ""
    }

    private func buttonTitle(_ chosen: Product, monthly: Product) -> String {
        if chosen.id == Store.lifetimeID { return "Buy Feel for life, \(chosen.displayPrice)" }
        return store.trialLength.map { "Start \($0) free trial" } ?? "Subscribe for \(monthly.displayPrice)/\(store.periodWord)"
    }

    private func finePrint(_ chosen: Product) -> String {
        if chosen.id == Store.lifetimeID {
            return "One payment of \(chosen.displayPrice), charged to your Apple Account when you buy. No subscription: nothing renews."
        }
        let renew = "Renews every \(store.periodWord) at \(chosen.displayPrice) until you cancel. Cancel anytime in Settings > your name > Subscriptions, at least 24 hours before it renews."
        if let trial = store.trialLength {
            return "\(trial.prefix(1).uppercased() + trial.dropFirst()) free trial, then \(chosen.displayPrice)/\(store.periodWord), charged to your Apple Account when the trial ends. " + renew
        }
        return "\(chosen.displayPrice)/\(store.periodWord), charged to your Apple Account. " + renew
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 22).foregroundStyle(Color(white: 0.85))
            Text(text).font(.system(size: 15))
        }
    }
}

/// Today → a reminder → the first charge: what happens after "Start free trial", so nobody is
/// charged without notice.
private struct TrialFlow: View {
    var days: Int
    var lead: Int
    var price: String

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            step("lock.open.fill", "Today", "Start free trial", first: true)
            step("bell.fill", "Day \(max(days - lead, 1))", "Get reminded before payment")
            step("creditcard.fill", "Day \(days)", "Start \(price)", last: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Today the free trial starts. On day \(max(days - lead, 1)) Feel reminds you before payment. On day \(days), \(price) starts.")
    }

    private func step(_ icon: String, _ when: String, _ what: String, first: Bool = false, last: Bool = false) -> some View {
        VStack(spacing: 8) {
            ZStack {
                // The line joining the steps, behind each circle.
                HStack(spacing: 0) {
                    Rectangle().fill(first ? .clear : Color(white: 0.3)).frame(height: 2)
                    Rectangle().fill(last ? .clear : Color(white: 0.3)).frame(height: 2)
                }
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 38, height: 38)
                    .background(Color(white: 0.95), in: Circle())
            }
            Text(when)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(white: 0.55))
            Text(what)
                .font(.system(size: 14, weight: .semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity)
    }
}
