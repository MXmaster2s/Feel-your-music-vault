import AVFoundation
import SwiftUI

@main
struct FeelTVApp: App {
    @State private var model = TVModel()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            TVView(model: model)
        }
        .onChange(of: scenePhase) { if scenePhase == .active { model.becameActive() } }
    }
}

/// Feel on the TV: black, the turning record with the song's name, the three rows of lights.
/// It opens with the same 2-second intro as the iPhone app, then the light plays once.
struct TVView: View {
    var model: TVModel
    @State private var glowStage = 0
    @State private var showIntro = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 44) {
                Text("Feel")
                    .font(.system(size: 64, weight: .bold))
                    .italic()
                    .foregroundStyle(.white)
                TVRecord(track: model.track.isEmpty ? "Feel" : model.track, angle: model.current * 200)
                    .frame(width: 420, height: 420)
                // No song from the iPhone yet: what to do, where the lights would be.
                TVInstructions(connected: model.phoneConnected)
            }
            .padding(60)
            .opacity(model.mirror == nil ? 1 : 0)
            if model.mirror != nil {
                TVMirror(model: model)
                    .transition(.opacity)
            }
            // The song's film, while it is open on the iPhone: the whole screen, no sound of
            // its own, on the song's time. The song keeps playing where it plays.
            if model.showFilm {
                TVFilm(model: model)
                    .transition(.opacity)
                    .zIndex(0.5)
            }
            glowLayer
            if showIntro {
                TVIntro().transition(.opacity).zIndex(1)
            }
        }
        .onChange(of: model.glow) { arrive() }
        .animation(.easeInOut(duration: 0.6), value: model.showFilm)
        .task {
            // The intro for 2 seconds (as on the iPhone), then the light, once per fresh start.
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeOut(duration: 0.35)) { showIntro = false }
            try? await Task.sleep(for: .milliseconds(350))
            model.glow += 1
        }
        // The Apple TV remote: Play/Pause or a click plays and pauses, left and right move 10
        // seconds, up and down turn the card over (on the note side they scroll it; up at the top
        // turns it back), a long click turns loop on or off.
        .focusable()
        .focusEffectDisabled()
        .onPlayPauseCommand { model.remote("toggle") }
        .onTapGesture { model.remote("toggle") }
        .onLongPressGesture(minimumDuration: 0.6) { model.remote("loop") }
        .onMoveCommand { direction in
            switch direction {
            case .left: model.remote("back")
            case .right: model.remote("forward")
            case .down: model.move(down: true)
            default: model.move(down: false)
            }
        }
    }

    /// The light: it rises from the bottom edge to the centre of the screen, flares softly there
    /// and fades away. It plays on a fresh start and before the music starts on this TV.
    private var glowLayer: some View {
        GeometryReader { geo in
            let centre = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                Circle()
                    .fill(.white)
                    .frame(width: 56, height: 56)
                    .shadow(color: .white, radius: 36)
                    .shadow(color: .white.opacity(0.8), radius: 80)
                    .scaleEffect(glowStage == 2 ? 2.2 : 1)
                    .position(glowStage >= 1 ? centre : CGPoint(x: centre.x, y: geo.size.height + 90))
                    .opacity(glowStage == 1 ? 1 : (glowStage == 2 ? 0.0 : 0))
                // A soft halo where the light arrives, gone with it.
                RadialGradient(colors: [.white.opacity(0.45), .clear], center: .center,
                               startRadius: 0, endRadius: glowStage == 2 ? 520 : 60)
                    .frame(width: 1200, height: 1200)
                    .position(centre)
                    .opacity(glowStage == 2 ? 0 : (glowStage == 1 ? 0.6 : 0))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func arrive() {
        Task {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { glowStage = 0 }
            try? await Task.sleep(for: .milliseconds(30))
            // Up from the bottom edge to the centre.
            withAnimation(.easeOut(duration: 0.7)) { glowStage = 1 }
            try? await Task.sleep(for: .milliseconds(700))
            // A soft flare, and it is gone.
            withAnimation(.easeOut(duration: 0.6)) { glowStage = 2 }
        }
    }
}

/// The record, as in the iPhone app: black with grooves and a white label with the song's name.
struct TVRecord: View {
    var track: String
    var angle: Double
    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().fill(Color(white: 0.06))
                ForEach(0..<22, id: \.self) { i in
                    Circle()
                        .stroke(Color(white: 0.18), lineWidth: 1)
                        .frame(width: d * (0.42 + Double(i) * 0.026), height: d * (0.42 + Double(i) * 0.026))
                }
                Circle().fill(Color(white: 0.95)).frame(width: d * 0.38, height: d * 0.38)
                Text(track)
                    .font(.system(size: d * 0.055, weight: .bold))
                    .foregroundStyle(.black)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.5)
                    .frame(width: d * 0.3)
            }
            .frame(width: d, height: d)
            .rotationEffect(.degrees(angle))
            .shadow(color: .white.opacity(0.08), radius: 30)
        }
    }
}

