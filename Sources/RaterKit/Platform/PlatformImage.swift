//
//  PlatformImage.swift
//  RaterKit
//
//  The one image type the package works with: UIImage on iOS, NSImage on the
//  Mac. Everything that decodes, resizes, encodes or displays an image goes
//  through here, so the rest of the package doesn't branch on platform.
//

import SwiftUI

#if canImport(UIKit)
import UIKit

public typealias PlatformImage = UIImage

extension UIImage {
    /// JPEG bytes, or nil if the image can't be encoded.
    func rater_jpegData(quality: CGFloat) -> Data? {
        jpegData(compressionQuality: quality)
    }

    /// Decoded ahead of drawing, so scrolling a thread doesn't decode on the main thread.
    func rater_preparedForDisplay() -> UIImage {
        preparingForDisplay() ?? self
    }

    /// Scales proportionally by the long edge. Images already small enough are returned
    /// untouched, avoiding a pointless redraw and the quality loss that comes with it.
    func rater_resized(maxDimension: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return self }

        let scale = maxDimension / longest
        let target = CGSize(width: (size.width * scale).rounded(),
                            height: (size.height * scale).rounded())

        let format = UIGraphicsImageRendererFormat.default()
        // Screenshots don't need @3x; rendering at 1x cuts the pixel count ninefold.
        format.scale = 1
        format.opaque = true

        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

extension Image {
    init(platformImage: UIImage) {
        self.init(uiImage: platformImage)
    }
}

#elseif canImport(AppKit)
import AppKit

public typealias PlatformImage = NSImage

extension NSImage {
    /// The image's pixels, at their own size rather than its point size: a Retina
    /// screenshot is twice as wide in pixels as in points.
    private var rater_cgImage: CGImage? {
        cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    func rater_jpegData(quality: CGFloat) -> Data? {
        guard let cgImage = rater_cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }

    func rater_preparedForDisplay() -> NSImage {
        self
    }

    func rater_resized(maxDimension: CGFloat) -> NSImage {
        guard let cgImage = rater_cgImage else { return self }
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let longest = max(width, height)
        guard longest > maxDimension, longest > 0 else { return self }

        let scale = maxDimension / longest
        let target = CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
        guard let context = CGContext(
            data: nil,
            width: Int(target.width),
            height: Int(target.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return self }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(origin: .zero, size: target))
        guard let scaled = context.makeImage() else { return self }
        return NSImage(cgImage: scaled, size: target)
    }
}

extension Image {
    init(platformImage: NSImage) {
        self.init(nsImage: platformImage)
    }
}
#endif
