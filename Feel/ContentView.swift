import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: Colours (black, white and greys only)

fileprivate func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    func c(_ v: UInt32) -> UIColor {
        UIColor(red: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
    return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? c(dark) : c(light) })
}

enum Palette {
    static let bg = dyn(0xf2f2f2, 0x0d0d0d)
    static let card = dyn(0xffffff, 0x181818)
    static let line = dyn(0xd4d4d4, 0x333333)
    static let ink = dyn(0x111111, 0xf2f2f2)
    static let soft = dyn(0x555555, 0xa6a6a6)
    static let onInk = dyn(0xffffff, 0x111111)
    static let pan = Color(white: 0.043)
    static let panInk = Color(white: 0.95)
    static let panDim = Color(white: 0.55)
    static let panLine = Color(white: 0.23)
    static let ledOff = Color(white: 0.16)
    /// Fill and border of the bottom card's buttons that are not the last one tapped.
    static let btnOff = Color(white: 0.18)
}

extension EnvironmentValues {
    /// The corner radius of this iPhone's screen, read at launch. Cards and buttons are drawn
    /// concentric with it: each shape's radius is the screen's minus its distance from the edge.
    @Entry var screenCorner: CGFloat = 47
    /// False for an instant each time Feel comes on screen; the parts then fly into place.
    @Entry var feelArrived: Bool = true
}

/// Each part comes in the way Home Screen icons do when Notification Center is closed: from
/// larger, pushed out from the screen's centre, blurred and transparent, settling into place.
private struct Arrive: ViewModifier {
    @Environment(\.feelArrived) private var arrived
    func body(content: Content) -> some View {
        let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.bounds
            ?? CGRect(x: 0, y: 0, width: 400, height: 900)
        let arrived = arrived
        // A visual effect reads the part's place without writing state, so the movement can
        // never feed back into the measurement. (Keeping the place in @State did: on the
        // iPhone 16 it looped forever on the first frame, a black screen, then iOS killed Feel.)
        content
            .visualEffect { c, proxy in
                let f = proxy.frame(in: .global)
                let out = CGSize(width: (f.midX - screen.midX) * 0.3, height: (f.midY - screen.midY) * 0.3)
                return c.scaleEffect(arrived ? 1 : 1.22).offset(arrived ? .zero : out)
            }
            .opacity(arrived ? 1 : 0)
            .blur(radius: arrived ? 0 : 10)
    }
}

extension View {
    fileprivate func arrive() -> some View { modifier(Arrive()) }
}

/// A rounded rectangle concentric with the screen's corners, `inset` points in from its edge.
/// Shorter shapes clamp to a capsule.
func screenRounded(_ screen: CGFloat, inset: CGFloat) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: max(screen - inset, 6), style: .continuous)
}

/// How far the cards (10 pt from the screen's sides) and their panels (24 pt further in) sit
/// from the screen's edge (owner's spacing, 14 Dec 2026). Corners follow the screen's corner
/// minus that distance. Buttons keep their rounded-pill shape (radius from 31 pt).
enum Inset {
    static let card: CGFloat = 10
    static let panel: CGFloat = 34
    static let button: CGFloat = 31
}

/// The owner's spacing inside the cards: card edge to panels, between panels, and panel edge
/// to its content.
enum Space {
    static let insideCard: CGFloat = 24
    static let betweenPanels: CGFloat = 18
    static let panelSides: CGFloat = 15
    static let panelTopBottom: CGFloat = 12
}

/// A sideways swipe: mostly horizontal and long enough to mean it.
private func isSwipe(_ t: CGSize) -> Bool { abs(t.width) > 60 && abs(t.width) > abs(t.height) * 1.5 }

private func fmt(_ t: TimeInterval) -> String {
    guard t.isFinite, t >= 0 else { return "0:00" }
    return "\(Int(t) / 60):" + String(format: "%02d", Int(t) % 60)
}

// MARK: Screen

struct ContentView: View {
    @State private var model = PlayerModel.shared
    @State private var flipped = false
    /// Which light row opened the full-screen holes (nil = closed).
    @State private var lightsRow: Int?
    /// Where the Volume card's three light rows sit on screen; the hole grid is laid out from it.
    @State private var lightsFrame: CGRect = .zero
    /// How far the hole screen is zoomed out (1 = holes at their real size).
    @State private var holeZoom: CGFloat = 1
    /// The searchable list of the open folder's songs ("Pick an MP3 file").
    @State private var searchingSongs = false
    @State private var browseAfterSearch = false
    /// Goes up when the Live Activity's Bluetooth button opens the app: shows the device list.
    @State private var routeRequest = 0
    /// Where the "Playing on" button is; the AirPlay light starts there.
    @State private var routeFrame: CGRect = .zero
    @Environment(\.scenePhase) private var scenePhase
    /// The parts fly in once per launch, after the intro.
    @State private var arrived = false
    @State private var launched = false
    /// The song's film: how far the screen is pulled down (1: the black hole has the whole
    /// screen), whether it is open, and whether the film itself is showing.
    @State private var film = FilmStage()
    /// A pull for the film has begun: it follows the thumb until it lifts.
    @State private var pulling = false
    @State private var screenHeight: CGFloat = 800
    /// The hole screen's light: each tap away from the lights makes it brighter, up to full.
    @State private var holeBright = 0
    static let holeBrightSteps = 4
    /// The song playing has a film (a bought song's own, or a same-name video in the Music Vault).
    private var hasFilm: Bool { model.currentFilm != nil }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ZStack {
                FrontFace(model: model, flip: { flipped.toggle() }, pick: { folder in
                    if !folder && (!model.folderTracks.isEmpty || !Store.originalsInApp.isEmpty) {
                        model.refreshVault()
                        FilePicker.whenFree { searchingSongs = true }
                        return
                    }
                    openPicker(folder)
                }, openLights: { row in withAnimation(.easeInOut(duration: 0.35)) { lightsRow = row } },
                   onLightsFrame: { lightsFrame = $0 },
                   routeRequest: routeRequest, onRouteFrame: { routeFrame = $0 })
                .modifier(FlipFace(angle: flipped ? 180 : 0))
                .allowsHitTesting(!flipped)

                BackFace(model: model, text: model.backText, lit: model.litWords, flip: { flipped.toggle() })
                    .modifier(FlipFace(angle: flipped ? 0 : -180))
                    .allowsHitTesting(flipped)
            }
            .animation(.spring(duration: 0.6), value: flipped)
            .padding(.horizontal, Inset.card)
            .padding(.vertical, 8)
            // Pulled towards the white hole at the bottom while the black hole comes down.
            .modifier(PulledIn(stage: film))

            if let row = lightsRow {
                ZStack {
                    ZStack {
                        // What shows through the holes is heavily blurred: only the blinking reads.
                        Rectangle().fill(.thinMaterial).environment(\.colorScheme, .dark)
                        // The light behind the holes: brighter with each tap, up to full white
                        // (half of that in the calm mode).
                        Color.white.opacity(Double(holeBright) / Double(Self.holeBrightSteps) * (model.calm ? 0.5 : 1))
                        LightsScreen(model: model, row: row, anchor: lightsFrame, zoom: holeZoom)
                    }
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    // Pinch in to zoom out (more, smaller holes, endlessly); pinch out to zoom back in.
                    .gesture(Pinch { s in holeZoom = min(max(holeZoom / s, 1 / LightsScreen.R), 1e6) })
                    // A tap where the Volume card's lights are closes it; a tap anywhere else
                    // makes the light behind the holes brighter, step by step up to full.
                    .onTapGesture(coordinateSpace: .global) { location in
                        if lightsFrame.insetBy(dx: -6, dy: -6).contains(location) {
                            withAnimation(.easeInOut(duration: 0.35)) { lightsRow = nil }
                        } else if holeBright < Self.holeBrightSteps {
                            withAnimation(.easeOut(duration: 0.25)) { holeBright += 1 }
                            UIImpactFeedbackGenerator(style: holeBright == Self.holeBrightSteps ? .medium : .light).impactOccurred()
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Lights screen")
                    .accessibilityValue("Brightness \(holeBright) of \(Self.holeBrightSteps)")
                    .accessibilityHint("Tap the lights to close. Tap elsewhere for brighter lights")
                    .accessibilityAction(named: "Brighter") { holeBright = min(holeBright + 1, Self.holeBrightSteps) }
                    .accessibilityAction { withAnimation(.easeInOut(duration: 0.35)) { lightsRow = nil } }
                    .accessibilityAddTraits(.isButton)
                }
                .onAppear { holeZoom = 1; holeBright = 0 }
                .transition(.opacity)
                .zIndex(2)
            }

            // Sound moved to an AirPlay device: a light flies from "Playing on" to the island,
            // flashes there and settles into the island.
            AirPlayLight(model: model, from: routeFrame)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .zIndex(3)

            BlackHole(stage: film)
                .zIndex(4)
            if film.open, let url = model.currentFilm {
                SongFilm(model: model, url: url, stage: film)
                    .zIndex(5)
            }
        }
        // A song with a film: pull the screen down (from its top half) to open it.
        .simultaneousGesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { g in
                guard hasFilm, !flipped, lightsRow == nil, !film.open else { return }
                // The pull begins as a mostly downward movement from the upper part of the
                // screen; once begun it follows the thumb wherever it goes (a thumb never
                // moves in a perfectly straight line).
                if !pulling {
                    guard g.startLocation.y < max(screenHeight * 0.6, 420), g.translation.height > 0,
                          abs(g.translation.height) > abs(g.translation.width) * 0.7 else { return }
                    pulling = true
                }
                film.drag(g.translation.height)
            }
            .onEnded { g in
                pulling = false
                guard film.pull > 0, !film.open else { return }
                film.release(velocity: g.velocity.height)
            })
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { screenHeight = $0 }
        .onChange(of: film.open) { MirrorUI.shared.filmOpen = film.open }
        // Feel's Live Activity: started while the app is open, so going to the Home Screen
        // closes the app into the Dynamic Island (and puts it on the Lock Screen and in
        // Notification Center), with Play/Pause there.
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active {
                LiveFeel.appOpened()
                model.updateLive()
                // Only the first time after Feel was quit (a fresh launch); coming back from the
                // Home Screen shows Feel as it was left.
                if !launched { arrive(after: 2.05) }
                launched = true
            }
        }
        .environment(\.feelArrived, arrived)
        .buttonStyle(BeatButtonStyle())
        // Feel TV copies the screen while both apps are open.
        .modifier(MirrorSender(model: model))
        .onChange(of: flipped) {
            MirrorUI.shared.flipped = flipped
            // The back of the card always opens on "set your goal"; the lyrics are one tap away.
            if flipped { MirrorUI.shared.backPage = .goal }
        }
        .onChange(of: MirrorUI.shared.flipRequests) { flipped.toggle() }
        // The Live Activity's icon buttons (the app's last card).
        .onOpenURL { url in
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                switch url.host {
                case "folder":
                    openPicker(true)
                case "mp3":
                    if model.folderTracks.isEmpty && Store.originalsInApp.isEmpty {
                        openPicker(false)
                    } else {
                        model.refreshVault()
                        FilePicker.whenFree { searchingSongs = true }
                    }
                case "bluetooth":
                    flipped = false
                    routeRequest += 1
                case "goals":
                    // The goals widget: the card turns to "set your goal".
                    MirrorUI.shared.backPage = .goal
                    flipped = true
                case "goal":
                    // feel://goal (the "Pomodoro for any goal" product page): the song plays on
                    // loop and the card turns to "set your goal", ready to type.
                    model.loop = true
                    if model.duration > 0 && !model.isPlaying { model.togglePlay() }
                    MirrorUI.shared.backPage = .goal
                    flipped = true
                    MirrorUI.shared.goalFocusRequests += 1
                default: break
                }
            }
        }
        .sheet(isPresented: $searchingSongs, onDismiss: {
            if browseAfterSearch {
                browseAfterSearch = false
                openPicker(false)
            }
        }) {
            SongSearch(tracks: model.folderTracks, current: model.currentTrack,
                       choose: { model.openTrack($0, play: true) },
                       playOriginal: { song in
                           if let url = song.url { model.playOriginal(url, note: song.note) }
                       },
                       bought: { song in
                           // Just bought: it plays, and the card turns to "set your goal", ready to type.
                           if let url = song.url { model.playOriginal(url, note: song.note) }
                           MirrorUI.shared.backPage = .goal
                           flipped = true
                           MirrorUI.shared.goalFocusRequests += 1
                       },
                       pauseMain: { if model.isPlaying { model.togglePlay() } },
                       browse: { browseAfterSearch = true })
        }
        // The hidden system volume control the Volume line moves (see SystemVolume).
        .background(VolumeHost().frame(width: 1, height: 1))
    }
}