/// The three rows of six lights from the iPhone's Volume card.
struct TVLights: View {
    var lit: [Int]
    var masks: [Int]? = nil
    var body: some View {
        VStack(spacing: 14) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 14) {
                    ForEach(0..<6, id: \.self) { i in
                        let on = masks.map { row < $0.count && $0[row] >> i & 1 == 1 } ?? (i < (row < lit.count ? lit[row] : 0))
                        Circle()
                            .fill(on ? Color.white : Color(white: 0.16))
                            .frame(width: 30, height: 30)
                            .shadow(color: on ? .white.opacity(0.8) : .clear, radius: 10)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .overlay(Capsule().stroke(Color(white: 0.25)))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Copy of the iPhone's screen

/// Everything the iPhone app shows, on the TV: the player side or the note side of the card
/// (turning over like on the iPhone), the record, time, loop, lights, volume and the grid.
struct TVMirror: View {
    var model: TVModel
    var body: some View {
        let m = model.mirror
        let flipped = m?.flipped ?? false
        ZStack {
            TVPlayerSide(model: model)
                .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
                .opacity(flipped ? 0 : 1)
            TVNoteSide(model: model)
                .rotation3DEffect(.degrees(flipped ? 0 : -180), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
                .opacity(flipped ? 1 : 0)
        }
        .animation(.spring(duration: 0.6), value: flipped)
        .padding(.horizontal, 90)
        .padding(.vertical, 60)
        .overlay(alignment: .bottom) {
            // Updates stopped (the iPhone locked, left the Wi-Fi, or Feel closed): say so, rather
            // than show a screen that looks frozen.
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                if ctx.date.timeIntervalSince(model.lastHeard) <= 4, !model.isPlaying, let m = model.mirror {
                    if !m.isPlaying {
                        TVHint(text: "Press Play/Pause on this remote, or play a song in Feel on your iPhone.")
                            .padding(.bottom, 30)
                    } else if m.onAirPlay == false {
                        TVHint(text: "Playing on your iPhone. To hear it here, tap the device button in Feel and choose this Apple TV.")
                            .padding(.bottom, 30)
                    }
                } else if ctx.date.timeIntervalSince(model.lastHeard) > 4 && !model.isPlaying {
                    Text("Reconnecting to Feel on your iPhone…")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(Color(white: 0.85))
                        .padding(.horizontal, 28)
                        .padding(.vertical, 14)
                        .background(Color(white: 0.12), in: Capsule())
                        .padding(.bottom, 30)
                }
            }
        }
    }
}

private func clock(_ t: Double) -> String {
    let s = Int(max(t, 0).rounded(.down))
    return "\(s / 60):" + String(format: "%02d", s % 60)
}

struct TVPlayerSide: View {
    var model: TVModel
    var body: some View {
        TimelineView(.animation(paused: !(model.isPlaying || (model.mirror?.isPlaying ?? false)))) { ctx in
            let m = model.mirror
            let pos = model.mirrorPosition(at: ctx.date)
            let dur = max(m?.duration ?? 0, 0.01)
            HStack(spacing: 90) {
                TVRecord(track: (m?.track).map { $0.isEmpty ? "Feel" : $0 } ?? "Feel", angle: pos * 200)
                    .frame(width: 600, height: 600)
                VStack(alignment: .leading, spacing: 30) {
                    Text("Feel").font(.system(size: 56, weight: .bold)).italic().foregroundStyle(.white)
                    Text(m?.track ?? "")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(Color(white: 0.6))
                        .lineLimit(1)
                    HStack(spacing: 26) {
                        Image(systemName: m?.isPlaying == true ? "pause.fill" : "play.fill")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 84, height: 84)
                            .background(Color(white: 0.95), in: Circle())
                        Text(clock(pos))
                            .font(.system(size: 64, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                        Spacer()
                        HStack(spacing: 10) {
                            Text("loop")
                            Image(systemName: "repeat")
                        }
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(m?.loop == true ? Color.white : Color(white: 0.45))
                    }
                    VStack(spacing: 10) {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color(white: 0.2))
                                Capsule().fill(.white).frame(width: max(10, g.size.width * min(pos / dur, 1)))
                            }
                        }
                        .frame(height: 10)
                        HStack {
                            Text("0:00")
                            Spacer()
                            Text(clock(m?.duration ?? 0))
                        }
                        .font(.system(size: 22))
                        .foregroundStyle(Color(white: 0.5))
                    }
                    if m?.showFreq == true, !model.grid.isEmpty {
                        TVGrid(grid: model.grid, progress: pos / dur, lit: model.lit,
                               playing: model.isPlaying || model.mirror?.isPlaying == true)
                            .frame(height: 120)
                    }
                    HStack(alignment: .center, spacing: 40) {
                        TVLights(lit: model.lit, masks: model.masks)
                            .scaleEffect(0.8, anchor: .leading)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 18) {
                        Image(systemName: "speaker.fill")
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color(white: 0.2))
                                Capsule().fill(.white).frame(width: max(8, g.size.width * CGFloat(min(max(m?.volume ?? 0, 0), 1))))
                            }
                        }
                        .frame(height: 8)
                        Image(systemName: "speaker.wave.3.fill")
                    }
                    .font(.system(size: 24))
                    .foregroundStyle(Color(white: 0.8))
                }
                .frame(maxWidth: 820)
            }
        }
    }
}

