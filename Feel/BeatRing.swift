import SwiftUI

/// feelmusic.app's beat border, in the app: a short bright line runs around the edge of a button
/// or text while it is touched, one lap per `PlayerModel.ringLap` (the song's beat, always under
/// about a second), a little wider on every beat. Letting go lets the lap finish.
struct BeatRingLine: View {
    /// When the line started (its lap counts from here); nil: it runs on the clock (always on).
    var start: Date?
    var lap: TimeInterval
    var color: Color
    var radius: CGFloat?
    /// A soft comet instead of a sharp dash: a bright head with a tail that fades behind it.
    var comet = false
    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSince(start ?? Date(timeIntervalSinceReferenceDate: 0))
            // The comet takes its place from the song (see PlayerModel.cometPhase); a touched
            // button's line runs on its own lap.
            let f = comet ? PlayerModel.shared.cometPhase : (t / max(lap, 0.1)).truncatingRemainder(dividingBy: 1)
            let wide = PlayerModel.shared.lit[0] == 6 && PlayerModel.shared.isPlaying
            let shape = radius.map { AnyShape(RoundedRectangle(cornerRadius: $0, style: .continuous)) } ?? AnyShape(Capsule())
            ZStack {
                if comet {
                    // The tail: short pieces behind the head, each a little fainter and thinner.
                    // Flat-ended pieces that overlap, so the tail reads as one fading stroke.
                    let n = 28, tail = 0.34
                    ForEach(0..<n, id: \.self) { k in
                        let a = f - tail + tail * Double(k) / Double(n)
                        let w = pow(Double(k + 1) / Double(n), 1.8)
                        piece(shape, from: a, to: a + tail / Double(n) * 1.5)
                            .stroke(color.opacity(0.85 * w), style: StrokeStyle(lineWidth: 0.8 + 1.8 * w, lineCap: .butt))
                    }
                    // The head, softly glowing.
                    piece(shape, from: f - 0.012, to: f + 0.004)
                        .stroke(color, style: StrokeStyle(lineWidth: wide ? 4 : 3, lineCap: .round))
                        .blur(radius: 2.5)
                } else {
                    let style = StrokeStyle(lineWidth: wide ? 3 : 2, lineCap: .round)
                    piece(shape, from: f, to: f + 0.18).stroke(color, style: style)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The part of the edge from `a` to `b` (fractions of the way round, wrapping past 1).
    private func piece(_ shape: AnyShape, from a: Double, to b: Double) -> some Shape {
        Wrapped(shape: shape, a: a, b: b)
    }
}

/// A stretch of a shape's outline that may cross its starting point.
private struct Wrapped: Shape {
    var shape: AnyShape
    var a: Double
    var b: Double
    func path(in rect: CGRect) -> Path {
        var lo = a.truncatingRemainder(dividingBy: 1); if lo < 0 { lo += 1 }
        let hi = lo + (b - a)
        let full = shape.path(in: rect)
        if hi <= 1 { return full.trimmedPath(from: lo, to: hi) }
        var p = full.trimmedPath(from: lo, to: 1)
        p.addPath(full.trimmedPath(from: 0, to: hi - 1))
        return p
    }
}

/// Every button in Feel's cards: the beat border while pressed, as on the website.
struct BeatButtonStyle: ButtonStyle {
    var color: Color = .white
    func makeBody(configuration: Configuration) -> some View {
        BeatPress(pressed: configuration.isPressed, color: color) {
            configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
        }
    }
}

/// Runs laps while `pressed`, and finishes the lap it is in once let go.
struct BeatPress<Content: View>: View {
    var pressed: Bool
    var color: Color
    var pad: CGFloat = 3
    @ViewBuilder var content: Content
    @State private var start: Date?
    @State private var lap: TimeInterval = 0.5
    @State private var run = 0
    var body: some View {
        content
            .overlay {
                if let start {
                    BeatRingLine(start: start, lap: lap, color: color, radius: nil).padding(-pad)
                }
            }
            .onChange(of: pressed) { if pressed { begin() } else { finish() } }
    }
    private func begin() {
        run += 1
        if start == nil {
            lap = PlayerModel.shared.ringLap
            start = Date()
        }
    }
    private func finish() {
        guard let s = start else { return }
        let done = Date().timeIntervalSince(s)
        let end = (done / lap).rounded(.up) * lap
        let id = run
        Task {
            try? await Task.sleep(for: .seconds(max(end - done, 0)))
            if run == id { start = nil }
        }
    }
}

extension View {
    /// A text inside a card: a tap runs one lap of the beat border around it.
    func beatTap(color: Color = .white, pad: CGFloat = 4) -> some View { modifier(BeatTap(color: color, pad: pad)) }
}

private struct BeatTap: ViewModifier {
    var color: Color
    var pad: CGFloat
    @State private var pressed = false
    func body(content: Content) -> some View {
        BeatPress(pressed: pressed, color: color, pad: pad) { content }
            .simultaneousGesture(TapGesture().onEnded {
                pressed = true
                Task { try? await Task.sleep(for: .milliseconds(30)); pressed = false }
            })
    }
}
