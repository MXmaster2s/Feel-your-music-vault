import MediaPlayer
import UIKit
import UniformTypeIdentifiers

/// Apple's Files picker, opened with UIKit only once nothing else on screen is still opening or
/// closing (a menu, a sheet), and opened again if iOS dropped it. SwiftUI's picker could be
/// dropped that way, so "Open another folder" sometimes needed several taps.
@MainActor
enum FilePicker {
    private static var keep: Delegate?

    static func present(folder: Bool, start: URL?, pick: @escaping (URL) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: folder ? [.folder] : [.mp3, .wav])
        picker.allowsMultipleSelection = false
        picker.directoryURL = start
        let delegate = Delegate(pick: pick)
        keep = delegate
        picker.delegate = delegate
        attempt(picker, tries: 0)
    }

    /// Runs `action` once nothing on screen is opening or closing (so a sheet asked for right
    /// after the Files picker closes is not dropped).
    static func whenFree(_ action: @escaping () -> Void, tries: Int = 0) {
        guard let root = window?.rootViewController else { action(); return }
        var top = root
        while let next = top.presentedViewController { top = next }
        let busy = top.transitionCoordinator != nil || top.isBeingDismissed || top.isBeingPresented
        if busy && tries < 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { whenFree(action, tries: tries + 1) }
        } else {
            action()
        }
    }

    /// A sheet, a picker or an alert is on screen.
    static var somethingOnScreen: Bool { window?.rootViewController?.presentedViewController != nil }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }
    }

    private static func attempt(_ picker: UIViewController, tries: Int) {
        guard tries < 25, picker.presentingViewController == nil, let root = window?.rootViewController else { return }
        var top = root
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let busy = top.transitionCoordinator != nil || top.isBeingDismissed || top.presentedViewController != nil
        if !busy { top.present(picker, animated: true) }
        // Check it really appeared; if not, try again shortly.
        DispatchQueue.main.asyncAfter(deadline: .now() + (busy ? 0.15 : 0.6)) {
            if picker.presentingViewController == nil { attempt(picker, tries: tries + 1) }
        }
    }

    private final class Delegate: NSObject, UIDocumentPickerDelegate {
        let pick: (URL) -> Void
        init(pick: @escaping (URL) -> Void) { self.pick = pick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { MainActor.assumeIsolated { pick(url) } }
        }
    }
}

/// The iPhone's own volume, which is the volume of whatever Feel plays on: the speaker,
/// headphones, or an AirPlay device (an Apple TV, a HomePod). iOS sets it only through
/// MPVolumeView, so a hidden one is kept in the window and its slider is moved.
@MainActor
final class SystemVolume {
    static let shared = SystemVolume()
    let view: MPVolumeView = {
        let v = MPVolumeView(frame: CGRect(x: -200, y: -200, width: 120, height: 40))
        v.alpha = 0.0001
        v.isUserInteractionEnabled = false
        return v
    }()

    private var slider: UISlider? { Self.find(in: view) }

    func set(_ value: Float) {
        guard let s = slider, abs(s.value - value) > 0.004 else { return }
        s.value = value
        s.sendActions(for: .valueChanged)
    }

    private static func find(in v: UIView) -> UISlider? {
        for sub in v.subviews {
            if let s = sub as? UISlider { return s }
            if let s = find(in: sub) { return s }
        }
        return nil
    }
}