/// The song's frequency grid (as in the iPhone's display card), with the line where the song is.
struct TVGrid: View {
    var grid: [[Int]]
    var progress: Double
    /// The Volume card's lights, row by row (how many are on): the played part breathes with them.
    var lit: [Int] = [0, 0, 0]
    var playing = false
    var body: some View {
        // As on the iPhone: ahead of the red line the song is asleep (a faint shape of what is
        // to come); behind it, it is awake at the loudness it had there, breathing with the
        // sound (bottom rows with the bass, middle rows with the middle, top rows with the
        // highs), and the columns the line has just passed are still bright from waking.
        Canvas { ctx, size in
            let cols = grid.count, rows = grid.first?.count ?? 7
            guard cols > 0 else { return }
            let w = size.width / CGFloat(cols), h = size.height / CGFloat(rows)
            let head = min(max(progress, 0), 1) * Double(cols)
            for c in 0..<cols {
                for r in 0..<rows {
                    let band = rows - 1 - r
                    let v = grid[c][band]
                    let shade = 0.12 + Double(v) * 0.2
                    var b: Double
                    if Double(c) > head {
                        b = 0.09 + (shade - 0.12) * 0.22
                    } else {
                        let part = band < 2 ? 0 : (band < 5 ? 1 : 2)
                        let g = playing ? Double(part < lit.count ? lit[part] : 0) / 6 : 0.6
                        b = v == 0 ? shade : shade * (0.72 + 0.28 * g)
                        let d = head - Double(c)
                        if playing, d < 8 {
                            let k = 1 - d / 8
                            b += k * k * (v == 0 ? 0.2 : 0.5)
                        }
                    }
                    let rect = CGRect(x: CGFloat(c) * w + 1, y: CGFloat(r) * h + 1, width: w - 2, height: h - 2)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(Color(white: min(b, 1))))
                }
            }
            let x = size.width * min(max(progress, 0), 1)
            ctx.fill(Path(CGRect(x: x - 1.5, y: 0, width: 3, height: size.height)), with: .color(.red))
        }
    }
}

/// The note side: "hear the lyrics" and the note, its words lighting up as on the iPhone.
struct TVNoteSide: View {
    var model: TVModel
    @State private var position = ScrollPosition(edge: .top)

    private struct Line: Identifiable {
        let id: Int
        let words: [String]
        let before: Int
        let heading: Bool
    }

    private var lines: [Line] {
        var out: [Line] = []
        var count = 0
        for (i, raw) in model.note.components(separatedBy: "\n").enumerated() {
            var text = raw.trimmingCharacters(in: .whitespaces)
            let heading = text.hasPrefix("#")
            while text.hasPrefix("#") { text.removeFirst() }
            if text.hasPrefix("- ") || text.hasPrefix("• ") { text.removeFirst(2) }
            let words = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            out.append(Line(id: i, words: words, before: count, heading: heading))
            count += words.count
        }
        return out
    }

