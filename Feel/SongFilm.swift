import AVFoundation
import SwiftUI

/// A song's film: a bought song's own, or a video with the song's name in the Music Vault.
/// It has no sound and follows the song: film time = song time.
///
/// The motion follows Apple's fluid-interface rules (WWDC18 "Designing Fluid Interfaces",
/// WWDC23 "Animate with springs"):
/// - One value, `pull`, follows the thumb exactly while it moves (no animation in between).
/// - On release a spring takes over from the thumb's own speed, so nothing jumps.
/// - Every step can be turned round at any moment; nothing waits on a timer.
/// - The darkness is one shape whose outline is computed from `pull` (see `HoleGeometry`),
///   so SwiftUI draws every in-between frame itself.
/// - With Reduce Motion on, the shapes cross-fade instead of moving.
///
/// `pull` 0: closed. As it grows, the darkness comes out of the Dynamic Island and hangs down
/// like a drop towards the thumb, the cards lean back and sink towards a white light on the
/// bottom edge. At 1 the darkness has the whole screen; only then `iris` opens the film from
/// the centre. Closing runs the same two values back: iris shut, then the darkness up into
/// the island.
@MainActor
@Observable
final class FilmStage {
    var pull: CGFloat = 0
    var iris: CGFloat = 0
    /// The film's layer is on screen.
    var open = false
    /// How far the thumb travels (points) for the darkness to take the screen.
    static let travel: CGFloat = 300

    /// The thumb moved: the darkness is exactly there.
    func drag(_ translation: CGFloat) {
        let raw = max(translation, 0) / Self.travel
        // Past the line the screen is taken; a little give, like the end of a scroll view.
        let over = max(raw - 1, 0)
        let p = raw <= 1 ? raw : 1 + 0.12 * (1 - 1 / (over * 1.6 + 1))
        // A tap in the hand at the half-way line: let go from here and the film opens.
        if (pull < Self.commit) != (p < Self.commit) {
            UIImpactFeedbackGenerator(style: p >= Self.commit ? .medium : .light).impactOccurred()
        }
        pull = p
    }

    /// Past this, a thumb at rest opens the film; before it, the darkness goes back.
    static let commit: CGFloat = 0.5

    /// Where a movement at `velocity` (per second) would come to rest, from `value`: Apple's
    /// own projection for fluid gestures (WWDC18 "Designing Fluid Interfaces"), with the
    /// deceleration of a scroll view. The gesture is judged by where it is going, not by
    /// where the thumb happened to lift, so a short quick flick counts like a long slow pull.
    static func projected(_ value: CGFloat, velocity: CGFloat) -> CGFloat {
        let rate: CGFloat = 0.998
        return value + velocity / 1000 * rate / (1 - rate)
    }

    /// The thumb let go, moving at `velocity` points a second.
    func release(velocity: CGFloat) {
        let v = velocity / Self.travel
        let goal = Self.projected(pull, velocity: v)
        // (A flick counts once the pull has really begun: a brush of the screen opens nothing.)
        if pull >= 1 || (goal >= Self.commit && pull > 0.07) {
            // The darkness takes the rest of the screen at the thumb's own speed; only then
            // does the film open from the centre.
            let left = 1 - pull
            let v0 = left > 0.02 ? Double(max(v, 0) / left) : 0
            if left <= 0.02 {
                withAnimation(.spring(duration: 0.3, bounce: 0)) { pull = 1 }
                openFilm()
            } else {
                withAnimation(.interpolatingSpring(duration: 0.38, bounce: 0, initialVelocity: v0)) {
                    pull = 1
                } completion: {
                    // Turned round meanwhile (a new touch pulled it back): leave it.
                    if self.pull > 0.98 { self.openFilm() }
                }
            }
        } else {
            // Not going far enough: back up into the island at the thumb's own speed, with a
            // small overshoot, like something elastic let go.
            let v0 = pull > 0.02 ? Double(v / (0 - pull)) : 0
            withAnimation(.interpolatingSpring(duration: 0.6, bounce: 0.32, initialVelocity: v0)) { pull = 0 }
        }
    }

    private func openFilm() {
        open = true
        withAnimation(.spring(duration: 0.8, bounce: 0.1)) { iris = 1 }
    }

    /// A tap on the film, or a pull down on it: the opening, backwards.
    func close() {
        guard open else { return }
        withAnimation(.spring(duration: 0.42, bounce: 0)) {
            iris = 0
        } completion: {
            self.open = false
            withAnimation(.spring(duration: 0.75, bounce: 0.24)) { self.pull = 0 }
        }
    }