extension ContentView {
    /// Hides the parts at once, then springs them into place.
    /// Files, opening in the music folder: a folder becomes the music folder; an MP3 starts playing.
    private func openPicker(_ folder: Bool) {
        FilePicker.present(folder: folder, start: model.folderURL) { url in
            if folder {
                model.openFolder(url)
            } else {
                model.openAudio(url)
                if !model.isPlaying { model.togglePlay() }
            }
        }
    }

    fileprivate func arrive(after delay: Double) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { arrived = false }
        Task {
            try? await Task.sleep(for: .seconds(max(delay, 0.03)))
            withAnimation(.spring(duration: 0.65, bounce: 0.14)) { arrived = true }
        }
    }
}

/// Turns a face on the Y axis and hides it once it faces away.
private struct FlipFace: ViewModifier, Animatable {
    var angle: Double
    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }
    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            .opacity(abs(angle) < 90 ? 1 : 0)
    }
}

private struct Card<Content: View>: View {
    @Environment(\.screenCorner) private var screen
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.card, in: screenRounded(screen, inset: Inset.card))
            .overlay(screenRounded(screen, inset: Inset.card).stroke(Palette.line))
    }
}

/// A black, rounded panel. Taps on it never flip the card.
private struct Panel<Content: View>: View {
    @Environment(\.screenCorner) private var screen
    var padding: CGFloat = Space.panelSides
    var onTap: () -> Void = {}
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(.horizontal, padding)
            .padding(.vertical, Space.panelTopBottom)
            .frame(maxWidth: .infinity)
            .background(Palette.pan, in: screenRounded(screen, inset: Inset.panel))
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
    }
}

// MARK: Front: see the music

private struct FrontFace: View {
    @Bindable var model: PlayerModel
    var flip: () -> Void
    var pick: (Bool) -> Void
    var openLights: (Int) -> Void
    var onLightsFrame: (CGRect) -> Void
    var routeRequest = 0
    var onRouteFrame: (CGRect) -> Void = { _ in }
    @State private var autoOpenRoutes = false
    /// The small "Open the Feel TV app" card is up (the last card stays open under it).
    @State private var tvReminder = false
    @State private var showSecs = false
    @State private var folderExpanded = false
    /// Taps inside the last card; each one restarts its 5-second close.
    @State private var cardTouches = 0
    /// The card was opened with the gear: the gear stays as a small back button in its corner.
    @State private var openedByGear = false
    @Environment(\.screenCorner) private var screen
    /// The bottom card's buttons are all dark except the one tapped last, which is white.
    /// Every launch starts on the folder button.
    private enum BottomButton { case folder, mp3 }
    @State private var lastTapped: BottomButton = .folder
    /// The play card is 33% taller with the frequency grid in it. That is how Feel opens, every
    /// time: a touch on the card closes the grid, and the next launch shows it again.
    @State private var gridWanted = true
    /// The grid gives its room to the last card while that one is open.
    private var showFreq: Bool { gridWanted && !folderExpanded }
    @State private var displayBase: CGFloat = 0
    /// When a slider was last touched: a tap that lands on a slider must not also count as a
    /// tap on its card (which would open the frequency grid or reset the layout).
    @State private var sliderTouchedAt = Date.distantPast
    /// The delay dial is being turned (or is still gliding): a sideways thumb there turns the
    /// dial, never the card.
    @State private var dialTurning = false
    private var sliderJustTouched: Bool { dialTurning || Date().timeIntervalSince(sliderTouchedAt) < 0.6 }

    var body: some View {
        Card {
            VStack(spacing: Space.betweenPanels) {
                Text("Feel")
                    .font(.system(size: 24, weight: .bold))
                    .italic()
                    .foregroundStyle(Palette.ink)
                    .beatTap(color: Palette.ink, pad: 6)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) {
                        HStack(spacing: 0) {
                            FlipButton(toGoal: true, action: flip)
                            AppSettingsButton()
                        }
                        .offset(x: 8)
                    }
                    .arrive()
                Disk(name: model.trackName, angle: model.current / 3.5 * 360)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .arrive()
                display.arrive()
                lightsAndVolume.arrive()
                folder.arrive()
            }
            .padding(Space.insideCard)
        }
        .contentShape(Rectangle())
        .onTapGesture { flip() }
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            if isSwipe(v.translation) && !sliderJustTouched { flip() }
        })
        .accessibilityAction(named: "Set your goal", flip)
    }

    /// A touch on the play card: the grid closes (and the card with it), or comes back. While
    /// the last card is open the grid is away anyway, so the touch closes that card first.
    private func toggleGrid() {
        withAnimation(.spring(duration: 0.45)) {
            if folderExpanded { folderExpanded = false } else { gridWanted.toggle() }
        }
    }

    private var display: some View {
        Panel {
            VStack(spacing: 2) {
                VStack(spacing: 2) {
                HStack(spacing: 10) {
                    Button(action: model.togglePlay) {
                        Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 36, height: 36)
                            .background(Palette.panInk, in: Circle())
                            .overlay { PressRing(press: model.press) }
                            .animation(.easeOut(duration: 0.25), value: model.press)
                    }
                    .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
                    .accessibilityValue(model.press == nil ? "" : "Waiting for the speaker")
                    Text(fmt(model.current))
                        .font(.system(size: 24, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.panInk)
                        .beatTap()
                    Spacer()
                    Button { model.loop.toggle() } label: {
                        // The loop symbol keeps turning until looping is on.
                        HStack(spacing: 5) {
                            Text("loop")
                                .font(.system(size: 15, weight: .semibold))
                            Image(systemName: "repeat")
                                .font(.system(size: 13, weight: .bold))
                                .symbolEffect(.rotate.clockwise, options: .repeat(.continuous), isActive: !model.loop)
                        }
                        .foregroundStyle(model.loop ? Palette.panInk : Palette.panDim)
                        .shadow(color: model.loop ? .white.opacity(0.5) : .clear, radius: 5)
                        .frame(minWidth: 44, minHeight: 36)
                    }
                    .accessibilityAddTraits(model.loop ? .isSelected : [])
                }
                FeelSlider(value: Binding(get: { model.current }, set: { model.seek(to: $0) }),
                           range: 0...max(model.duration, 0.1), label: "Seek", step: 5,
                           valueText: fmt(model.current), onTouch: { sliderTouchedAt = Date() }, holdToMove: 0.8)
                HStack {
                    Text("0:00")
                    Spacer()
                    Text(fmt(model.duration))
                }
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(Palette.panDim)
                }
                // The card's own height without the grid: the grid adds a third to it.
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { displayBase = $0 }
                if showFreq {
                    FrequencyGrid(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.top, 6)
                        // Clear of the card's rounded bottom corners.
                        .padding(.horizontal, 8)
                        .padding(.bottom, 12)
                        .transition(.opacity)
                }
            }
            // Opening and closing the grid only reacts to the card's empty space: the seek line
            // and buttons sit on top of this and take their own taps.
            .background {
                Color.clear
                    .contentShape(Rectangle())
                    .padding(-12)
                    .onTapGesture {
                        guard !sliderJustTouched else { return }
                        toggleGrid()
                    }
            }
            // The whole card (content + 16 pt padding) becomes 33% taller, plus the space kept
            // under the grid so it clears the card's rounded bottom corners.
            .frame(height: showFreq ? (max(displayBase, 88) + 16) * 1.33 - 16 + 12 : nil, alignment: .top)
        }
        .onChange(of: showFreq, initial: true) { MirrorUI.shared.showFreq = showFreq }
        .accessibilityAction(named: showFreq ? "Hide frequency map" : "Show frequency map") { toggleGrid() }
    }

    private var lightsAndVolume: some View {
        Panel {
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    VStack(spacing: 4) {
                    // "Skip" is centred above its three buttons: back, how many seconds, ahead.
                    Text("Skip")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.panDim)
                        .beatTap()
                        .accessibilityHidden(true)
                    HStack(alignment: .center, spacing: 6) {
                        Button { model.skip(forward: false) } label: {
                            Image(systemName: "backward.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Palette.panInk)
                                .frame(width: 32, height: 32)
                                .overlay(Circle().stroke(Color(white: 0.29)))
                        }
                        .accessibilityLabel("Back \(model.skipSeconds) seconds")
                        Button { showSecs = true } label: {
                            Text("\(model.skipSeconds)")
                                .font(.system(size: 14, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Palette.panInk)
                                .frame(minWidth: 40, minHeight: 32)
                                .overlay(screenRounded(screen, inset: Inset.button).stroke(Color(white: 0.29)))
                        }
                        .accessibilityLabel("Skip by \(model.skipSeconds) seconds. Choose 1 to 10")
                        .popover(isPresented: $showSecs, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                            SecondsPicker(selected: $model.skipSeconds) { showSecs = false }
                                .presentationCompactAdaptation(.popover)
                        }
                        Button { model.skip(forward: true) } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Palette.panInk)
                                .frame(width: 32, height: 32)
                                .overlay(Circle().stroke(Color(white: 0.29)))
                        }
                        .accessibilityLabel("Ahead \(model.skipSeconds) seconds")
                    }
                    }
                    Lights(masks: model.masks, calm: model.calm, onTapRow: openLights, onFrame: onLightsFrame)
                }
                Rectangle().fill(Palette.panLine).frame(height: 1)
                HStack(spacing: 10) {
                    Text("Volume")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.panDim)
                        .beatTap()
                    FeelSlider(value: Binding(get: { Double(model.volume) }, set: { model.volume = Float($0) }),
                               range: 0...1, label: "Volume", step: 0.1,
                               valueText: "\(Int(model.volume * 100)) percent", onTouch: { sliderTouchedAt = Date() })
                }
            }
        }
    }

    /// Opens at 3x (46 → 138 pt) with labels; shrinks once a folder or file is chosen.
    /// Tapping the card's empty space grows or shrinks it. The "Playing on" button opens the
    /// system list of AirPlay and Bluetooth devices; a Feel TV button appears under it while
    /// Feel TV is open.
    private var folder: some View {
        VStack(spacing: 8) {
        HStack(alignment: .top, spacing: folderExpanded ? 6 : 10) {
            HStack(alignment: .top, spacing: folderExpanded ? 6 : 12) {
                // "Pick another folder" waits in the open card; the closed card shows the folder
                // button only until a folder is open.
                if folderExpanded || model.folderTracks.isEmpty {
                    folderItem.transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
                pickItem(icon: "music.note", filled: lastTapped == .mp3, label: "Pick an MP3 file") {
                    lastTapped = .mp3
                    pick(false)
                }
                RoutePanel(name: model.outputName, icon: model.outputIcon, expanded: folderExpanded,
                           autoOpen: $autoOpenRoutes, tvReminder: $tvReminder)
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { onRouteFrame($0) }
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
            if !folderExpanded || openedByGear {
                // The gear opens the card and turns into a small back button in the column's
                // top-right corner; that button always closes the card again. A card opened any
                // other way (at launch, or by tapping it) shows neither.
                Button {
                    withAnimation(.spring(duration: 0.45)) {
                        if folderExpanded {
                            folderExpanded = false
                        } else {
                            folderExpanded = true
                            openedByGear = true
                        }
                    }
                } label: {
                    Image(systemName: folderExpanded ? "chevron.backward" : "gearshape.fill")
                        .font(.system(size: folderExpanded ? 11 : 16, weight: folderExpanded ? .bold : .regular))
                        .foregroundStyle(Palette.panInk)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: folderExpanded ? 24 : 36, height: folderExpanded ? 24 : 32)
                        .background(folderExpanded ? Palette.btnOff : .clear, in: Circle())
                        .frame(width: 36, height: folderExpanded ? 24 : 32, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(folderExpanded ? "Close" : "Settings")
                .transition(.opacity.combined(with: .scale(scale: 0.6)))
            }
        }
        .frame(maxHeight: .infinity)
        // Feel TV and a Bluetooth device play together: Feel TV's delay, across the card, for
        // as long as they do (the tick closes the card; the controls are here again whenever
        // the card is opened).
        if folderExpanded && model.delayOnCard {
            DelayRow(model: model, onTouch: { sliderTouchedAt = Date(); cardTouches += 1 },
                     turning: { dialTurning = $0; sliderTouchedAt = Date() }, done: {
                withAnimation(.spring(duration: 0.45)) {
                    model.showTVDelay = false
                    folderExpanded = false
                }
            })
            .frame(height: DelayRow.height)
            .padding(.top, 10)
            .overlay(alignment: .top) { Rectangle().fill(Palette.panLine).frame(height: 1) }
            .padding(.bottom, 12)
            .transition(.opacity)
        }
        }
        .padding(.horizontal, Space.panelSides)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(height: folderExpanded ? 138 + 2 * Space.panelTopBottom - 16 + (model.delayOnCard ? DelayRow.height + 22 : 0) : 32 + 2 * Space.panelTopBottom)
        .clipped()
        .background(Palette.pan, in: screenRounded(screen, inset: Inset.panel))
        .contentShape(Rectangle())
        .onChange(of: folderExpanded) { if !folderExpanded { openedByGear = false } }
        .onChange(of: routeRequest) {
            withAnimation(.spring(duration: 0.45)) { folderExpanded = true }
            autoOpenRoutes = true
        }
        .onTapGesture { withAnimation(.spring(duration: 0.45)) { folderExpanded.toggle() } }
        // Opened and then left alone for 5 seconds, the card closes back to its default state.
        // Any tap inside it starts the 5 seconds again; nothing closes while a list or picker is
        // up, or while Feel TV's delay is on the card (setting it by ear takes listening: the
        // tick or the arrow closes it).
        .simultaneousGesture(TapGesture().onEnded { cardTouches += 1 })
        .task(id: "\(folderExpanded)-\(cardTouches)") {
            guard folderExpanded else { return }
            repeat {
                try? await Task.sleep(for: .seconds(5))
                if Task.isCancelled { return }
            } while model.routePickerOpen || FilePicker.somethingOnScreen || model.delayOnCard
                || DelayListener.shared.step != .idle || tvReminder
            withAnimation(.spring(duration: 0.45)) { folderExpanded = false }
        }
        // Feel TV and Bluetooth started together: the card opens on the delay and stays open
        // until the tick sets it.
        .onChange(of: model.showTVDelay) {
            if model.showTVDelay { withAnimation(.spring(duration: 0.45)) { folderExpanded = true } }
        }
        .onChange(of: model.loadCount) {
            withAnimation(.spring(duration: 0.45)) { folderExpanded = false }
        }
    }

    private let itemWidth: CGFloat = 58

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(Palette.panDim)
            // Never wider than its column (two lines at most), so opening or closing a panel
            // can never make the row wider than the screen and shift the whole app sideways.
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            // Narrow, so the device column on the right has room for its names.
            .frame(width: itemWidth + 8)
            .fixedSize(horizontal: false, vertical: true)
            .transition(.opacity)
            .accessibilityHidden(true)
    }

    private func pickItem(icon: String, filled: Bool, label: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Button(action: action) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                    .foregroundStyle(filled ? Color.black : Palette.panInk)
                    .frame(width: itemWidth, height: 32)
                    .background(filled ? Palette.panInk : Palette.btnOff, in: screenRounded(screen, inset: Inset.button))
                    .overlay(screenRounded(screen, inset: Inset.button).stroke(filled ? Palette.panInk : Palette.btnOff))
            }
            .accessibilityLabel(label)
            if folderExpanded { caption(label) }
        }
    }

    /// Picks the music folder: "Open folder" until one is open, then "Pick another folder".
    /// The folder's songs are listed by "Pick an MP3 file" beside it, so this button never
    /// lists them.
    private var folderItem: some View {
        let open = !model.folderTracks.isEmpty
        let label = open ? "Pick another folder" : "Open folder"
        return VStack(spacing: 8) {
            Button { lastTapped = .folder; pick(true) } label: {
                Image(systemName: open ? "folder.badge.plus" : "folder.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(lastTapped == .folder ? Color.black : Palette.panInk)
                    .frame(width: itemWidth, height: 32)
                    .background(lastTapped == .folder ? Palette.panInk : Palette.btnOff, in: screenRounded(screen, inset: Inset.button))
                    .overlay(screenRounded(screen, inset: Inset.button).stroke(lastTapped == .folder ? Palette.panInk : Palette.btnOff))
            }
            .accessibilityLabel(label)
            if folderExpanded { caption(label) }
        }
    }
}

