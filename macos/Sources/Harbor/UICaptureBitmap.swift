#if DEBUG
import AppKit

/// Use named sRGB cache/destination spaces and Core Graphics image drawing
/// to avoid a Generic RGB intermediate clipping saturated source colors.
final class UICaptureBitmap {
    private let context: CGContext
    init?(width: Int, height: Int) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        self.context = context
        context.interpolationQuality = .high
    }
    func paint(_ view: NSView, in frame: NSRect) {
        view.layoutSubtreeIfNeeded()
        // Select the cache's space before rendering any samples. A default
        // Generic RGB cache can clip saturated sRGB colors before composition.
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)?.retagging(with: .sRGB) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let image = rep.cgImage else { return }
        context.draw(image, in: frame)
    }
    var png: Data? {
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
#endif