    /// A thumb moving down the open film closes the iris with it.
    func filmDrag(_ translation: CGFloat) {
        iris = max(0.04, 1 - max(translation, 0) / Self.filmTravel)
    }
    static let filmTravel: CGFloat = 380

    /// Let go on the film: it closes when the movement is heading for the half-way line (a
    /// short flick down is enough), and opens again otherwise.
    func filmRelease(velocity: CGFloat = 0) {
        let goal = Self.projected(iris, velocity: -velocity / Self.filmTravel)
        if goal < 0.5 { close() } else { withAnimation(.spring(duration: 0.4, bounce: 0.2)) { iris = 1 } }
    }
}

/// The outline of the darkness for a given `pull`, and its lower (leading) edge on its own.
struct HoleGeometry {
    var whole = Path()
    var edge = Path()

    init(pull: CGFloat, in rect: CGRect, islandTop: CGFloat, screenCorner: CGFloat) {
        let p = min(max(pull, 0), 1)
        let W = rect.width, H = rect.height, cx = rect.midX
        // The Dynamic Island at rest, as iOS draws it.
        let island = CGSize(width: 126, height: 37.33)
        let islandBottom = islandTop + island.height
        // Width, top and corners open up early (smoothstep over the first 38% of the pull), the
        // way the island itself expands; the lower edge keeps following the thumb to the end.
        let t = min(p / 0.38, 1), a = t * t * (3 - 2 * t)
        let w = island.width + (W - island.width) * a
        let top = islandTop * (1 - a)
        let rTop = min(island.height / 2 + (max(screenCorner, 20) - island.height / 2) * a, w / 2)
        let side = islandBottom + (H + 70 - islandBottom) * pow(p, 1.1)
        // The middle hangs lower than the sides, most in mid-pull: a drop of darkness, flat
        // again once it has the screen.
        let sag = 84 * sin(.pi * p) * (0.3 + 0.7 * a)
        let left = cx - w / 2, right = cx + w / 2, bottom = side + sag
        // Where the sides stop and the lower curve begins.
        let rb = min(max(side - top - rTop, 0), 44 + 36 * a)
        let start = CGPoint(x: right, y: side - rb), end = CGPoint(x: left, y: side - rb)

        var e = Path()
        e.move(to: start)
        // Leaves the side straight down, arrives level at the middle: no corner anywhere.
        e.addCurve(to: CGPoint(x: cx, y: bottom),
                   control1: CGPoint(x: right, y: side + sag * 0.5),
                   control2: CGPoint(x: cx + w * 0.3, y: bottom))
        e.addCurve(to: end,
                   control1: CGPoint(x: cx - w * 0.3, y: bottom),
                   control2: CGPoint(x: left, y: side + sag * 0.5))
        edge = e

        // One closed outline: down the right side, along the lower curve, up the left side.
        var closed = Path()
        closed.move(to: end)
        closed.addLine(to: CGPoint(x: left, y: top + rTop))
        closed.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: left + rTop, y: top), radius: rTop)
        closed.addLine(to: CGPoint(x: right - rTop, y: top))
        closed.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: right, y: top + rTop), radius: rTop)
        closed.addLine(to: start)
        closed.addCurve(to: CGPoint(x: cx, y: bottom),
                        control1: CGPoint(x: right, y: side + sag * 0.5),
                        control2: CGPoint(x: cx + w * 0.3, y: bottom))
        closed.addCurve(to: end,
                        control1: CGPoint(x: cx - w * 0.3, y: bottom),
                        control2: CGPoint(x: left, y: side + sag * 0.5))
        closed.closeSubpath()
        whole = closed
    }
}

/// The darkness (or only its lower edge), animatable by `pull`.
private struct HoleShape: Shape {
    var pull: CGFloat
    var islandTop: CGFloat
    var screenCorner: CGFloat
    var edgeOnly = false
    var animatableData: CGFloat {
        get { pull }
        set { pull = newValue }
    }
    func path(in rect: CGRect) -> Path {
        // At rest nothing is drawn (the real island is all there is).
        guard pull > 0.001 else { return Path() }
        let g = HoleGeometry(pull: pull, in: rect, islandTop: islandTop, screenCorner: screenCorner)
        return edgeOnly ? g.edge : g.whole
    }
}

