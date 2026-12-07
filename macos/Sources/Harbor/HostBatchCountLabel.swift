import AppKit
import HarborKit

/// The count's20pt capsule is the layout box; native text-field side bearings
/// must not shift that box or leave its digits at the top of the capsule.
final class HostBatchCountLabel: NSTextField {
    private final class CenteredCell: NSTextFieldCell {
        override func drawingRect(forBounds bounds: NSRect) -> NSRect {
            var rect = super.drawingRect(forBounds: bounds)
            let height = min(bounds.height, ceil(NSLayoutManager().defaultLineHeight(for: font ?? .systemFont(ofSize: 11.5, weight: .bold))))
            rect.origin.y = bounds.midY-height/2
            rect.size.height = height
            return rect
        }
    }
    init(_ count: Int) {
        super.init(frame: .zero)
        let cell = CenteredCell(textCell: String(count))
        cell.isBordered = false; cell.drawsBackground = false
        cell.isEditable = false; cell.isSelectable = false
        self.cell = cell
        alignment = .center; font = .systemFont(ofSize: 11.5, weight: .bold)
        hbText = "onAccent"
        wantsLayer = true; layer?.hbBg = "blue"; layer?.cornerRadius = 10
        setAccessibilityIdentifier("hosts-batch-count")
    }
    required init?(coder: NSCoder) { nil }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
}