/// The last column: where the song plays, and Feel TV.
///
/// "Playing on" names the device playing now (on AirPlay: the device's own symbol and the word
/// AirPlay). Tapping it opens the system list of Bluetooth and AirPlay devices, which is the
/// only way iOS lets an app change the output.
///
/// "Feel TV" is there whenever an Apple TV is on the Wi-Fi. If Feel TV is not open on it, a tap
/// shows a small card: open Feel TV there (or download it). While Feel TV is open, the two
/// buttons change places, so Feel TV is the one in the closed card: a tap sends the song to it
/// (on Bluetooth, Feel TV plays along; otherwise the device list opens to choose the Apple TV).
private struct RoutePanel: View {
    var name: String
    var icon: String
    var expanded: Bool
    /// Opens the system device list by itself once (from the Live Activity's Bluetooth button).
    @Binding var autoOpen: Bool
    @State private var trigger = RouteTrigger()
    /// The small card: open Feel TV on the Apple TV first.
    @Binding var tvReminder: Bool
    @Environment(\.screenCorner) private var screen
    /// Feel TV is open on an Apple TV right now.
    private var tvOpen: Bool { !FeelTVLink.shared.tvs.isEmpty || FeelTVLink.shared.connected != nil }
    /// An Apple TV is on this Wi-Fi, with or without Feel TV.
    private var tvNear: Bool { tvOpen || AirPlayDirectory.shared.appleTVNearby }

    var body: some View {
        VStack(spacing: 8) {
            if tvOpen {
                feelTV(first: true)
                if expanded {
                    playingOn(first: false)
                    caption
                }
            } else {
                playingOn(first: true)
                if expanded {
                    caption
                    if tvNear { feelTV(first: false).transition(.opacity) }
                }
            }
        }
        .background(RoutePicker(trigger: trigger).frame(width: 1, height: 1).opacity(0.02))
        .animation(.spring(duration: 0.4), value: tvOpen)
        // Feel TV was opened on the Apple TV: the reminder has done its work.
        .onChange(of: tvOpen) { if tvOpen { tvReminder = false } }
        .task(id: autoOpen) {
            guard autoOpen else { return }
            try? await Task.sleep(for: .milliseconds(600))
            trigger.show()
            autoOpen = false
        }
    }

    /// Same size, weight, colour and line as the captions beside it.
    private var caption: some View {
        Text("Playing on")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.panDim)
            .beatTap()
            .accessibilityHidden(true)
    }

    /// The first button is white and as tall as the others in the closed card; the second is
    /// dark, below it in the open card.
    private func look<V: View>(first: Bool, @ViewBuilder _ label: () -> V) -> some View {
        label()
            .foregroundStyle(first ? Color.black : Palette.panInk)
            .padding(.horizontal, expanded ? 8 : 12)
            .padding(.vertical, first && expanded ? 7 : 0)
            .frame(minHeight: first ? 32 : 30)
            .frame(maxWidth: .infinity)
            .background(first ? Palette.panInk : Palette.btnOff, in: screenRounded(screen, inset: Inset.button))
    }

    private func playingOn(first: Bool) -> some View {
        Button { trigger.show() } label: {
            look(first: first) {
                // In the open card the caption says what it is, so the arrows give their room
                // to the device's name (it was cut to "Spea…").
                HStack(spacing: expanded ? 4 : 6) {
                    Image(systemName: icon).font(.system(size: 13))
                    if expanded {
                        // Open: every device's whole name, one per line, shrinking to fit the
                        // column rather than breaking a word ("Sp-eak-er") or cutting it ("Living Ro…").
                        VStack(spacing: 1) {
                            ForEach(name.components(separatedBy: " + "), id: \.self) { n in
                                Text(n)
                                    .font(.system(size: 13, weight: .semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                            }
                        }
                    } else {
                        Text(name)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                    }
                }
            }
        }
        .accessibilityLabel("Playing on \(name). Choose device")
    }

    private func feelTV(first: Bool) -> some View {
        Button {
            if !tvOpen {
                tvReminder = true
            } else if PlayerModel.shared.onBluetooth && FeelTVLink.shared.connected != nil {
                // On Bluetooth, Feel TV plays along with its own copy.
                withAnimation(.spring(duration: 0.4)) { PlayerModel.shared.playAlongNow() }
            } else {
                // Otherwise the device list opens, where the Apple TV is chosen.
                trigger.show()
            }
        } label: {
            look(first: first) {
                HStack(spacing: 6) {
                    Image(systemName: "appletv.fill").font(.system(size: 12))
                    Text("Feel TV").font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.5)
                    if first && !expanded {
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                    }
                }
            }
        }
        .accessibilityLabel(tvOpen
            ? "Feel TV is open on \(FeelTVLink.shared.connected?.displayName ?? "your Apple TV"). Send the song to it"
            : "Feel TV. Open the Feel TV app on your Apple TV first")
        .popover(isPresented: $tvReminder, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            TVReminder().presentationCompactAdaptation(.popover)
        }
    }
}

/// The small card under the Feel TV button while Feel TV is not open on the Apple TV.
private struct TVReminder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "appletv.fill").font(.system(size: 15))
                (Text("Open the ") + Text("Feel TV").italic() + Text(" app"))
                    .font(.system(size: 17, weight: .bold))
            }
            .foregroundStyle(Palette.panInk)
            Text("Open it on your Apple TV to transfer the feelings to it.")
                .font(.system(size: 14))
                .foregroundStyle(Palette.panInk)
            Rectangle().fill(Color(white: 0.25)).frame(height: 1)
            Text("Not on your Apple TV yet? Download Feel TV from the App Store on your Apple TV.")
                .font(.system(size: 13))
                .foregroundStyle(Palette.panDim)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 250, alignment: .leading)
        .padding(14)
        .background(Color(white: 0.11))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }
}

/// Feel TV's delay, across the open last card while Feel TV and a Bluetooth device play
/// together: a dial to turn with a thumb (a flick carries it on, like any list on iOS), 1 ms
/// buttons for the last touch, and Listen, which hears both devices through the microphone
/// and suggests the value.
private struct DelayRow: View {
    @Bindable var model: PlayerModel
    /// A touch here is not a tap on the card or a swipe of it.
    var onTouch: () -> Void
    /// The dial started or stopped moving.
    var turning: (Bool) -> Void
    /// The tick: the card closes.
    var done: () -> Void
    static let height: CGFloat = 104
    @State private var listener = DelayListener.shared
    @State private var repeatTask: Task<Void, Never>?

    /// "150 ms", or "-80 ms" when the TV plays ahead.
    static func label(_ ms: Int) -> String { "\(ms) ms" }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text("Feel TV delay")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.panDim)
                Text(Self.label(model.tvDelayMs))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.panInk)
                Spacer(minLength: 4)
                Button {
                    onTouch()
                    Task { await listener.listen() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: listener.busy ? "waveform" : "ear")
                            .symbolEffect(.variableColor.iterative, isActive: listener.busy)
                        Text(listener.busy ? "Listening" : "Listen")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Palette.panInk.opacity(listener.step == .idle ? 1 : 0.6), in: Capsule())
                }
                .disabled(listener.step != .idle)
                .accessibilityLabel("Listen with the microphone and suggest the delay")
            }
            HStack(spacing: 6) {
                step(-1, "minus")
                DelayDial(model: model, onTouch: onTouch, turning: turning)
                    .frame(height: 40)
                step(1, "plus")
                Button(action: done) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 30, height: 30)
                        .background(Palette.panInk, in: Circle())
                }
                .accessibilityLabel("Done. Close the card")
            }
            status
        }
        // A touch between the controls is not a tap on the card (which would close it).
        .contentShape(Rectangle())
        .onTapGesture { onTouch() }
        .accessibilityElement(children: .contain)
    }

    /// What Feel is doing, what it heard, or how to use the row.
    private var status: some View {
        Group {
            switch listener.step {
            case .asking: Text("Allow the microphone, so Feel can listen.")
            case .speaker: Text("Listening to your speaker. Hold the iPhone where you listen.")
            case .tv: Text("Listening to the TV.")
            case .working: Text("Working it out.")
            case .idle:
                if let h = listener.heard {
                    if abs(h.suggested - model.tvDelayMs) <= 5 {
                        Text("In step: both reach you together.")
                    } else {
                        Button {
                            onTouch()
                            withAnimation(.spring(duration: 0.4)) { model.setTVDelay(h.suggested) }
                        } label: {
                            (Text("Heard both. ") + Text("Use \(Self.label(h.suggested))").underline().foregroundColor(Palette.panInk))
                        }
                        .accessibilityLabel("Use the suggested delay, \(h.suggested) milliseconds")
                    }
                } else if let p = listener.problem {
                    Text(p)
                } else {
                    Text("Turn the dial, or let Feel listen and suggest it.")
                }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Palette.panDim)
        .lineLimit(2)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
    }

    /// One millisecond a tap; held, ten every tenth of a second.
    private func step(_ d: Int, _ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Palette.panInk)
            .frame(width: 30, height: 30)
            .background(Palette.btnOff, in: Circle())
            .contentShape(Circle())
            .onTapGesture { onTouch(); model.nudgeTVDelay(d) }
            .onLongPressGesture(minimumDuration: 0.4, perform: {}, onPressingChanged: { down in
                repeatTask?.cancel()
                guard down else { return }
                repeatTask = Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    while !Task.isCancelled {
                        onTouch()
                        model.nudgeTVDelay(d * 10)
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }
            })
            .accessibilityElement()
            .accessibilityLabel(d > 0 ? "One millisecond more" : "One millisecond less")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.nudgeTVDelay(d) }
    }
}

