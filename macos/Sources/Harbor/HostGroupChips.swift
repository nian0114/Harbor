import AppKit

/// A wrapping chip row; long group names truncate within the available width.
final class HostGroupChips: NSView {
    override var isFlipped: Bool { true }

    static func frames(width: CGFloat, widths: [CGFloat]) -> [NSRect] {
        let available = max(0, width)
        var x: CGFloat = 0, y: CGFloat = 0
        return widths.map { natural in
            let w = min(max(0, natural), available)
            if x > 0, x + w > available { x = 0; y += 33 }
            let rect = NSRect(x: x, y: y, width: w, height: 26)
            x += w + 7
            return rect
        }
    }

    private var widths: [CGFloat] {
        subviews.map { (($0 as? NSButton)?.attributedTitle.size().width ?? 0) + 24 }
    }
    func height(for width: CGFloat) -> CGFloat {
        Self.frames(width: width, widths: widths).last?.maxY ?? 26
    }
    override func layout() {
        super.layout()
        for (view, frame) in zip(subviews, Self.frames(width: bounds.width, widths: widths)) {
            view.frame = frame
        }
    }
}
