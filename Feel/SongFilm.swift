import AVFoundation
import SwiftUI

/// A song's film: a bought song's own, or a video with the song's name in the Music Vault.
///
/// Pulling the screen down opens it. The darkness comes out of the Dynamic Island the way the
/// island itself grows (compact, then expanded like a Live Activity, then the whole screen),
/// following the thumb, while the cards are drawn down towards a white light on the bottom edge
/// (the "white hole"). Let go before `PullPhysics.threshold` and everything springs back like an
/// elastic wave; past it, the black hole takes the whole screen and only then the film opens
/// from the centre, the way it was shot (a landscape film fills the screen sideways). A tap
/// anywhere runs the same motion backwards.
///
/// The film has no sound. It follows the song: film time = song time. A longer film starts again
/// when the song loops; a shorter one leaves the screen black until the song comes round.
enum PullPhysics {
    /// How far the thumb travels (points) to take the whole screen.
    static let threshold: CGFloat = 300
    /// The island's shapes, as iOS draws them.
    static let compact = CGSize(width: 126, height: 37)
    static func expanded(_ screen: CGSize) -> CGSize { CGSize(width: screen.width - 20, height: 160) }
}

/// The black hole and the white light, drawn over the app from `pull` (0 closed, 1 the whole screen).
struct BlackHole: View {
    var pull: CGFloat
    @Environment(\.screenCorner) private var screenCorner

    private var window: UIWindow? { (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow }

    var body: some View {
        GeometryReader { geo in
            let full = geo.size
            let top = window?.safeAreaInsets.top ?? 59
            let p = min(max(pull, 0), 1)
            let island = PullPhysics.compact
            let exp = PullPhysics.expanded(full)
            let islandTop = max(top / 2 - island.height / 2 - 2, 11)
            // 0-0.3: compact island to expanded island; 0.3-1: expanded island to the whole screen.
            let a = min(p / 0.3, 1), b = max((p - 0.3) / 0.7, 0)
            let ea = 1 - pow(1 - a, 3), eb = b * b * (3 - 2 * b)
            let w = island.width + (exp.width - island.width) * ea + (full.width - exp.width) * eb
            let h = island.height + (exp.height - island.height) * ea + (full.height + 40 - exp.height) * eb
            let topY = islandTop * (1 - eb)
            let radius = (island.height / 2) + (44 - island.height / 2) * ea + (max(screenCorner, 44) - 44) * eb
            ZStack(alignment: .top) {
                // The white hole: light gathering on the bottom edge as the darkness comes down.
                Ellipse()
                    .fill(RadialGradient(colors: [.white, .white.opacity(0.55), .white.opacity(0)],
                                         center: .center, startRadius: 0, endRadius: full.width * 0.7))
                    .frame(width: full.width * 1.6, height: 260)
                    .position(x: full.width / 2, y: full.height + 40)
                    .opacity(Double(p) * (1 - Double(eb) * 0.9))
                    .blendMode(.plusLighter)
                // The black hole, with a soft lower edge so it eats into the screen.
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.black)
                    .frame(width: w, height: h)
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 70 * a * (1 - eb))
                            .offset(y: 70 * a * (1 - eb))
                    }
                    .offset(y: topY)
                    .frame(maxWidth: .infinity)
            }
            .frame(width: full.width, height: full.height, alignment: .top)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .opacity(pull > 0.001 ? 1 : 0)
    }
}

/// The film itself, opening from the centre once the screen is black.
struct SongFilm: View {
    var model: PlayerModel
    var url: URL
    var shown: Bool
    var close: () -> Void
    @State private var size: CGSize?