/// The delay as a ruler under a fixed needle: drag it sideways, or flick it and let it run on
/// (a real scroll view, so it moves and comes to rest exactly like every list on iOS). A tick
/// every 10 ms, a taller one every 100, a number every 500. One point of thumb travel is
/// 2 ms, so the whole six seconds are 3000 points of ruler.
private struct DelayDial: View {
    @Bindable var model: PlayerModel
    var onTouch: () -> Void
    /// The ruler started or stopped moving (thumb or glide).
    var turning: (Bool) -> Void
    /// Points of ruler per millisecond.
    private let perMs: CGFloat = 0.5
    @State private var position = ScrollPosition(x: 0)
    /// The thumb (or its flick) is moving the ruler: the ruler sets the delay. Otherwise the
    /// delay (the buttons, a suggestion) moves the ruler.
    @State private var moving = false

    private var range: ClosedRange<Int> { PlayerModel.tvDelayRange }
    private func x(for ms: Int) -> CGFloat { CGFloat(ms - range.lowerBound) * perMs }

    var body: some View {
        GeometryReader { geo in
            let half = geo.size.width / 2
            ScrollView(.horizontal) {
                Canvas { ctx, size in
                    var ms = range.lowerBound
                    while ms <= range.upperBound {
                        let px = x(for: ms)
                        let big = ms % 100 == 0, zero = ms == 0
                        let h: CGFloat = zero ? 20 : (big ? 14 : 7)
                        ctx.fill(Path(CGRect(x: px - (zero ? 1 : 0.5), y: size.height - h, width: zero ? 2 : 1, height: h)),
                                 with: .color(Color(white: zero ? 0.95 : (big ? 0.6 : 0.35))))
                        if ms % 500 == 0 {
                            ctx.draw(Text("\(ms)").font(.system(size: 9, weight: .semibold)).foregroundColor(Color(white: 0.55)),
                                     at: CGPoint(x: px, y: 6))
                        }
                        ms += 10
                    }
                }
                .frame(width: x(for: range.upperBound), height: geo.size.height)
                .padding(.horizontal, half)
            }
            .scrollIndicators(.hidden)
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { _, offset in
                guard moving else { return }
                model.setTVDelay(range.lowerBound + Int((offset / perMs).rounded()))
            }
            .onScrollPhaseChange { _, phase in
                onTouch()
                moving = phase != .idle
                turning(moving)
                // At rest: exactly on the delay's own mark.
                if phase == .idle { position.scrollTo(x: x(for: model.tvDelayMs)) }
            }
            .onChange(of: model.tvDelayMs) {
                if !moving { withAnimation(.spring(duration: 0.35)) { position.scrollTo(x: x(for: model.tvDelayMs)) } }
            }
            .onAppear { position.scrollTo(x: x(for: model.tvDelayMs)) }
            .onDisappear { turning(false) }
            // The needle: the value is what sits under it.
            .overlay {
                Capsule().fill(Color.white).frame(width: 2.5, height: geo.size.height - 8)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .allowsHitTesting(false)
            }
            .mask {
                // The ruler fades out at both ends of the window.
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                       .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
        .background(Palette.btnOff.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        // A tick in the hand every 10 ms.
        .sensoryFeedback(.selection, trigger: model.tvDelayMs / 10)
        .accessibilityElement()
        .accessibilityLabel("Feel TV delay")
        .accessibilityValue("\(model.tvDelayMs) milliseconds")
        .accessibilityAdjustableAction { dir in
            model.nudgeTVDelay(dir == .increment ? 10 : -10)
        }
    }
}

/// Holds the hidden system route picker so a normal SwiftUI button can open it.
private final class RouteTrigger {
    weak var picker: AVRoutePickerView?
    func show() {
        guard let picker, let button = Self.firstButton(in: picker) else { return }
        button.sendActions(for: .touchUpInside)
    }
    private static func firstButton(in view: UIView) -> UIButton? {
        for sub in view.subviews {
            if let b = sub as? UIButton { return b }
            if let b = firstButton(in: sub) { return b }
        }
        return nil
    }
}

private struct RoutePicker: UIViewRepresentable {
    let trigger: RouteTrigger
    func makeCoordinator() -> Watcher { Watcher() }
    /// Tells the player when the device list opens and closes.
    final class Watcher: NSObject, AVRoutePickerViewDelegate {
        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            MainActor.assumeIsolated { PlayerModel.shared.routePickerOpened() }
        }
        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            MainActor.assumeIsolated { PlayerModel.shared.routePickerClosed() }
        }
    }
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.delegate = context.coordinator
        v.prioritizesVideoDevices = false
        trigger.picker = v
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) { trigger.picker = uiView }
}

