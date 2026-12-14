import AVFoundation
import SwiftUI

/// A bought song's film. Pulling the screen down draws darkness out of the Dynamic Island: a
/// black island that grows with the pull, then fills the screen, pitch dark, and the film starts.
/// The film has no sound; it follows the song playing underneath, second for second, so its
/// visual beat lands on the music's. A tap or a pull up sends it back into the island.
struct SongFilm: View {
    var model: PlayerModel
    /// How far the screen is pulled down (0-1), while pulling.
    var pull: CGFloat
    /// Fully open.
    var open: Bool
    var close: () -> Void
    @Environment(\.screenCorner) private var screen

    private var window: UIWindow? { (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow }

    var body: some View {
        GeometryReader { geo in
            let full = geo.size
            let top = window?.safeAreaInsets.top ?? 59
            // The island: about 126 x 37 points, centred in the status bar.
            let island = CGSize(width: 126, height: 37)
            let islandY = max(top / 2 - 4, 11) + island.height / 2
            let p = open ? 1 : min(max(pull, 0), 1)
            // First half of the pull: the island grows (still an island); then it becomes the screen.
            let grow = min(p / 0.6, 1)
            let w = open ? full.width : island.width + (full.width * 0.7 - island.width) * grow
            let h = open ? full.height : island.height + (full.height * 0.28 - island.height) * grow
            let y = open ? full.height / 2 : islandY + (h - island.height) / 2
            ZStack {
                RoundedRectangle(cornerRadius: open ? max(screen, 0) : min(h / 2, 44), style: .continuous)
                    .fill(.black)
                    .frame(width: w, height: h)
                    .position(x: full.width / 2, y: y)
                if open, let url = Store.originalsInApp.first(where: { $0.url?.lastPathComponent == model.currentTrack?.lastPathComponent })?.video {
                    FilmPlayer(url: url, model: model)
                        .transition(.opacity.animation(.easeIn(duration: 0.6).delay(0.25)))
                }
            }
            .frame(width: full.width, height: full.height)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .allowsHitTesting(open)
        .onTapGesture { close() }
        .gesture(DragGesture(minimumDistance: 20).onEnded { g in if g.translation.height < -40 { close() } })
        .accessibilityElement()
        .accessibilityLabel("The song's film")
        .accessibilityHint("Tap to close")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { close() }
        .statusBarHidden(open)
        .persistentSystemOverlays(open ? .hidden : .automatic)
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
        let p = AVPlayer(url: url)
        p.isMuted = true
        p.actionAtItemEnd = .pause
        p.preventsDisplaySleepDuringVideoPlayback = true
        v.layer0.player = p
        v.layer0.videoGravity = .resizeAspect
        context.coordinator.start(p)
        return v
    }
    func updateUIView(_ uiView: PlayerView, context: Context) {}
    static func dismantleUIView(_ uiView: PlayerView, coordinator: Sync) { coordinator.stop() }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var layer0: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    /// Every tenth of a second: play or pause with the song, and jump to the song's time if the
    /// film is more than about two frames away (after a loop, a skip, or a seek).
    @MainActor
    final class Sync {
        let model: PlayerModel
        var player: AVPlayer?
        var timer: Timer?
        init(model: PlayerModel) { self.model = model }
        func start(_ p: AVPlayer) {
            player = p
            align(force: true)
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.align(force: false) }
            }
        }
        func stop() {
            timer?.invalidate()
            player?.pause()
            player = nil
        }
        private func align(force: Bool) {
            guard let p = player else { return }
            let target = model.current
            let now = p.currentTime().seconds
            if force || !now.isFinite || abs(now - target) > 0.12 {
                p.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            if model.isPlaying && p.rate == 0 { p.play() }
            if !model.isPlaying && p.rate != 0 { p.pause() }
        }
    }
}