    var body: some View {
        let lit = model.mirror?.litWords
        let all = lines
        VStack(alignment: .leading, spacing: 30) {
            (Text("set your ") + Text("goal").italic())
                .font(.system(size: 52, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
            // Scrolled from the iPhone (it follows the iPhone's place) and by the remote.
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(all) { line in
                        line.words.enumerated().reduce(Text("")) { acc, item in
                            let on = lit.map { line.before + item.offset < $0 } ?? true
                            return acc + Text(item.offset == 0 ? item.element : " " + item.element)
                                .foregroundColor(on ? .white : Color(white: 0.32))
                        }
                        .font(.system(size: line.heading ? 44 : 36, weight: line.heading ? .bold : .regular))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Room under the last line, so the hint at the bottom never covers it.
            .contentMargins(.bottom, 90, for: .scrollContent)
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { max(0, $0.contentSize.height - $0.containerSize.height) } action: { _, h in
                model.noteMax = h
                position.scrollTo(y: model.noteScroll * h)
            }
            .onChange(of: model.noteScroll) {
                withAnimation(.easeInOut(duration: 0.35)) { position.scrollTo(y: model.noteScroll * model.noteMax) }
            }
        }
    }
}

/// The same intro as the iPhone app: black, the Feel icon, and "Feel" below it.
struct TVIntro: View {
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 36) {
                Image("Logo")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 240, height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 54, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 54, style: .continuous).stroke(Color(white: 0.2), lineWidth: 2))
                Text("Feel")
                    .font(.system(size: 68, weight: .bold))
                    .italic()
                    .foregroundStyle(.white)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Feel")
    }
}

/// What to do, when Feel TV is not showing a song from the iPhone.
struct TVInstructions: View {
    var connected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(connected ? "Connected to Feel on your iPhone" : "To play Feel on this TV")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(.white)
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                Text("\(i + 1).  \(step)")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Color(white: 0.7))
            }
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 28)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
    private var steps: [String] {
        connected
            ? ["In Feel on your iPhone, tap the device button in the last card and choose this Apple TV.",
               "Play a song in Feel, or press Play/Pause on this remote."]
            : ["Open Feel on your iPhone, on the same Wi-Fi as this Apple TV.",
               "Tap the device button in Feel's last card and choose this Apple TV.",
               "Play a song."]
    }
}

/// A one-line hint at the bottom of the screen.
struct TVHint: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.system(size: 26, weight: .semibold))
            .foregroundStyle(Color(white: 0.85))
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .background(Color(white: 0.12), in: Capsule())
    }
}

/// The song's film on the TV: black until all of it has arrived from the iPhone, then the film.
struct TVFilm: View {
    var model: TVModel
    var body: some View {
        ZStack {
            Color.black
            if let url = model.filmURL {
                TVFilmPlayer(url: url, model: model)
                    .id(url)
                    .transition(.opacity)
            } else {
                VStack(spacing: 22) {
                    ProgressView(value: model.filmProgress)
                        .tint(.white)
                        .frame(width: 420)
                    Text("The film is on its way from your iPhone")
                        .font(.system(size: 28, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.5), value: model.filmURL)
    }
}

/// The silent film, kept on the song's time (as on the iPhone): ten times a second it plays or
/// pauses with the song and jumps when more than about three frames apart. Past a shorter
/// film's end the screen stays black until the song comes round.
struct TVFilmPlayer: UIViewRepresentable {
    var url: URL
    var model: TVModel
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

    @MainActor
    final class Sync {
        let model: TVModel
        var player: AVPlayer?
        var timer: Timer?
        var length: Double = .infinity
        var seeking = false
        weak var view: PlayerView?
        init(model: TVModel) { self.model = model }

        func start(url: URL, view: PlayerView) {
            self.view = view
            let p = AVPlayer(url: url)
            p.isMuted = true
            p.actionAtItemEnd = .pause
            view.layer0.player = p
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
        }

        private func align(force: Bool) {
            guard let p = player else { return }
            let playing = model.isPlaying || model.mirror?.isPlaying == true
            let target = model.mirrorPosition(at: Date())
            let past = target >= length - 0.05
            view?.layer0.isHidden = past
            if past { if p.rate != 0 { p.pause() }; return }
            guard p.currentItem?.status == .readyToPlay || force else { return }
            let now = p.currentTime().seconds
            if !seeking, force || !now.isFinite || abs(now - target) > 0.12 {
                seeking = true
                let ahead = playing ? 0.08 : 0
                p.seek(to: CMTime(seconds: target + ahead, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                    Task { @MainActor in self?.seeking = false }
                }
            }
            if playing && p.rate == 0 { p.play() }
            if !playing && p.rate != 0 { p.pause() }
        }
    }
}
