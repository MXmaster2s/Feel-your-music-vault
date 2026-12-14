import AppIntents
import SwiftUI
import WidgetKit

// The views of Feel's Live Activity (Dynamic Island, Lock Screen) and Home Screen widgets.
// Shared with the app so their layout can be checked on the simulator.

typealias FeelState = FeelActivityAttributes.ContentState

let pillOff = Color(white: 0.18)
let ink = Color(white: 0.95)

/// Feel's mark: a white play triangle on a black rounded square, like the app icon.
struct Mark: View {
    var size: CGFloat
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: size * 0.45, weight: .bold))
            .foregroundStyle(.white)
            .offset(x: size * 0.04)
            .frame(width: size, height: size)
            .background(Color(white: 0.04), in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous).stroke(Color(white: 0.25), lineWidth: 0.5))
    }
}

/// "Remember to Feel", with Feel in italics.
var remember: Text { Text("Remember to ") + Text("Feel").italic() }

/// The app's Play/Pause: black triangle on a white circle, with the white ring that fills while
/// a press is still reaching the speaker.
struct PlayButton: View {
    var state: FeelState
    var size: CGFloat = 40
    var body: some View {
        Button(intent: TogglePlayIntent()) {
            ZStack {
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: size * 0.39, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: size, height: size)
                    .background(ink, in: Circle())
                if let start = state.pressStart, let end = state.pressEnd, end > start {
                    ProgressView(timerInterval: start...end, countsDown: false, label: { EmptyView() },
                                 currentValueLabel: { EmptyView() })
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .frame(width: size + 9, height: size + 9)
                }
            }
            .frame(width: size + 10, height: size + 10)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state.isPlaying ? "Pause" : "Play")
    }
}

/// Mark, "Remember to Feel" with the song, and Play/Pause.
struct TopRow: View {
    var state: FeelState
    var body: some View {
        HStack(spacing: 12) {
            Mark(size: 40)
            Titles(state: state)
            Spacer(minLength: 0)
            PlayButton(state: state)
        }
    }
}

struct Titles: View {
    var state: FeelState
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            remember
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
            Text(state.track)
                .font(.system(size: 12))
                .foregroundStyle(Color(white: 0.6))
                .lineLimit(1)
        }
    }
}

/// The Volume card's line, with buttons a step down and up.
struct VolumeRow: View {
    var state: FeelState
    var body: some View {
        HStack(spacing: 10) {
            Button(intent: VolumeIntent(up: false)) {
                Image(systemName: "speaker.fill").frame(width: 44, height: 26).contentShape(Rectangle())
            }
            .accessibilityLabel("Volume down")
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(pillOff)
                    Capsule().fill(ink).frame(width: max(6, geo.size.width * min(max(state.volume, 0), 1)))
                }
            }
            .frame(height: 6)
            .accessibilityElement()
            .accessibilityLabel("Volume")
            .accessibilityValue("\(Int(state.volume * 100)) percent")
            Button(intent: VolumeIntent(up: true)) {
                Image(systemName: "speaker.wave.3.fill").frame(width: 44, height: 26).contentShape(Rectangle())
            }
            .accessibilityLabel("Volume up")
        }
        .font(.system(size: 13))
        .foregroundStyle(ink)
        .buttonStyle(.plain)
    }
}

/// The app's last card: the folder button, Pick an MP3 file and Bluetooth, as icons only, plus the button
/// that takes Feel out of the Dynamic Island.
struct ButtonRow: View {
    var state: FeelState
    var showClose = true
    var body: some View {
        HStack(spacing: 10) {
            Link(destination: FeelLink.folder) { pill(Image(systemName: state.hasFolder ? "folder.badge.plus" : "folder.fill")) }
                .accessibilityLabel(state.hasFolder ? "Pick another folder" : "Open folder")
            Link(destination: FeelLink.mp3) { pill(Image(systemName: "music.note")) }
                .accessibilityLabel("Pick an MP3 file")
            Link(destination: FeelLink.bluetooth) {
                pill(BluetoothGlyph()
                    .stroke(ink, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .frame(width: 9, height: 16))
            }
            .accessibilityLabel("Choose Bluetooth device")
            Spacer(minLength: 0)
            if showClose {
            Button(intent: HideIslandIntent()) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(ink)
                    .frame(width: 28, height: 28)
                    .background(pillOff, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hide from the Dynamic Island")
            }
        }
    }

    private func pill(_ icon: some View) -> some View {
        icon
            .font(.system(size: 15))
            .foregroundStyle(ink)
            .frame(width: 58, height: 30)
            .background(pillOff, in: Capsule())
    }
}

/// The Bluetooth rune, drawn as a stroke (same as in the app).
struct BluetoothGlyph: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        path.move(to: p(0, 0.28))
        path.addLine(to: p(1, 0.72))
        path.addLine(to: p(0.5, 1))
        path.addLine(to: p(0.5, 0))
        path.addLine(to: p(1, 0.28))
        path.addLine(to: p(0, 0.72))
        return path
    }
}


// MARK: Large widget: the app's front, card for card

/// The app's page colour: white, or dark grey in Dark Mode.
let widgetPage = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.11, alpha: 1) : .white })
let widgetCard = Color(white: 0.04)

