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
        // AppKit's default cache inherits the current screen's backing scale.
        // Downsampling that cache changes glyph edges and translucent borders
        // when the same capture runs on a Retina display. Rasterize at the
        // requested destination resolution instead.
        guard !view.bounds.isEmpty, !frame.isEmpty,
              let rep = NSBitmapImageRep(bitmapDataPlanes:nil,
                pixelsWide:max(1,Int(ceil(frame.width))),
                pixelsHigh:max(1,Int(ceil(frame.height))),
                bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
                colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:32)?.retagging(with:.sRGB) else { return }
        rep.size = view.bounds.size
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