/// The darkness coming down from the island, a rim of light on its leading edge, and the white
/// light gathering on the bottom edge of the screen.
struct BlackHole: View {
    var stage: FilmStage
    @Environment(\.screenCorner) private var screenCorner
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            // The island sits a fixed distance above the safe area's edge.
            HoleLayers(pull: stage.pull, islandTop: max(geo.safeAreaInsets.top - 47.67, 8),
                       screenCorner: screenCorner, width: geo.size.width, reduceMotion: reduceMotion)
                .ignoresSafeArea()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Everything here is a function of the one value, `pull`. The view is Animatable, so while a
/// spring runs SwiftUI hands it every in-between `pull` and each layer is drawn for exactly that
/// value (nothing fades or moves on a curve of its own).
private struct HoleLayers: View, Animatable {
    var pull: CGFloat
    var islandTop: CGFloat
    var screenCorner: CGFloat
    var width: CGFloat
    var reduceMotion: Bool
    var animatableData: CGFloat {
        get { pull }
        set { pull = newValue }
    }

    var body: some View {
        let p = min(max(pull, 0), 1)
        // The light is swallowed last: gone by the time the darkness has the screen.
        let fadeOut = 1 - min(max((p - 0.82) / 0.18, 0), 1)
        ZStack {
            if reduceMotion {
                Color.black.opacity(p)
            } else {
                // The white hole: light on the bottom edge. In an overlay, so its size never
                // changes the layout (the darkness stays centred on the island).
                Color.clear.overlay(alignment: .bottom) {
                    Ellipse()
                        .fill(RadialGradient(colors: [.white, .white.opacity(0.55), .white.opacity(0)],
                                             center: .center, startRadius: 0, endRadius: width * 0.8))
                        .frame(width: width * 1.7, height: 150 + 260 * p)
                        .offset(y: 75 + 130 * p)
                        .opacity(min(p * 1.8, 1) * fadeOut)
                }
                // Light bending round the darkness: a soft rim just outside its leading edge.
                HoleShape(pull: pull, islandTop: islandTop, screenCorner: screenCorner, edgeOnly: true)
                    .stroke(.white.opacity(0.75), lineWidth: 14)
                    .blur(radius: 14)
                    .opacity(min(p * 5, 1) * fadeOut)
                HoleShape(pull: pull, islandTop: islandTop, screenCorner: screenCorner)
                    .fill(.black)
            }
        }
    }
}

/// What the darkness does to the cards: they lean back and sink towards the light at the bottom,
/// and spring back past their place (a little) when let go.
struct PulledIn: ViewModifier {
    var stage: FilmStage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        let p = reduceMotion ? 0 : min(max(stage.pull, -0.3), 1)
        content
            .scaleEffect(x: 1 - 0.08 * p, y: 1 - 0.16 * p, anchor: .bottom)
            .rotation3DEffect(.degrees(Double(9 * p)), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.5)
            .offset(y: 26 * p)
            .brightness(-0.3 * Double(max(p, 0)))
    }
}

/// The film itself, opening like an iris from the centre once the screen is dark.
struct SongFilm: View {
    var model: PlayerModel
    var url: URL
    var stage: FilmStage
    @State private var size: CGSize?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let s = geo.size
            // The way it was shot: a landscape film turns to fill the screen sideways.
            let sideways = (size.map { $0.width > $0.height } ?? true) && s.height > s.width
            let w = sideways ? s.height : s.width, h = sideways ? s.width : s.height
            let iris = min(max(stage.iris, 0), 1)
            let reach = hypot(s.width, s.height) * 1.2
            ZStack {
                Color.black
                FilmPlayer(url: url, model: model)
                    .frame(width: w, height: h)
                    .rotationEffect(.degrees(sideways ? 90 : 0))
                    .frame(width: s.width, height: s.height)
                    .scaleEffect(reduceMotion ? 1 : 0.9 + 0.1 * iris)
                    .opacity(reduceMotion ? iris : 1)
                    .mask {
                        if reduceMotion {
                            Rectangle()
                        } else {
                            // A soft-edged circle growing from the centre; the edge sharpens as it opens.
                            Circle()
                                .frame(width: reach * iris, height: reach * iris)
                                .blur(radius: 30 * (1 - iris))
                        }
                    }
            }
            .frame(width: s.width, height: s.height)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { stage.close() }
        .gesture(DragGesture(minimumDistance: 8)
            .onChanged { g in stage.filmDrag(g.translation.height) }
            .onEnded { g in stage.filmRelease(velocity: g.velocity.height) })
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
        .accessibilityAction { stage.close() }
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
            // The film stays on this screen: left to itself, a video takes over an AirPlay
            // device (an Apple TV, a Mac) and the song playing there stops. Feel TV shows the
            // film from its own copy instead (see FeelTVLink.sendFilm).
            p.allowsExternalPlayback = false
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