struct FeelLarge: View {
    var state: FeelState
    var body: some View {
        VStack(spacing: 7) {
            Text("Feel")
                .font(.system(size: 17, weight: .bold))
                .italic()
                .foregroundStyle(Color.primary)
            WidgetRecord(track: state.track)
                .frame(width: 118, height: 118)
            PlayCard(state: state)
            VolumeRow(state: state)
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
                .background(widgetCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            ButtonRow(state: state, showClose: false)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(widgetCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

/// The record with the song's name on its label, as in the app (still: widgets do not turn).
struct WidgetRecord: View {
    var track: String
    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().fill(Color(white: 0.06))
                ForEach(0..<14, id: \.self) { i in
                    Circle()
                        .stroke(Color(white: 0.2), lineWidth: 0.6)
                        .frame(width: d * (0.42 + Double(i) * 0.04), height: d * (0.42 + Double(i) * 0.04))
                }
                Circle().fill(Color(white: 0.95)).frame(width: d * 0.38, height: d * 0.38)
                Text(track)
                    .font(.system(size: d * 0.07, weight: .bold))
                    .foregroundStyle(.black)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .frame(width: d * 0.32)
            }
            .frame(width: d, height: d)
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
        }
    }
}

/// The app's second card: Play/Pause, the time, loop, and the line through the song.
struct PlayCard: View {
    var state: FeelState
    private var duration: Double { max(state.duration ?? 0, 0) }
    /// Seconds into the song now (counted on from the last update while playing).
    private var start: Date? {
        guard state.isPlaying, duration > 0, let asOf = state.asOf else { return nil }
        return asOf.addingTimeInterval(-(state.elapsed ?? 0))
    }
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                PlayButton(state: state, size: 34)
                Group {
                    if let start {
                        Text(timerInterval: start...start.addingTimeInterval(duration), countsDown: false)
                    } else {
                        Text(clock(state.elapsed ?? 0))
                    }
                }
                .font(.system(size: 22, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(ink)
                Spacer(minLength: 0)
                Button(intent: LoopIntent()) {
                    HStack(spacing: 4) {
                        Text("loop")
                        Image(systemName: "repeat")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(state.loop == true ? ink : Color(white: 0.5))
                    .frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(state.loop == true ? "Loop on" : "Loop off")
            }
            Group {
                if let start {
                    ProgressView(timerInterval: start...start.addingTimeInterval(duration), countsDown: false,
                                 label: { EmptyView() }, currentValueLabel: { EmptyView() })
                    .progressViewStyle(.linear)
                    .tint(ink)
                } else {
                    // Paused: the line drawn like the Volume line, filled to where the song is.
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(pillOff)
                            Capsule().fill(ink)
                                .frame(width: max(4, geo.size.width * min((state.elapsed ?? 0) / max(duration, 0.01), 1)))
                        }
                    }
                    .frame(height: 4)
                }
            }
            HStack {
                Text("0:00")
                Spacer()
                Text(clock(duration))
            }
            .font(.system(size: 10))
            .foregroundStyle(Color(white: 0.5))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(widgetCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func clock(_ t: Double) -> String {
        let s = Int(max(t, 0).rounded(.down))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}


// MARK: Goals widget: the two goals, Play/Pause and the volume

/// The goals set on the back of the card, each in its own dark card as in the app, with
/// Play/Pause beside them and the volume below. The small size keeps the volume as two
/// buttons; the medium size has the Volume card's line.
struct GoalsWidgetBody: View {
    var goals: [String]
    var state: FeelState
    var small = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    if goals.isEmpty {
                        empty
                    } else {
                        ForEach(Array(goals.prefix(2).enumerated()), id: \.offset) { _, g in goalCard(g) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if !small { PlayButton(state: state, size: 40) }
            }
            if small {
                HStack(spacing: 4) {
                    PlayButton(state: state, size: 32)
                    Spacer(minLength: 0)
                    volumeButton(up: false)
                    volumeButton(up: true)
                }
            } else {
                VolumeRow(state: state)
            }
        }
    }

    private func goalCard(_ text: String) -> some View {
        Text(text)
            .font(.system(size: small ? 12 : 13, weight: .semibold))
            .foregroundStyle(ink)
            .lineLimit(small ? (goals.count > 1 ? 2 : 4) : (goals.count > 1 ? 2 : 3))
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, small ? 8 : 10)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .accessibilityLabel("Goal: \(text)")
    }

    /// No goal yet: the page's own title, and where to write one.
    private var empty: some View {
        VStack(alignment: .leading, spacing: 3) {
            (Text("set your ") + Text("goal").italic())
                .font(.system(size: small ? 16 : 18, weight: .bold))
                .foregroundStyle(.white)
            Text("Tap to write it in Feel. The song loops until it's done.")
                .font(.system(size: 12))
                .foregroundStyle(Color(white: 0.6))
                .lineLimit(3)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func volumeButton(up: Bool) -> some View {
        Button(intent: VolumeIntent(up: up)) {
            Image(systemName: up ? "speaker.wave.3.fill" : "speaker.fill")
                .font(.system(size: 12))
                .foregroundStyle(ink)
                .frame(width: 32, height: 32)
                .background(pillOff, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(up ? "Volume up" : "Volume down")
    }
}

/// The goals on the Lock Screen: one per line, with the goal mark.
struct GoalsLockBody: View {
    var goals: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if goals.isEmpty {
                Label { Text("set your ") + Text("goal").italic() } icon: { Image(systemName: "target") }
                    .font(.system(size: 14, weight: .semibold))
                Text("Open Feel to write it.")
                    .font(.system(size: 12))
                    .opacity(0.7)
            } else {
                ForEach(Array(goals.prefix(2).enumerated()), id: \.offset) { _, g in
                    Label { Text(g) } icon: { Image(systemName: "target") }
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(goals.count > 1 ? 1 : 3)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
