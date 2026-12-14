import SwiftUI
import UserNotifications

@main
struct FeelApp: App {
    @State private var showIntro = true
    @State private var store = Store()
    @State private var screenCorner: CGFloat = 47
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Reminder.registerDefault()
        // Widget and Live Activity buttons run inside the app, even when iOS starts it in the
        // background for them, so they are wired here rather than in a view.
        let model = PlayerModel.shared
        FeelRemote.toggle = { model.togglePlay() }
        FeelRemote.waiting = { model.press != nil }
        FeelRemote.volume = { model.volume = Float(min(max(Double(model.volume) + $0, 0), 1)) }
        FeelRemote.hide = { LiveFeel.hide() }
        FeelRemote.loop = { model.loop.toggle() }
        // Feel's notifications show as banners while Feel is open; Feel TV is looked for on the Wi-Fi.
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
        FeelTVLink.shared.start()
        // The Apple TV remote, through Feel TV.
        FeelTVLink.shared.onRemote = { action in
            switch action {
            case "toggle": model.togglePlay()
            case "back": model.skip(forward: false)
            case "forward": model.skip(forward: true)
            case "loop": model.loop.toggle()
            case "flip": MirrorUI.shared.flipRequests += 1
            default: break
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                // Reads the screen's own corner radius; every card and button follows it.
                ScreenCornerProbe { if $0 > 0 { screenCorner = $0 } }
                    .ignoresSafeArea()
                ContentView()
                // Feel is a subscription: until it is active (trial included), the paywall covers the app.
                if store.checked && !store.isSubscribed {
                    Paywall(store: store)
                        .transition(.opacity)
                        .zIndex(0.5)
                }
                // Feel's own question before Apple's notification alert.
                NotifyAskCard()
                    .zIndex(0.8)
                if showIntro {
                    IntroView()
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            .environment(\.screenCorner, screenCorner)
            .environment(store)
            #if DEBUG
            .task {
                let args = CommandLine.arguments
                if args.contains("-selfTestDelay") { await SelfTest.runDelay() }
                if args.contains("-selfTestSync") { await SelfTest.runSync() }
                if args.contains("-selfTestListen") { await SelfTest.runListen() }
                if args.contains("-selfTestLights") { await SelfTest.runLights() }
            }
            .overlay { if CommandLine.arguments.contains("-widgetPreview") { WidgetPreview().ignoresSafeArea() } }
            #endif
            .task {
                // The launch screen is already black, so the intro reads as one black screen for 2 seconds.
                try? await Task.sleep(for: .seconds(2))
                withAnimation(.easeOut(duration: 0.35)) { showIntro = false }
                await Reminder.schedule()
            }
            // Coming back from the Settings app picks up a new reminder time.
            .onChange(of: scenePhase) {
                if scenePhase == .active && !showIntro { Task { await Reminder.schedule() } }
            }
        }
    }
}

/// Black screen with the app icon and "Feel" below it.
private struct IntroView: View {
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 18) {
                Image("Logo")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 120, height: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 27, style: .continuous).stroke(Color(white: 0.2), lineWidth: 1))
                Text("Feel")
                    .font(.system(size: 34, weight: .bold))
                    .italic()
                    .foregroundStyle(.white)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Feel")
    }
}

/// A full-screen UIKit view whose corners are concentric with its container (the window, whose
/// corners are the display's); its effective radius is the screen's own corner radius.
private struct ScreenCornerProbe: UIViewRepresentable {
    var onRadius: (CGFloat) -> Void
    func makeUIView(context: Context) -> Probe {
        let v = Probe()
        v.onRadius = onRadius
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ v: Probe, context: Context) { v.onRadius = onRadius }
    final class Probe: UIView {
        var onRadius: (CGFloat) -> Void = { _ in }
        private var last: CGFloat = -1
        private var configured = false
        override func layoutSubviews() {
            super.layoutSubviews()
            guard #available(iOS 26.0, *) else { return }
            // Set once: setting it again on every layout pass asks for another pass, and on
            // iOS 27.2 that loops forever on the first frame (black screen, then killed).
            if !configured {
                configured = true
                cornerConfiguration = .corners(radius: .containerConcentric())
            }
            let r = effectiveRadius(corner: .allCorners)
            if r != last {
                last = r
                DispatchQueue.main.async { [onRadius] in onRadius(r) }
            }
        }
    }
}

