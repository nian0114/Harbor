import AppKit

/// A wrapping chip row; long group names truncate within the available width.
final class HostGroupChips: NSView {
    override var isFlipped: Bool { true }

    static func frames(width: CGFloat, widths: [CGFloat], rowHeight: CGFloat=29) -> [NSRect] {
        let available = max(0, width)
        var x: CGFloat = 0, y: CGFloat = 0
        return widths.map { natural in
            let w = min(max(0, natural), available)
            if x > 0, x + w > available { x = 0; y += rowHeight+7 }
            let rect = NSRect(x: x, y: y, width: w, height: rowHeight)
            x += w + 7
            return rect
        }
    }

    private var widths: [CGFloat] {
        // CSS padding is inside the two one-point borders, including when
        // these natural widths decide which chip wraps onto the next row.
        subviews.map { ceil(($0 as? NSButton)?.attributedTitle.size().width ?? 0) + 26 }
    }
    // CSS normal text occupies a 17pt line box at the default 12pt font.
    // Native glyphs can be only 15pt high; keep the line box plus 5pt padding
    // and 1pt border on each edge without enlarging the font itself.
    private var rowHeight: CGFloat {
        max(29, subviews.compactMap {
            ($0 as? NSButton).map { ceil($0.attributedTitle.size().height) + 12 }
        }.max() ?? 29)
    }
    func height(for width: CGFloat) -> CGFloat {
        Self.frames(width: width, widths: widths,rowHeight: rowHeight).last?.maxY ?? rowHeight
    }
    override func layout() {
        super.layout()
        for (view, frame) in zip(subviews, Self.frames(width: bounds.width, widths: widths,rowHeight: rowHeight)) {
            view.frame = frame
        }
    }
}
