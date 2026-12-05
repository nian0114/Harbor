import AppKit
import HarborKit

/// Draw the vector representation in its destination context. NSImage's
/// intermediate bitmap can lose subpixel dots at odd sizes/half-point origins.
private final class LiveIconImage: NSImage {
    override func draw(in rect: NSRect, from source: NSRect, operation: NSCompositingOperation,
                       fraction: CGFloat, respectFlipped: Bool, hints: [NSImageRep.HintKey: Any]?) {
        guard let representation = representations.first else { return }
        if (source.isEmpty || source == NSRect(origin: .zero, size: size)), operation == .sourceOver, fraction == 1,
           let custom = representation as? NSCustomImageRep, let draw = custom.drawingHandler,
           let graphics = NSGraphicsContext.current {
            graphics.cgContext.saveGState()
            defer { graphics.cgContext.restoreGState() }
            graphics.cgContext.clip(to: rect)
            if respectFlipped && graphics.isFlipped {
                graphics.cgContext.translateBy(x: 0, y: rect.minY + rect.maxY)
                graphics.cgContext.scaleBy(x: 1, y: -1)
            }
            _ = draw(rect)
            return
        }
        representation.draw(in: rect, from: source.isEmpty ? NSRect(origin: .zero, size: size) : source,
                            operation: operation, fraction: fraction, respectFlipped: respectFlipped, hints: hints)
    }
}

/// Lazy rendering keeps dynamic tints responsive to the effective appearance.
func hbIcon(_ name: String, size: CGFloat, tint: NSColor, strokeWidth: CGFloat = IconMetrics.strokeWidth) -> NSImage {
    let image = LiveIconImage(size: NSSize(width: size, height: size))
    let representation = NSCustomImageRep(size: image.size, flipped: false) { rect in
        guard let context = NSGraphicsContext.current?.cgContext else { return false }
        context.saveGState()
        defer { context.restoreGState() }
        tint.set()
        if name == "local" {
            let attributes = hbMonoIconAttributes(tint: tint, size: min(12, size * 0.75))
            let text = ">_" as NSString
            let measured = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: rect.midX-measured.width/2, y: rect.midY-measured.height/2), withAttributes: attributes)
            return true
        }
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: rect.width / IconMetrics.viewBox, y: -rect.height / IconMetrics.viewBox)
        Icons.icon(name).draw(in: context,strokeWidth:strokeWidth)
        return true
    }
    image.addRepresentation(representation)
    image.cacheMode = .never
    return image
}

/// Inline currentColor follows the same inherited presentation as its label,
/// including explicit ancestor scopes and the root foreground transition.
func hbInheritedIcon(_ name: String, size: CGFloat, in view: NSView) -> NSImage {
    Theme.observeInheritedTextDrawing(in: view)
    let tint = NSColor(name: nil, dynamicProvider: { [weak view] _ in
        guard let view else { return Theme.text.color }
        return Theme.inheritedTextColor(in: view)
    })
    return hbIcon(name, size: size, tint: tint)
}

func hbMonoIconAttributes(tint: NSColor, size: CGFloat = 12) -> [NSAttributedString.Key: Any] {
    [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .semibold),
     .foregroundColor: tint, .kern: -0.5]
}
