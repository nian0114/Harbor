import AppKit
import HarborKit

/// Lazy rendering keeps dynamic tints responsive to the effective appearance.
func hbIcon(_ name: String, size: CGFloat, tint: NSColor) -> NSImage {
    NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        context.saveGState()
        defer { context.restoreGState() }
        tint.set()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: rect.width / IconMetrics.viewBox, y: -rect.height / IconMetrics.viewBox)
        Icons.icon(name).draw(in: context)
        return true
    }
}