/// A white edge that fills around the Play/Pause button while a press is still reaching the
/// speaker (AirPlay to an Apple TV takes a couple of seconds), and disappears once it has.
private struct PressRing: View {
    var press: PlayerModel.Press?
    var body: some View {
        if let press {
            TimelineView(.animation) { tl in
                // Fills in half the time the press takes to reach the speaker (owner, 2.0).
                let p = min(max(tl.date.timeIntervalSince(press.start) / max(press.length / 2, 0.1), 0), 1)
                let f = press.reverse ? 1 - p : p
                ZStack {
                    Circle().stroke(Color(white: 0.25), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: f)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .padding(-4.5)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }
}

/// "Pick an MP3 file": the open folder's songs, searchable by name, and Rohit's own songs to buy
/// ($2 each, for life). "Files" opens the system picker for a song anywhere else.
private struct SongSearch: View {
    var tracks: [URL]
    var current: URL?
    var choose: (URL) -> Void
    var playOriginal: (Store.Original) -> Void
    /// A song just bought (plays it and opens "set your goal").
    var bought: (Store.Original) -> Void
    var pauseMain: () -> Void
    var browse: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    @State private var query = ""
    /// The 15-second sample playing, if any.
    @State private var sampling: String?
    @State private var sampler: AVAudioPlayer?
    @State private var buying: String?

    private func matches(_ name: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || name.localizedStandardContains(q)
    }
    private var shown: [URL] { tracks.filter { matches($0.lastPathComponent) } }
    private var originals: [Store.Original] { Store.originalsInApp.filter { matches($0.title) } }

    var body: some View {
        NavigationStack {
            List {
                if !shown.isEmpty {
                    Section(tracks.isEmpty ? "" : "Your folder") {
                        ForEach(shown, id: \.self) { track in
                            Button {
                                choose(track)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(track.deletingPathExtension().lastPathComponent)
                                        .foregroundStyle(Color.primary)
                                    Spacer()
                                    if track == current {
                                        Image(systemName: "checkmark").foregroundStyle(Color.primary)
                                    }
                                }
                            }
                            .accessibilityAddTraits(track == current ? .isSelected : [])
                        }
                    }
                }
                if !originals.isEmpty {
                    Section {
                        ForEach(originals) { song in originalRow(song) }
                    } header: {
                        Text("Songs by Rohit")
                    } footer: {
                        Text(store.canPay
                             ? "Made by Rohit, Feel's maker, with ElevenLabs. Spark is free: take it once and it is yours to loop in Feel for life. Tap the circle for a 15-second sample."
                             : "Purchases are turned off for this Apple Account (Screen Time or a managed device).")
                    }
                }
            }
            .overlay {
                if shown.isEmpty && originals.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search songs")
            .navigationTitle("Pick an MP3 file")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Files") {
                        browse()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .buttonStyle(.automatic)
        .onDisappear { stopSample() }
    }

    @ViewBuilder private func originalRow(_ song: Store.Original) -> some View {
        let owned = store.owns(song)
        HStack(spacing: 12) {
            if owned {
                Button {
                    playOriginal(song)
                    dismiss()
                } label: {
                    HStack {
                        Text(song.title).foregroundStyle(Color.primary)
                        Spacer()
                        if current?.lastPathComponent == song.url?.lastPathComponent {
                            Image(systemName: "checkmark").foregroundStyle(Color.primary)
                        } else {
                            Image(systemName: "repeat").foregroundStyle(Color.secondary)
                        }
                    }
                }
                .accessibilityHint("Plays on loop")
            } else {
                Button { toggleSample(song) } label: {
                    Image(systemName: sampling == song.id ? "stop.circle.fill" : "play.circle")
                        .font(.title2)
                        .foregroundStyle(Color.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(sampling == song.id ? "Stop sample" : "Play 15-second sample of \(song.title)")
                Text(song.title)
                Spacer()
                if song.free {
                    // Given away: the song's real App Store price struck through, then "Free".
                    Button {
                        stopSample()
                        store.takeFree(song)
                        dismiss()
                        bought(song)
                    } label: {
                        HStack(spacing: 6) {
                            if let product = store.songs[song.id] {
                                Text(product.displayPrice).strikethrough().foregroundStyle(.secondary)
                            }
                            Text("Free").fontWeight(.semibold)
                        }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.primary)
                    .accessibilityLabel(store.songs[song.id].map { "\(song.title), usually \($0.displayPrice), free" } ?? "\(song.title), free")
                } else if let product = store.songs[song.id] {
                    Button {
                        Task {
                            stopSample()
                            buying = song.id
                            let done = await store.purchase(product)
                            buying = nil
                            if done {
                                dismiss()
                                bought(song)
                            }
                        }
                    } label: {
                        if buying == song.id {
                            ProgressView()
                        } else {
                            Text(product.displayPrice).fontWeight(.semibold)
                        }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.primary)
                    .disabled(!store.canPay || buying != nil)
                    .accessibilityLabel("Buy \(song.title) for \(product.displayPrice)")
                } else if store.checked {
                    // The App Store did not answer for this song (offline, or not on sale here).
                    Text("Unavailable").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
        }
    }

    private func toggleSample(_ song: Store.Original) {
        if sampling == song.id { stopSample(); return }
        stopSample()
        guard let url = song.url, let p = try? AVAudioPlayer(contentsOf: url) else { return }
        pauseMain()
        sampler = p
        sampling = song.id
        p.play()
        let id = song.id
        Task {
            try? await Task.sleep(for: .seconds(15))
            if sampling == id { stopSample() }
        }
    }

    private func stopSample() {
        sampler?.stop()
        sampler = nil
        sampling = nil
    }
}

/// Slider with a knob 30% smaller than the system one (27×17 pt instead of about 38×24).
private struct FeelSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var label: String
    var step: Double
    var valueText: String
    var onTouch: () -> Void = {}
    /// The song's timeline: only a hold of this many seconds on the knob lets it move, so a
    /// touch on the line (or a brush of the knob) never moves the song by mistake.
    var holdToMove: Double? = nil
    private let knob = CGSize(width: 27, height: 17)
    @State private var touch: (id: Int, onKnob: Bool)? = nil
    @State private var touchID = 0
    @State private var armed = false

    var body: some View {
        GeometryReader { geo in
            let span = max(range.upperBound - range.lowerBound, 0.0001)
            let f = CGFloat(min(max((value - range.lowerBound) / span, 0), 1))
            let x = f * max(geo.size.width - knob.width, 0)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 0.18)).frame(height: 6)
                Capsule().fill(Palette.panInk).frame(width: x + knob.width / 2, height: 6)
                Capsule()
                    .fill(Color.white)
                    .frame(width: knob.width, height: knob.height)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .scaleEffect(armed ? 1.3 : 1)
                    .animation(.spring(duration: 0.25), value: armed)
                    .overlay {
                        // The hold filling around the knob, then the knob lifts: it can move now.
                        if let hold = holdToMove, let t = touch, t.onKnob, !armed {
                            HoldRing(seconds: hold, id: t.id)
                        }
                    }
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .transaction { $0.animation = nil }
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { g in
                if let hold = holdToMove {
                    if touch == nil {
                        // Only a touch that starts on the knob counts.
                        let onKnob = abs(g.startLocation.x - (x + knob.width / 2)) < knob.width / 2 + 12
                        touchID += 1
                        touch = (touchID, onKnob)
                        if onKnob {
                            let id = touchID
                            Task {
                                try? await Task.sleep(for: .seconds(hold))
                                if touch?.id == id { armed = true; UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
                            }
                        }
                    }
                    guard armed else { return }
                }
                onTouch()
                let nf = min(max((g.location.x - knob.width / 2) / max(geo.size.width - knob.width, 1), 0), 1)
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { value = range.lowerBound + Double(nf) * span }
            }.onEnded { _ in
                touch = nil
                armed = false
            })
        }
        .frame(height: 34)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(valueText)
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: value = min(value + step, range.upperBound)
            case .decrement: value = max(value - step, range.lowerBound)
            @unknown default: break
            }
        }
    }
}

/// A white line filling around the timeline's knob while it is held, before it can move.
private struct HoldRing: View {
    var seconds: Double
    var id: Int
    @State private var start = Date()
    var body: some View {
        TimelineView(.animation) { tl in
            let f = min(tl.date.timeIntervalSince(start) / seconds, 1)
            Capsule().trim(from: 0, to: f)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .padding(-4)
        }
        .id(id)
        .allowsHitTesting(false)
    }
}

/// GitHub-style grid of the song: one column per moment, 7 bands (low at the bottom), a thin
/// red line where the song is now. The song comes alive from left to right as it plays:
///
/// - ahead of the red line the grid is asleep: only a faint shape of what is to come;
/// - behind it the grid is awake, at the loudness the song had there, and it breathes with the
///   sound now: the bottom rows with the bass, the middle rows with the middle, the top rows
///   with the highs;
/// - the columns the line has just passed are still bright from waking, cooling as it moves on;
/// - every beat sends a wave of light back through everything already played, strongest in
///   the rows of the part of the sound that carried that beat;
/// - cells twinkle with the Volume card's own lights.
///
/// By the song's end the whole grid is awake and moving. Paused, it holds still. In the calm
/// mode there are no waves and no twinkling, and the breathing is half as deep.
private struct FrequencyGrid: View {
    var model: PlayerModel
    static let shades: [Double] = [0.13, 0.28, 0.48, 0.72, 0.95]

    /// Which light a cell copies: every run of 6 cells in a row is one of the Volume card's
    /// rows (picked by a fixed hash, so the pattern looks random but never changes), and each
    /// cell is one of that row's 6 lights, shuffled.
    static func light(column c: Int, row r: Int) -> (row: Int, index: Int) {
        let g = c / 6
        var h = UInt32(truncatingIfNeeded: g &* 73856093) ^ UInt32(truncatingIfNeeded: r &* 19349663)
        h = (h ^ (h >> 13)) &* 0x5bd1e995
        h ^= h >> 15
        let lightRow = Int(h % 3)
        let index = (c % 6 * 5 + Int((h >> 8) % 6)) % 6
        return (lightRow, index)
    }

    var body: some View {
        // Read here, so the grid is drawn again as the song moves (60 times a second while it plays).
        let grid = model.heatmap
        let duration = model.duration
        let progress = duration > 0 ? model.current / duration : 0
        let masks = model.masks
        let playing = model.isPlaying
        let calm = model.calm
        Canvas { ctx, size in
            let rows = 7
            let gap: CGFloat = 1.5
            let cell = max(1, (size.height - gap * CGFloat(rows - 1)) / CGFloat(rows))
            let cols = max(1, Int((size.width + gap) / (cell + gap)))
            let used = CGFloat(cols) * (cell + gap) - gap
            let x0 = (size.width - used) / 2
            func rect(_ c: Int, _ r: Int) -> CGRect {
                CGRect(x: x0 + CGFloat(c) * (cell + gap), y: size.height - CGFloat(r + 1) * cell - CGFloat(r) * gap,
                       width: cell, height: cell)
            }
            let head = min(max(progress, 0), 1) * Double(cols)
            let headCol = Int(head)
            let now = CACurrentMediaTime()
            let glow = model.bandGlow
            let beats = playing && !calm ? model.beatLog.suffix(4).filter { now - $0.at < 1.6 } : []
            // A wave crosses a little under half the grid in a second.
            let speed = max(Double(cols) * 0.45, 14)
            var bright: [(CGRect, Double)] = []
            for c in 0..<cols {
                for r in 0..<rows {
                    var level = 0
                    if !grid.isEmpty {
                        let a = c * grid.count / cols
                        let b = max(a + 1, (c + 1) * grid.count / cols)
                        level = (a..<min(b, grid.count)).map { grid[$0][r] }.max() ?? 0
                    }
                    let shade = Self.shades[level]
                    var b: Double
                    if c > headCol {
                        // Asleep: the shape of the song to come, barely there.
                        b = 0.09 + (shade - 0.13) * 0.2
                    } else {
                        let band = r < 2 ? 0 : (r < 5 ? 1 : 2)
                        let g = playing ? Double(band < glow.count ? glow[band] : 0) : 0.6
                        b = level == 0 ? 0.13 + 0.04 * g : shade * (calm ? 0.86 + 0.14 * g : 0.7 + 0.3 * g)
                        if playing {
                            // Just woken by the line: bright, cooling over the next 8 columns.
                            let d = head - Double(c)
                            if d < 8 {
                                let k = 1 - d / 8
                                b += k * k * (level == 0 ? 0.25 : 0.6)
                            }
                            // Each beat's wave, running back through what has been played.
                            for beat in beats {
                                let age = now - beat.at
                                let from = duration > 0 ? beat.position / duration * Double(cols) : head
                                let dist = abs(Double(c) - (from - age * speed))
                                if dist < 2.5, Double(c) <= from {
                                    let part = band < beat.bands.count ? Double(beat.bands[band]) : 0
                                    b += (1 - dist / 2.5) * exp(-age / 0.9) * (0.3 + 0.7 * part) * 0.6
                                }
                            }
                            if !calm {
                                let l = Self.light(column: c, row: r)
                                if l.row < masks.count, masks[l.row] >> l.index & 1 == 1 { b += 0.16 }
                            }
                        }
                    }
                    b = min(b, 1)
                    let cellRect = rect(c, r)
                    ctx.fill(Path(roundedRect: cellRect, cornerRadius: cell * 0.25), with: .color(Color(white: b)))
                    if b > 0.82 { bright.append((cellRect, (b - 0.82) / 0.18)) }
                }
            }
            // The brightest cells glow past their own edges.
            if !bright.isEmpty {
                ctx.drawLayer { halo in
                    halo.addFilter(.shadow(color: .white.opacity(0.5), radius: cell * 0.8))
                    for (r, k) in bright {
                        halo.fill(Path(roundedRect: r, cornerRadius: cell * 0.25), with: .color(.white.opacity(0.55 * k)))
                    }
                }
            }
            let px = x0 + CGFloat(min(max(progress, 0), 1)) * used
            ctx.fill(Path(CGRect(x: px - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(Color(uiColor: .systemRed)))
        }
        .accessibilityElement()
        .accessibilityLabel(grid.isEmpty ? "Frequency map, measuring the song" : "Frequency map of the song")
    }
}

/// A black screen covered edge to edge with the light row you tapped, repeated: pills of six
/// 16 pt holes, the same size and spacing as in the Volume card, laid on a grid that starts
/// exactly on the card's own three rows.
///
/// Zooming out is a self-similar (fractal) zoom built from two copies of the tiled pattern. With
/// t = log_R(zoom) and f = frac(t), the "fine" copy shrinks from scale 1 to 1/R (holes get smaller
/// and more numerous) while a "coarse" copy, scale R^(1-f), closes in with weight f: fine holes
/// outside the coarse holes fade away, the ones inside stay. At the end of each step only the tiny
/// holes inside the big holes remain, so the tiny holes together draw the same pattern; they then
/// merge into whole holes, which is the picture the step began with, so the zoom loops forever.
/// Holes are cut out of the black, never painted, so they always show the blur behind them.
/// Below zoom 1 (pinching out) the plain pattern grows, up to R times its size.
private struct LightsScreen: View {
    var model: PlayerModel
    /// The Volume card's row that was tapped: half of the pills follow its part of the sound.
    var row: Int
    /// The Volume card's three light rows, in screen coordinates.
    var anchor: CGRect
    var zoom: CGFloat = 1
    static let R: CGFloat = 4
    /// One pill, and one grid cell (the pill plus the 4 pt gap after it), as in the Volume card.
    static let pill = CGSize(width: 130, height: 22)
    static let cell = CGSize(width: 134, height: 26)

    var body: some View {
        // Read here: the screen is drawn again on every hit of the song (never between), and
        // when the Volume card's own lights change.
        let _ = model.pulse
        let own = model.masks
        let _ = model.isPlaying
        Canvas { ctx, size in
            let full = Path(CGRect(origin: .zero, size: size))
            let o = anchor == .zero ? CGPoint(x: size.width / 2, y: size.height / 2) : anchor.origin
            let c = anchor == .zero ? o : CGPoint(x: anchor.midX, y: anchor.midY)
            let t = log(zoom) / log(Self.R)
            let f = t - floor(t)
            // (scale, weight of its holes in the mask, weight of its outlines and closed lights).
            let levels: [(CGFloat, Double, Double)]
            if t < 0 {
                levels = [(pow(Self.R, -t), 1, 1)]
            } else {
                let merge = f < 0.85 ? 0 : (f - 0.85) / 0.15
                let fade = Double(merge * merge * (3 - 2 * merge))
                levels = [(pow(Self.R, 1 - f), Double(f), Double(f)),
                          (pow(Self.R, -f), 1 - fade, Double(1 - f))]
            }
            // Scale about the lights' centre, keeping the grid's origin on the lights.
            func origin(_ scale: CGFloat) -> CGPoint {
                CGPoint(x: c.x + (o.x - c.x) * scale, y: c.y + (o.y - c.y) * scale)
            }
            // Every pill has its own lights (see HoleLights): the same pill shows the same
            // lights at every size, so the zoom still loops. The three pills where the Volume
            // card's rows are show those rows themselves.
            var known: [Int: Int] = [:]
            func mask(_ i: Int, _ j: Int) -> Int {
                if i == 0, j >= 0, j < 3, j < own.count { return own[j] }
                let key = i &* 100_003 &+ j
                if let m = known[key] { return m }
                let m = MainActor.assumeIsolated { model.holeMask(column: i, row: j, favour: row) }
                known[key] = m
                return m
            }
            var solids: [Int: GraphicsContext.ResolvedImage] = [:]
            var marks: [Int: GraphicsContext.ResolvedImage] = [:]
            func solid(_ m: Int) -> GraphicsContext.ResolvedImage {
                if let r = solids[m] { return r }
                let r = ctx.resolve(Image(uiImage: MainActor.assumeIsolated { Self.tile(m, solid: true) }))
                solids[m] = r
                return r
            }
            func mark(_ m: Int) -> GraphicsContext.ResolvedImage {
                if let r = marks[m] { return r }
                let r = ctx.resolve(Image(uiImage: MainActor.assumeIsolated { Self.tile(m, solid: false) }))
                marks[m] = r
                return r
            }
            /// Every pill on screen at a scale: its place on the grid and its rectangle.
            func each(_ scale: CGFloat, _ body: (Int, Int, CGRect) -> Void) {
                let og = origin(scale)
                let w = Self.cell.width * scale, h = Self.cell.height * scale
                let i0 = Int(floor(-og.x / w)), i1 = Int(ceil((size.width - og.x) / w))
                let j0 = Int(floor(-og.y / h)), j1 = Int(ceil((size.height - og.y) / h))
                guard i1 > i0, j1 > j0, (i1 - i0) * (j1 - j0) < 20_000 else { return }
                for j in j0..<j1 {
                    for i in i0..<i1 {
                        body(i, j, CGRect(x: og.x + CGFloat(i) * w, y: og.y + CGFloat(j) * h, width: w, height: h))
                    }
                }
            }
            ctx.drawLayer { cover in
                // The black, with each level's pill outlines and closed lights drawn on it...
                cover.fill(full, with: .color(Palette.pan))
                for (scale, _, alpha) in levels where alpha > 0.001 {
                    var l = cover
                    l.opacity = alpha
                    each(scale) { i, j, r in l.draw(mark(mask(i, j)), in: r) }
                    // The Volume card's own three rows, edged in red: a tap there closes the screen.
                    let og = origin(scale)
                    for j in 0..<3 {
                        let r = CGRect(x: og.x + 0.5 * scale, y: og.y + (CGFloat(j) * Self.cell.height + 0.5) * scale,
                                       width: (Self.pill.width - 1) * scale, height: (Self.pill.height - 1) * scale)
                        l.stroke(Path(roundedRect: r, cornerRadius: r.height / 2),
                                 with: .color(Color(uiColor: .systemRed)), lineWidth: max(1.5 * scale, 1))
                    }
                }
                // ...then the open holes cut out of it.
                cover.blendMode = .destinationOut
                cover.drawLayer { see in
                    see.fill(full, with: .color(.white))
                    see.blendMode = .destinationOut
                    for (scale, alpha, _) in levels where alpha > 0.001 {
                        var l = see
                        l.opacity = alpha
                        // A hair over each neighbour, so no line of light shows between two pills.
                        each(scale) { i, j, r in l.draw(solid(mask(i, j)), in: r.insetBy(dx: -0.4, dy: -0.4)) }
                    }
                }
            }
        }
    }

    /// One grid cell: a pill of six 16 pt lights plus the 4 pt gap after it. `solid` is the mask:
    /// opaque everywhere except the open lights. Otherwise the marks drawn on the black: the pill's
    /// outline and the closed lights in dark grey, on a clear background.
    @MainActor static var tiles: [Int: UIImage] = [:]
    @MainActor static func tile(_ mask: Int, solid: Bool) -> UIImage {
        let key = mask * 2 + (solid ? 1 : 0)
        if let t = tiles[key] { return t }
        // Any six lights can be open (64 patterns, a mask and a drawing of each).
        if tiles.count > 140 { tiles.removeAll() }
        let d: CGFloat = 16, gap: CGFloat = 4, padX: CGFloat = 7, padY: CGFloat = 3, between: CGFloat = 4
        let pillW = 6 * d + 5 * gap + 2 * padX, pillH = d + 2 * padY
        let open = (0..<6).filter { mask >> $0 & 1 == 1 }
        let closed = (0..<6).filter { mask >> $0 & 1 == 0 }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 4
        fmt.opaque = false
        let img = UIGraphicsImageRenderer(size: CGSize(width: pillW + between, height: pillH + between), format: fmt).image { r in
            let cg = r.cgContext
            if solid {
                UIColor.white.setFill()
                cg.fill(CGRect(x: 0, y: 0, width: pillW + between, height: pillH + between))
                cg.setBlendMode(.clear)
                for i in open {
                    cg.fillEllipse(in: CGRect(x: padX + CGFloat(i) * (d + gap), y: padY, width: d, height: d))
                }
            } else {
                UIColor(white: 0.23, alpha: 1).setStroke()
                let pill = UIBezierPath(roundedRect: CGRect(x: 0.5, y: 0.5, width: pillW - 1, height: pillH - 1), cornerRadius: pillH / 2)
                pill.lineWidth = 1
                pill.stroke()
                UIColor(white: 0.16, alpha: 1).setFill()
                for i in closed {
                    cg.fillEllipse(in: CGRect(x: padX + CGFloat(i) * (d + gap), y: padY, width: d, height: d))
                }
            }
        }
        tiles[key] = img
        return img
    }
}

/// A two-finger pinch that reports how much the fingers moved apart since the last report
/// (>1 apart, <1 together). Each report starts fresh, so the zoom never jumps between pinches.
private struct Pinch: UIGestureRecognizerRepresentable {
    var onScale: (CGFloat) -> Void
    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer { UIPinchGestureRecognizer() }
    func handleUIGestureRecognizerAction(_ g: UIPinchGestureRecognizer, context: Context) {
        guard g.state == .began || g.state == .changed, g.scale > 0 else { return }
        onScale(g.scale)
        g.scale = 1
    }
}

/// How far the skip buttons move the song: any whole number of seconds from 1 to 10.
private struct SecondsPicker: View {
    @Binding var selected: Int
    var done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Skip by, in seconds")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.panDim)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(40), spacing: 6), count: 5), spacing: 6) {
                ForEach(1...10, id: \.self) { s in
                    Button {
                        selected = s
                        done()
                    } label: {
                        Text("\(s)")
                            .font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(selected == s ? .black : Palette.panInk)
                            .frame(width: 40, height: 40)
                            .background(selected == s ? Palette.panInk : Color(white: 0.18), in: Circle())
                    }
                    .accessibilityLabel("\(s) seconds")
                    .accessibilityAddTraits(selected == s ? .isSelected : [])
                }
            }
        }
        .padding(12)
        .background(Color(white: 0.11))
        .environment(\.colorScheme, .dark)
    }
}

private struct Lights: View {
    /// Which lights are on in each row (bit i is light i).
    var masks: [Int]
    /// Calm lights fade in and out instead of snapping.
    var calm = false
    /// Tapping a row opens the full-screen holes that follow that row.
    var onTapRow: (Int) -> Void = { _ in }
    var onFrame: (CGRect) -> Void = { _ in }
    var body: some View {
        HStack(spacing: 2) {
        Text("See")
            .font(.system(size: 13))
            .foregroundStyle(Palette.panDim)
            .fixedSize()
            .rotationEffect(.degrees(-90))
            .frame(width: 16, height: 40)
        VStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { r in
                HStack(spacing: 4) {
                    ForEach(0..<6, id: \.self) { i in
                        let on = masks[r] >> i & 1 == 1
                        Circle()
                            .fill(on ? Color.white : Palette.ledOff)
                            .shadow(color: on ? .white.opacity(0.8) : .clear, radius: 4)
                            .frame(width: 16, height: 16)
                            .animation(calm ? .easeInOut(duration: 0.3) : nil, value: on)
                    }
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 7)
                .overlay(Capsule().stroke(Palette.panLine))
                .contentShape(Capsule())
                .onTapGesture { onTapRow(r) }
            }
        }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { onFrame($0) }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityHidden(true)
    }
}

/// A record whose rotation follows the playback position.
private struct Disk: View {
    var name: String
    var angle: Double
    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    let r = size.width / 2
                    ctx.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.04)))
                    var rr = r - 3
                    while rr > r * 0.4 {
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)),
                                   with: .color(Color(white: 0.14)), lineWidth: 1.6)
                        rr -= 5
                    }
                }
                Circle()
                    .fill(Palette.ink)
                    .frame(width: d * 0.38, height: d * 0.38)
                    .overlay(
                        Text(name)
                            .font(.system(size: max(10, d * 0.055), weight: .heavy))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(Palette.onInk)
                            .padding(d * 0.04)
                            .frame(width: d * 0.38, height: d * 0.38)
                            .lineLimit(2)
                            .minimumScaleFactor(0.4)
                    )
            }
            .frame(width: d, height: d)
            .rotationEffect(.degrees(angle))
            .shadow(color: .black.opacity(0.3), radius: 12, y: 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement()
        .accessibilityLabel("Record: \(name)")
    }
}

