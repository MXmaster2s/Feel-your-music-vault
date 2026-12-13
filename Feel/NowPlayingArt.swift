import AVFoundation
import UIKit

/// Feel's picture for iOS's Now Playing: the Lock Screen, Control Center, and the full-screen
/// Now Playing screen an Apple TV shows when the song is moved to it. A black record with the
/// song's name on a white label, as a still and as a looping video of the record turning.
enum NowPlayingArt {
    /// The song's name as shown: no file extension, dashes and underscores as spaces.
    static func title(for trackName: String) -> String {
        (trackName as NSString).deletingPathExtension
            .replacingOccurrences(of: "_", with: " ")
    }

    static func still(title: String, side: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { r in
            draw(in: r.cgContext, side: side, title: title, angle: 0)
        }
    }

    /// The record on black, turned by `angle` radians. Draws with UIKit text, so the context must
    /// be UIKit-oriented (origin top left).
    static func draw(in ctx: CGContext, side s: CGFloat, title: String, angle: CGFloat) {
        ctx.setFillColor(UIColor.black.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))
        let c = CGPoint(x: s / 2, y: s / 2)
        let r = s * 0.46

        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: angle)

        // Record body and grooves.
        ctx.setFillColor(UIColor(white: 0.06, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        ctx.setLineWidth(max(1, s * 0.0016))
        var g = r * 0.42
        while g < r * 0.985 {
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.10).cgColor)
            ctx.strokeEllipse(in: CGRect(x: -g, y: -g, width: g * 2, height: g * 2))
            g += r * 0.028
        }
        // A soft sheen across the grooves, so the turning reads.
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        ctx.clip()
        let sheen = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [UIColor(white: 1, alpha: 0).cgColor, UIColor(white: 1, alpha: 0.07).cgColor,
                                        UIColor(white: 1, alpha: 0).cgColor] as CFArray,
                               locations: [0.35, 0.5, 0.65])!
        ctx.drawLinearGradient(sheen, start: CGPoint(x: -r, y: -r), end: CGPoint(x: r, y: r), options: [])
        ctx.restoreGState()

        // White label with the song's name and "Feel".
        let l = r * 0.38
        ctx.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: -l, y: -l, width: l * 2, height: l * 2))

        UIGraphicsPushContext(ctx)
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byWordWrapping
        var size = l * 0.30
        let box = CGSize(width: l * 1.45, height: l * 0.95)
        var text = NSAttributedString()
        repeat {
            text = NSAttributedString(string: title, attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: .bold),
                .foregroundColor: UIColor.black,
                .paragraphStyle: para,
            ])
            size *= 0.92
        } while text.boundingRect(with: CGSize(width: box.width, height: .greatestFiniteMagnitude),
                                  options: [.usesLineFragmentOrigin], context: nil).height > box.height && size > l * 0.08
        let h = min(text.boundingRect(with: CGSize(width: box.width, height: .greatestFiniteMagnitude),
                                      options: [.usesLineFragmentOrigin], context: nil).height, box.height)
        text.draw(with: CGRect(x: -box.width / 2, y: -h / 2 - l * 0.10, width: box.width, height: h),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        let feel = NSAttributedString(string: "Feel", attributes: [
            .font: boldItalic(l * 0.17),
            .foregroundColor: UIColor(white: 0.35, alpha: 1),
            .paragraphStyle: para,
        ])
        feel.draw(with: CGRect(x: -l, y: h / 2 - l * 0.02, width: l * 2, height: l * 0.3),
                  options: [.usesLineFragmentOrigin], context: nil)
        UIGraphicsPopContext()

        ctx.restoreGState()
    }

    // MARK: Turning record (animated artwork)

    private static let side = 720
    private static let fps: Int32 = 30
    /// One full turn, so the video loops without a seam.
    private static let frames = 96

    /// Feel's cached video of the record turning for this song, made on first request.
    static func video(title: String, done: @escaping @Sendable (URL?) -> Void) {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("now-playing-art", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = title.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined()
        let url = dir.appendingPathComponent("v1-\(name.prefix(80)).mp4")
        if FileManager.default.fileExists(atPath: url.path) { done(url); return }
        DispatchQueue.global(qos: .utility).async {
            done(write(title: title, to: url) ? url : nil)
        }
    }

    private static func write(title: String, to url: URL) -> Bool {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
        guard let writer = try? AVAssetWriter(outputURL: tmp, fileType: .mp4) else { return false }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: side,
            AVVideoHeightKey: side,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: side,
            kCVPixelBufferHeightKey as String: side,
        ])
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        let s = CGFloat(side)
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
            guard let pool = adaptor.pixelBufferPool else { return false }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let buf = pb else { return false }
            CVPixelBufferLockBaseAddress(buf, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buf), width: side, height: side,
                                   bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buf),
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                // UIKit orientation: origin top left.
                ctx.translateBy(x: 0, y: s)
                ctx.scaleBy(x: 1, y: -1)
                draw(in: ctx, side: s, title: title, angle: CGFloat(i) / CGFloat(frames) * 2 * .pi)
            }
            CVPixelBufferUnlockBaseAddress(buf, [])
            adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
        }
        input.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: fps))
        writer.finishWriting { sem.signal() }
        sem.wait()
        guard writer.status == .completed else { try? FileManager.default.removeItem(at: tmp); return false }
        try? FileManager.default.removeItem(at: url)
        return (try? FileManager.default.moveItem(at: tmp, to: url)) != nil
    }
}

private func boldItalic(_ size: CGFloat) -> UIFont {
    let bold = UIFont.systemFont(ofSize: size, weight: .bold)
    guard let d = bold.fontDescriptor.withSymbolicTraits([.traitBold, .traitItalic]) else { return bold }
    return UIFont(descriptor: d, size: size)
}