    var body: some View {
        GeometryReader { geo in
            let s = geo.size
            // The way it was shot: a landscape film turns to fill the screen sideways.
            let sideways = (size.map { $0.width > $0.height } ?? true) && s.height > s.width
            let w = sideways ? s.height : s.width, h = sideways ? s.width : s.height
            ZStack {
                Color.black
                FilmPlayer(url: url, model: model)
                    .frame(width: w, height: h)
                    .rotationEffect(.degrees(sideways ? 90 : 0))
                    .scaleEffect(shown ? 1 : 0.04)
                    .opacity(shown ? 1 : 0)
            }
            .frame(width: s.width, height: s.height)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { close() }
        .task(id: url) {
            let asset = AVURLAsset(url: url)
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let (n, t) = try? await track.load(.naturalSize, .preferredTransform) {
                let r = CGRect(origin: .zero, size: n).applying(t)
                size = CGSize(width: abs(r.width), height: abs(r.height))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("The song's film")
        .accessibilityHint("Tap to close")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { close() }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }
}

/// The silent film, kept on the song's time.
private struct FilmPlayer: UIViewRepresentable {
    var url: URL
    var model: PlayerModel
    func makeCoordinator() -> Sync { Sync(model: model) }
    func makeUIView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.backgroundColor = .black
        v.layer0.videoGravity = .resizeAspect
        context.coordinator.start(url: url, view: v)
        return v
    }
    func updateUIView(_ uiView: PlayerView, context: Context) {}
    static func dismantleUIView(_ uiView: PlayerView, coordinator: Sync) { coordinator.stop() }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var layer0: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    /// Ten times a second: play or pause with the song; film time = song time (jumping there
    /// when more than about three frames apart: after a loop, a skip or a seek). Past the film's
    /// end the screen stays black until the song starts again.
    @MainActor
    final class Sync {
        let model: PlayerModel
        var player: AVPlayer?
        var timer: Timer?
        var length: Double = .infinity
        /// A jump is on its way; no new one until it lands (a film read from iCloud jumps slowly).
        var seeking = false
        weak var view: PlayerView?
        /// A film in the Music Vault is read while the folder's access is open.
        var scoped: URL?
        init(model: PlayerModel) { self.model = model }

        func start(url: URL, view: PlayerView) {
            self.view = view
            if let folder = model.vaultFolder, url.path.hasPrefix(folder.path), folder.startAccessingSecurityScopedResource() {
                scoped = folder
            }
            Task.detached(priority: .userInitiated) {
                // An iCloud film may not be on the iPhone yet: a coordinated read brings it down.
                var err: NSError?
                NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { _ in }
                await MainActor.run { self.attach(url) }
            }
        }

        private func attach(_ url: URL) {
            let p = AVPlayer(url: url)
            p.isMuted = true
            p.actionAtItemEnd = .pause
            p.preventsDisplaySleepDuringVideoPlayback = true
            view?.layer0.player = p
            player = p
            Task {
                if let d = try? await p.currentItem?.asset.load(.duration), d.seconds.isFinite { length = d.seconds }
            }
            align(force: true)
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.align(force: false) }
            }
        }

        func stop() {
            timer?.invalidate()
            player?.pause()
            player = nil
            scoped?.stopAccessingSecurityScopedResource()
            scoped = nil
        }

        private func align(force: Bool) {
            guard let p = player else { return }
            let target = model.current
            // Shorter film: black until the song loops back.
            let past = target >= length - 0.05
            view?.layer0.isHidden = past
            if past { if p.rate != 0 { p.pause() }; return }
            guard p.currentItem?.status == .readyToPlay || force else { return }
            let now = p.currentTime().seconds
            if !seeking, force || !now.isFinite || abs(now - target) > 0.12 {
                seeking = true
                // Aim a little ahead while playing, so the film lands where the song will be.
                let ahead = model.isPlaying ? 0.08 : 0
                p.seek(to: CMTime(seconds: target + ahead, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                    Task { @MainActor in self?.seeking = false }
                }
            }
            if model.isPlaying && p.rate == 0 { p.play() }
            if !model.isPlaying && p.rate != 0 { p.pause() }
        }
    }
}