// MARK: Back: hear the lyrics

/// Shows a note's Markdown: `#` lines as headings, the rest with inline **bold**, *italic* and `code`.
/// While a song plays, its first `lit` words are bright and the words still to come are dim.
private struct MarkdownText: View {
    var source: String
    var lit: Int? = nil
    /// Follow the Eye Tracking pointer: on by itself whenever Eye Tracking (or any pointer) is
    /// on, since only then does the note receive hover.
    var follow = false

    struct Line: Identifiable {
        var id: Int
        var size: CGFloat
        var weight: Font.Weight
        var text: AttributedString
        var isEmpty: Bool
        var wordsBefore: Int
        var words: Int
    }

    /// The word the Eye Tracking pointer (or a trackpad or Pencil hover) rests on, by its number
    /// in the note; nil while nothing hovers.
    @State private var hovered: Int?
    @State private var frames: [Int: CGRect] = [:]

    var body: some View {
        // Wide gaps between lines: Eye Tracking rests more surely on a word with room around it
        // (Apple: give gaze targets generous size and spacing).
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Self.lines(source)) { l in
                Group {
                    if l.isEmpty {
                        Color.clear.frame(height: 4)
                    } else {
                        WordFlow(spacing: l.size * 0.3, lineSpacing: 12) {
                            ForEach(Array(Self.words(l.text).enumerated()), id: \.offset) { i, w in
                                let g = l.wordsBefore + i
                                Text(w)
                                    .font(.system(size: l.size, weight: g == target ? .semibold : l.weight))
                                    .foregroundStyle(color(g))
                                    .background {
                                        if g == target {
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .fill(Palette.ink.opacity(0.08)).padding(-3)
                                        }
                                    }
                                    .background(GeometryReader { geo in
                                        Color.clear.preference(key: WordFrames.self, value: [g: geo.frame(in: .named("note"))])
                                    })
                            }
                        }
                        .padding(.top, l.size == 18 ? 6 : 0)
                    }
                }
                .id(l.id)
            }
        }
        .coordinateSpace(name: "note")
        .onPreferenceChange(WordFrames.self) { frames = $0 }
        // Apple's Eye Tracking moves a pointer where you look: the word after the one it rests on
        // is the one to read next, so it stands out and the words after it step back.
        .onContinuousHover(coordinateSpace: .named("note")) { phase in
            switch phase {
            case .active(let p):
                guard follow else { hovered = nil; return }
                hovered = frames.first { $0.value.insetBy(dx: -3, dy: -6).contains(p) }?.key ?? hovered
            case .ended: hovered = nil
            }
        }
    }

    /// The word to read next: the one after the word being looked at.
    private var target: Int? { hovered.map { $0 + 1 } }

    /// Before the next word: as the song lights them. The next word: full ink. After it: dimmed.
    private func color(_ g: Int) -> Color {
        let dim = Palette.ink.opacity(0.3)
        if let t = target {
            if g > t { return dim }
            if g == t { return Palette.ink }
        }
        if let lit, g >= lit { return dim }
        return Palette.ink
    }

    /// A line's words, each keeping its own style (italic stays italic).
    static func words(_ a: AttributedString) -> [AttributedString] {
        var out: [AttributedString] = []
        var startIdx: AttributedString.Index?
        var i = a.startIndex
        while i < a.endIndex {
            let ws = a.characters[i].isWhitespace
            if !ws && startIdx == nil { startIdx = i }
            if ws, let s0 = startIdx { out.append(AttributedString(a[s0..<i])); startIdx = nil }
            i = a.characters.index(after: i)
        }
        if let s0 = startIdx { out.append(AttributedString(a[s0..<a.endIndex])) }
        return out
    }

    static func lines(_ source: String) -> [Line] {
        var out: [Line] = []
        var before = 0
        for (i, raw) in source.components(separatedBy: "\n").enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            var body = raw, size: CGFloat = 16, weight = Font.Weight.regular
            if line.hasPrefix("### ") { body = String(line.dropFirst(4)); size = 16; weight = .semibold }
            else if line.hasPrefix("## ") { body = String(line.dropFirst(3)); size = 18; weight = .bold }
            else if line.hasPrefix("# ") { body = String(line.dropFirst(2)); size = 22; weight = .bold }
            let text = (try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(body)
            let words = String(text.characters).split(whereSeparator: { $0.isWhitespace }).count
            out.append(Line(id: i, size: size, weight: weight, text: text, isEmpty: line.isEmpty,
                            wordsBefore: before, words: words))
            before += words
        }
        return out
    }

}

/// Where each word of the note is drawn, by its number in the note.
private struct WordFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) { value.merge(nextValue()) { $1 } }
}

/// Words laid out like a paragraph: left to right, wrapping to the next row when full.
private struct WordFlow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews) {
            for (i, x) in zip(row.items, row.xs) {
                subviews[i].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + row.y), proposal: .unspecified)
            }
        }
    }
    private struct Row { var items: [Int] = []; var xs: [CGFloat] = []; var width: CGFloat = 0; var y: CGFloat = 0; var height: CGFloat = 0 }
    private func arrange(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, v) in subviews.enumerated() {
            let size = v.sizeThatFits(.unspecified)
            var r = rows[rows.count - 1]
            let x = r.items.isEmpty ? 0 : r.width + spacing
            if !r.items.isEmpty && x + size.width > width {
                rows.append(Row(items: [i], xs: [0], width: size.width, y: r.y + r.height + lineSpacing, height: size.height))
            } else {
                r.items.append(i); r.xs.append(x); r.width = x + size.width; r.height = max(r.height, size.height)
                rows[rows.count - 1] = r
            }
        }
        return rows
    }
}

/// A bright light from the "Playing on" button to the Dynamic Island, then a flash that
/// dissolves into the island's black, when the sound moves to an AirPlay device.
private struct AirPlayLight: View {
    var model: PlayerModel
    var from: CGRect
    private var name: String { FeelTVLink.shared.soundOnTV ? "Feel TV · \(FeelTVLink.shared.connected?.displayName ?? "")" : model.outputName }
    private var icon: String { FeelTVLink.shared.soundOnTV ? "appletv.fill" : model.outputIcon }
    /// 0 hidden, 1 at the button, 2 at the island, 3 flash, 4 island open in full, 5 closing.
    @State private var stage = 0

    private var window: UIWindow? { (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow }
    private var island: CGPoint {
        let top = window?.safeAreaInsets.top ?? 59
        return CGPoint(x: (window?.bounds.width ?? 400) / 2, y: top / 2)
    }
    /// The island opened in full, as a Live Activity's expanded view.
    private var openSize: CGSize { CGSize(width: (window?.bounds.width ?? 400) - 20, height: 150) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            Circle()
                .fill(.white)
                .frame(width: 18, height: 18)
                .shadow(color: .white, radius: 12)
                .shadow(color: .white.opacity(0.8), radius: 24)
                .scaleEffect(stage == 2 ? 0.6 : 1)
                .position(stage >= 2 ? island : CGPoint(x: from.midX, y: from.midY))
                .opacity(stage == 1 || stage == 2 ? 1 : 0)
            let open = stage == 4
            RoundedRectangle(cornerRadius: open ? 46 : 25, style: .continuous)
                .fill(stage == 3 ? Color.white : Color.black)
                .frame(width: open ? openSize.width : (stage == 3 ? 170 : 126),
                       height: open ? openSize.height : (stage == 3 ? 50 : 37))
                .shadow(color: .white.opacity(stage == 3 ? 1 : 0), radius: 30)
                .overlay { if open { openContent.transition(.opacity) } }
                .position(x: island.x, y: open ? island.y - 18.5 + openSize.height / 2 : island.y)
                .opacity(stage >= 3 ? 1 : 0)
        }
        .onChange(of: model.airPlayArrivals) {
            guard from != .zero else { return }
            Task {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { stage = 1 }
                try? await Task.sleep(for: .milliseconds(50))
                withAnimation(.easeIn(duration: 0.4)) { stage = 2 }
                try? await Task.sleep(for: .milliseconds(400))
                withAnimation(.easeOut(duration: 0.18)) { stage = 3 }
                try? await Task.sleep(for: .milliseconds(200))
                // The island opens in full for 2 seconds: the sound has left the iPhone for the device.
                withAnimation(.spring(duration: 0.45, bounce: 0.2)) { stage = 4 }
                try? await Task.sleep(for: .milliseconds(2450))
                withAnimation(.spring(duration: 0.4, bounce: 0.1)) { stage = 5 }
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(.easeOut(duration: 0.25)) { stage = 0 }
            }
        }
        .accessibilityHidden(true)
    }

    private var openContent: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Image("Logo")
                    .resizable()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Playing on")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(white: 0.6))
                    Text(name)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 14) {
                Image(systemName: "iphone")
                Image(systemName: "arrow.right")
                    .font(.system(size: 15, weight: .bold))
                    .symbolEffect(.wiggle.right, options: .repeat(.continuous))
                Image(systemName: icon == "iphone" ? "airplayaudio" : icon)
            }
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(.white)
        }
        .padding(.horizontal, 26)
        .padding(.top, 44)
        .padding(.bottom, 16)
    }
}

/// Opens Feel's own page in the Settings app (reminder time, notifications).
/// Turns the card over: on the Feel screen to "set your goal", and there back to Feel. The same
/// symbol in the same place on both sides, left of the Settings symbol.
private struct FlipButton: View {
    var toGoal: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.soft)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(toGoal ? "Set your goal" : "Back to Feel")
    }
}

private struct AppSettingsButton: View {
    var body: some View {
        Link(destination: URL(string: UIApplication.openSettingsURLString)!) {
            // The Notifications symbol from the Settings app: the page holds the reminder time
                // and Feel's notification settings.
            Image(systemName: "app.badge")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.soft)
                .frame(width: 40, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Reminder and notification settings")
    }
}

/// A sideways swipe anywhere on a view, recognised alongside scrolling (UIKit pan with a
/// delegate that allows simultaneous recognition), so it also works over scrolling text.
private struct SideSwipe: UIGestureRecognizerRepresentable {
    var onSwipe: () -> Void
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.delegate = context.coordinator
        return g
    }
    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        guard g.state == .ended else { return }
        let t = g.translation(in: g.view)
        if isSwipe(CGSize(width: t.x, height: t.y)) { onSwipe() }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
    }
}

/// The back of the card: "set your goal" (one goal in 100 characters, and how to use Feel as a
/// Pomodoro for it), or, from the symbol at the top left, "hear the lyrics" (the song's note).
/// The lyrics page turns back to the goal when the song comes round to its end.
private struct BackFace: View {
    @Bindable var model: PlayerModel
    var text: String
    /// Words of the note lit so far while the song plays (nil: the whole note is lit).
    var lit: Int?
    var flip: () -> Void
    @State private var manage = false
    @State private var draft = ""
    @State private var example = 0
    /// The two tips shown once a goal is set with Enter.
    @State private var showTips = false
    @FocusState private var editing: Bool
    /// The current goal whose details fill the card (nil: the goals, or the lyrics).
    @State private var detailGoal: String?
    /// A completed goal whose details fill the card, to read only.
    @State private var detailPast: PlayerModel.PastGoal?
    @State private var detailDraft = ""
    @FocusState private var writing: Bool
    /// Where the keyboard starts on the screen, and where the details page ends: the page stops
    /// above the keyboard, so the line being written is never under it.
    @State private var keyboardTop: CGFloat = .infinity
    @State private var detailBottom: CGFloat = 0
    private var inDetail: Bool { detailGoal != nil || detailPast != nil }
    private var page: MirrorUI.BackPage { MirrorUI.shared.backPage }
    var body: some View {
        Card {
            VStack(spacing: 14) {
                Group {
                    if inDetail { (Text(detailPast == nil ? "write the " : "read the ") + Text("details").italic()) }
                    else if page == .goal { (Text("set your ") + Text("goal").italic()) }
                    else { (Text("hear the ") + Text("lyrics").italic()) }
                }
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    Group { if inDetail { detailBackButton } else { pageButton } }.offset(x: -8)
                }
                .overlay(alignment: .trailing) {
                    HStack(spacing: 0) {
                        FlipButton(toGoal: false) { writing = false; save(); flip() }
                        AppSettingsButton()
                    }
                    .offset(x: 8)
                }
                .arrive()
                if inDetail {
                    detailPage
                        .transition(.opacity)
                        .arrive()
                } else {
                ScrollView {
                    if page == .goal {
                        VStack(alignment: .leading, spacing: 18) {
                            goalField
                            steps
                            currentGoal
                            pastGoals
                        }
                    } else {
                        MarkdownText(source: text.isEmpty ? "The note appears here once a folder is open." : text, lit: lit,
                                     follow: true)
                            .foregroundStyle(text.isEmpty ? Palette.soft : Palette.ink)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .onScrollGeometryChange(for: Double.self) { g in
                    let room = g.contentSize.height - g.containerSize.height
                    return room > 0 ? ((g.contentOffset.y + g.contentInsets.top) / room * 100).rounded() / 100 : 0
                } action: { _, f in MirrorUI.shared.noteScroll = min(max(f, 0), 1) }
                .arrive()
                }
                if !inDetail {
                HStack(spacing: 18) {
                    Button("Manage subscription") { manage = true }
                    // Every App Store subscription on this Apple Account, in the App Store app.
                    Link("App Store subscriptions", destination: URL(string: "https://apps.apple.com/account/subscriptions")!)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.soft)
                .arrive()
                }
            }
            .padding(Space.insideCard)
        }
        .buttonStyle(BeatButtonStyle(color: Palette.ink))
        .overlay(alignment: .topLeading) { if showTips { tips } }
        .contentShape(Rectangle())
        // A tap outside the field turns the card back (and puts the keyboard away). On a goal's
        // details a tap anywhere brings the keyboard up; a completed goal's details only read.
        .onTapGesture {
            showTips = false
            if detailGoal != nil { writing = true }
            else if detailPast != nil { return }
            else if editing { save() } else { flip() }
        }
        // Works over the scrolling text too.
        .gesture(SideSwipe(onSwipe: { writing = false; save(); flip() }))
        // The card turned back to the player: next time it opens on "set your goal".
        .onChange(of: MirrorUI.shared.flipped) {
            guard !MirrorUI.shared.flipped, inDetail else { return }
            writing = false
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                if !MirrorUI.shared.flipped { detailGoal = nil; detailPast = nil }
            }
        }
        .manageSubscriptionsSheet(isPresented: $manage)
        .accessibilityAction(named: "Show player", flip)
        // The song came round to its end: back to the goal.
        .onChange(of: model.loopsCompleted) {
            withAnimation(.easeInOut(duration: 0.3)) { MirrorUI.shared.backPage = .goal }
        }
        .onChange(of: MirrorUI.shared.goalFocusRequests) {
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                editing = true
            }
        }
        // A new example goal every 2 seconds, while the field is empty.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                withAnimation(.easeInOut(duration: 0.4)) { example += 1 }
            }
        }
    }

    /// Top left: from the goal to the lyrics, and back.
    private var pageButton: some View {
        Button {
            save()
            showTips = false
            withAnimation(.easeInOut(duration: 0.3)) { MirrorUI.shared.backPage = page == .goal ? .lyrics : .goal }
        } label: {
            Image(systemName: page == .goal ? "quote.bubble" : "target")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(page == .goal ? "Hear the lyrics" : "Set your goal")
    }

    // MARK: A goal's details

    /// Top left, on a goal's details: back to the goals.
    private var detailBackButton: some View {
        Button { closeDetail() } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Back to your goals")
    }

    /// A current goal's page: the first time the keyboard comes up to write; after that the
    /// details are shown, and a tap on the card brings the keyboard back.
    private func openDetail(_ g: String) {
        save()
        showTips = false
        detailDraft = model.goalDetails[g] ?? ""
        withAnimation(.easeInOut(duration: 0.3)) { detailPast = nil; detailGoal = g }
        if detailDraft.isEmpty {
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                if detailGoal == g { writing = true }
            }
        }
    }

    /// A completed goal's page: to read, never to change.
    private func openPast(_ g: PlayerModel.PastGoal) {
        save()
        showTips = false
        withAnimation(.easeInOut(duration: 0.3)) { detailGoal = nil; detailPast = g }
    }

    private func closeDetail() {
        writing = false
        withAnimation(.easeInOut(duration: 0.3)) { detailGoal = nil; detailPast = nil }
    }

    /// The goal on top, its details filling the rest of the card.
    @ViewBuilder private var detailPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(detailGoal ?? detailPast?.text ?? "")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(detailPast == nil ? Palette.ink : Palette.soft)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 5)
            if let past = detailPast {
                Label("Done \(past.date.formatted(date: .abbreviated, time: .shortened)). A completed goal can't be changed.",
                      systemImage: "checkmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.soft)
                    .padding(.horizontal, 5)
                ScrollView {
                    Text(past.details ?? "")
                        .font(.system(size: 17))
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.horizontal, 5)
                        .padding(.top, 8)
                }
            } else if let goal = detailGoal {
                TextEditor(text: $detailDraft)
                    .font(.system(size: 17))
                    .foregroundStyle(Palette.ink)
                    .scrollContentBackground(.hidden)
                    .focused($writing)
                    .scrollDismissesKeyboard(.interactively)
                    .overlay(alignment: .topLeading) {
                        if detailDraft.isEmpty {
                            Text("Write the details of this goal.")
                                .font(.system(size: 17))
                                .foregroundStyle(Palette.soft.opacity(0.7))
                                .padding(.horizontal, 5)
                                .padding(.top, 8)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .onChange(of: detailDraft) {
                        if detailDraft.count > PlayerModel.detailLimit {
                            detailDraft = String(detailDraft.prefix(PlayerModel.detailLimit))
                        }
                        model.setDetails(detailDraft, for: goal)
                    }
                    .accessibilityLabel("Details of your goal")
                    .toolbar {
                        // The key above the keyboard that puts it away, once the details are written.
                        ToolbarItemGroup(placement: .keyboard) {
                            Spacer()
                            Button { writing = false } label: {
                                Image(systemName: "keyboard.chevron.compact.down")
                            }
                            .buttonStyle(.automatic)
                            .accessibilityLabel("Hide keyboard")
                        }
                    }
                Text("\(detailDraft.count)/\(PlayerModel.detailLimit)")
                    .monospacedDigit()
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.soft)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 5)
                    .accessibilityLabel("\(detailDraft.count) of \(PlayerModel.detailLimit) characters")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.bottom, max(0, detailBottom - keyboardTop + 8))
        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .global).maxY }) { detailBottom = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            withAnimation(.easeOut(duration: 0.25)) { keyboardTop = end.minY }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.25)) { keyboardTop = .infinity }
        }
    }

    static let examples = [
        "Finish the first chapter of my book", "Run 5 km without stopping", "Clear my inbox to zero",
        "Learn the first song on guitar", "Write the cover letter for my dream job",
        "Study chapter 4 for Friday's exam", "Fix the bug I've been avoiding",
        "Plan next week in one sitting", "Paint the first layer of the canvas", "Read 50 pages tonight",
    ]

    /// The goal, 100 characters at most. Done saves it and puts the song on loop.
    private var goalField: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("", text: $draft, axis: .vertical)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1...4)
                .submitLabel(.done)
                .focused($editing)
                .padding(14)
                .background(alignment: .topLeading) {
                    if draft.isEmpty && !full {
                        let ex = Self.examples[example % Self.examples.count]
                        Text(ex)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Palette.soft.opacity(0.7))
                            .padding(14)
                            .id(ex)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                            .accessibilityHidden(true)
                    }
                }
                .background(Palette.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .onChange(of: draft) {
                    // A return ends the goal (the field grows over lines, but a goal is one line).
                    if draft.contains("\n") { draft = draft.replacingOccurrences(of: "\n", with: ""); submit(); return }
                    if draft.count > PlayerModel.goalLimit { draft = String(draft.prefix(PlayerModel.goalLimit)) }
                }
                .accessibilityLabel("New goal")
                .disabled(full)
                .opacity(full ? 0 : 1)
                .overlay(alignment: .leading) {
                    if full {
                        // Both places taken: a tap shakes the field, edged in red, instead of
                        // turning the card.
                        (Text("Complete ") + Text("your").italic() + Text(" goal"))
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Palette.soft)
                            .padding(14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .background(Palette.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.red.opacity(refusing ? 1 : 0), lineWidth: 2))
                            .contentShape(Rectangle())
                            .onTapGesture { refuse() }
                            .accessibilityLabel("Complete your goal. Two goals are set; mark one done to add another.")
                            .accessibilityAddTraits(.isButton)
                    }
                }
                .modifier(Shake(shakes: shakes))
            HStack {
                Text(model.goals.isEmpty ? "Setting a goal puts this song on loop."
                     : (model.loop ? (model.goals.count == 1 ? "Goal set. This song is on loop until it's done." : "Two goals set. This song is on loop until they're done.")
                        : "Goal set. Turn loop on to keep the music going."))
                Spacer()
                if !full { Text("\(draft.count)/\(PlayerModel.goalLimit)").monospacedDigit() }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.soft)
        }
    }

    /// Feel as a Pomodoro for any goal, in three steps.
    private var steps: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Feel, a Pomodoro for any goal")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Palette.ink)
            step(1, "Set your music.", "Pick the one song that carries you.")
            step(2, "Set your goal.", "Write it above. Feel puts the song on loop.")
            step(3, "Don't stop the loop.", "Keep the music playing until the goal is done. Then set the next one.")
        }
    }

    private func step(_ n: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Palette.onInk)
                .frame(width: 22, height: 22)
                .background(Palette.ink, in: Circle())
            (Text(title).bold() + Text(" ") + Text(detail).foregroundColor(Palette.soft))
                .font(.system(size: 15))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Both goal places are taken: the field rests until one is done.
    private var full: Bool { model.goals.count >= PlayerModel.maxGoals }
    @State private var shakes: CGFloat = 0
    @State private var refusing = false

    /// Half a second of hard shaking with a red edge, and a buzz.
    private func refuse() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        refusing = true
        withAnimation(.linear(duration: 0.5)) { shakes += 1 }
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            withAnimation(.easeOut(duration: 0.2)) { refusing = false }
        }
    }

    /// What is typed becomes a goal card, and the field is free again.
    private func save() {
        editing = false
        if model.addGoal(draft) { draft = "" }
    }

    /// Enter on the keyboard: the goal is set and the keyboard goes down; the song starts only if
    /// it is not already playing (never from the beginning again). The card stays on the goal;
    /// a tip at the lyrics symbol says where the song's words are.
    private func submit() {
        let added = !draft.trimmingCharacters(in: .whitespaces).isEmpty
        save()
        guard added, !model.goals.isEmpty else { return }
        if !model.isPlaying && model.duration > 0 { model.togglePlay() }
        // The first goal is the moment a 9 PM reminder makes sense: Feel asks (its own card first).
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            await Reminder.schedule(ask: true)
        }
        Task {
            try? await Task.sleep(for: .seconds(7))
            withAnimation(.easeOut(duration: 0.3)) { showTips = false }
        }
    }

    /// A small note under the top left symbol: the song's words are behind it.
    private var tips: some View {
        Tip(text: "Tap to enter")
        .padding(.top, Space.insideCard + 40)
        .padding(.leading, Space.insideCard - 4)
        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .topLeading)))
        .allowsHitTesting(false)
    }

    /// The goal being worked on, in its own card with the beat border running round it; the done
    /// button on the right moves it to the past goals.
    @ViewBuilder private var currentGoal: some View {
        if !model.goals.isEmpty {
            VStack(spacing: 10) {
                ForEach(model.goals, id: \.self) { g in goalCard(g) }
            }
        }
    }

    private func goalCard(_ g: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(g)
                .font(.system(size: 15))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                // The goal's page: its details. A page with lines once something is written.
                Button { openDetail(g) } label: {
                    Image(systemName: model.goalDetails[g] == nil ? "doc" : "doc.text")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(model.goalDetails[g] == nil ? "Write details for goal: \(g)" : "Details of goal: \(g)")
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { model.completeGoal(g) }
                } label: {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Mark goal as done: \(g)")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(Palette.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        // The border moves with the song: it dims away over 2 seconds once the song is paused,
        // and comes back with it.
        .overlay {
            BeatRingLine(start: nil, lap: model.ringLap, color: Palette.ink, radius: 16, comet: true)
                .opacity(model.isPlaying ? 1 : 0)
                .animation(model.isPlaying ? .easeOut(duration: 0.3) : .easeOut(duration: 2), value: model.isPlaying)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// Goals set before the current one, newest first; each can be removed.
    @ViewBuilder private var pastGoals: some View {
        if !model.pastGoals.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Past goals")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Palette.ink)
                ForEach(model.pastGoals) { g in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                if g.done == true {
                                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                                        .accessibilityLabel("Done")
                                }
                                Text(g.text)
                                    .font(.system(size: 15))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .foregroundStyle(Palette.soft)
                            Text(g.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.soft.opacity(0.7))
                        }
                        Spacer(minLength: 0)
                        if let d = g.details, !d.isEmpty {
                            // The details written while the goal was current: to read only.
                            Button { openPast(g) } label: {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(Palette.soft)
                                    .frame(width: 32, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Read the details of past goal: \(g.text)")
                        }
                        Button {
                            withAnimation(.easeInOut(duration: 0.25)) { model.removePastGoal(g) }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(Palette.soft.opacity(0.6))
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove past goal: \(g.text)")
                    }
                }
            }
        }
    }
}

/// Side to side, six times in one go, fading out: a refusal.
private struct Shake: GeometryEffect {
    var shakes: CGFloat
    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let t = shakes - shakes.rounded(.down)
        let x = 11 * (1 - t) * sin(t * .pi * 12)
        return ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

/// A small dark note with an arrow pointing up at what it is about.
private struct Tip: View {
    var text: LocalizedStringKey
    var arrow = true
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if arrow {
                Triangle().fill(Palette.ink).frame(width: 14, height: 7).padding(.leading, 14)
            }
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.onInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Palette.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }
}

private struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Holds Feel's hidden MPVolumeView in the window, so the Volume line can set the iPhone's volume.
private struct VolumeHost: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        v.addSubview(SystemVolume.shared.view)
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// What the iPhone's screen shows that the player does not know: which side of the card is up,
/// and whether the frequency grid is open. Feel TV copies these too.
@MainActor
@Observable
final class MirrorUI {
    static let shared = MirrorUI()
    var flipped = false
    var showFreq = false
    /// How far the note side is scrolled (0 top, 1 bottom, in steps of 0.01); Feel TV follows.
    var noteScroll: Double = 0
    /// Goes up when the Apple TV remote asks to turn the card over.
    var flipRequests = 0
    /// Which page the back of the card shows: the goal, or the song's lyrics (its note).
    enum BackPage { case goal, lyrics }
    var backPage: BackPage = .goal
    /// Goes up when a link (feel://goal) asks Feel to show the goal and start typing.
    var goalFocusRequests = 0
    /// The song's film is open (the screen was pulled down); Feel TV shows it too.
    var filmOpen = false
}

/// Sends the screen to Feel TV whenever it changes: the song, play state, lights, side of the
/// card, lit words, loop and volume. The position goes at least once a second while playing;
/// the TV counts on in between.
private struct MirrorSender: ViewModifier {
    var model: PlayerModel

    static func state(_ model: PlayerModel, exact: Bool) -> MirrorState {
        MirrorState(track: model.trackName, isPlaying: model.isPlaying,
                    position: exact ? model.current : model.current.rounded(.down),
                    duration: model.duration, loop: model.loop, lit: model.lit, volume: model.volume,
                    flipped: MirrorUI.shared.flipped, litWords: model.litWords,
                    showFreq: MirrorUI.shared.showFreq, soundOnTV: FeelTVLink.shared.soundOnTV,
                    onAirPlay: AVAudioRouteCheck.isAirPlay, noteScroll: MirrorUI.shared.noteScroll,
                    masks: model.masks, film: MirrorUI.shared.filmOpen && model.currentFilm != nil,
                    goals: model.goals, lap: model.loopsCompleted)
    }

    /// The film is open on the iPhone: Feel TV gets its own copy, to show it on the song's time.
    static func sendFilmIfOpen(_ model: PlayerModel) {
        guard MirrorUI.shared.filmOpen, let url = model.currentFilm else { return }
        FeelTVLink.shared.sendFilm(url, folder: model.vaultFolder)
    }

    /// What Feel TV's back side shows: the goal as its heading, then the note.
    static func tvNote(_ model: PlayerModel) -> String {
        model.goals.isEmpty ? model.backText : model.goals.map { "# \($0)" }.joined(separator: "\n") + "\n\n\(model.backText)"
    }

    static func sendAll(_ model: PlayerModel) {
        let link = FeelTVLink.shared
        link.send(TVMessage(kind: .note, text: Self.tvNote(model)))
        link.send(TVMessage(kind: .grid, grid: model.heatmap))
        link.send(TVMessage(kind: .mirror, mirror: state(model, exact: true)))
        sendFilmIfOpen(model)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: Self.state(model, exact: false)) {
                FeelTVLink.shared.send(TVMessage(kind: .mirror, mirror: Self.state(model, exact: true)))
            }
            .onChange(of: Self.tvNote(model)) { FeelTVLink.shared.send(TVMessage(kind: .note, text: Self.tvNote(model))) }
            .onChange(of: model.heatmap) { FeelTVLink.shared.send(TVMessage(kind: .grid, grid: model.heatmap)) }
            .onChange(of: MirrorUI.shared.filmOpen ? model.currentFilm : nil) { Self.sendFilmIfOpen(model) }
            .onAppear {
                FeelTVLink.shared.onMirrorStart = { [model] in Self.sendAll(model) }
                FeelTVLink.shared.onHeartbeat = { [model] in
                    FeelTVLink.shared.send(TVMessage(kind: .mirror, mirror: Self.state(model, exact: true)))
                }
            }
    }
}
