import AppKit
import HarborKit

/// Match each file-table cell's padding without borrowing inter-column gaps.
final class SftpFileCell: ScopedToolTipView {
    static let rowHeight: CGFloat = 32 // 15pt native line + 8/8 padding + 1pt separator
    let ic = NSImageView()
    let l = InheritingTextField(labelWithString: "")
    let showsIcon: Bool
    override var isFlipped: Bool { true }
    init(icon: Bool = false) {
        showsIcon = icon
        super.init(frame: .zero)
        l.font = .systemFont(ofSize: 12.5)
        l.hbText = "inherit"
        l.lineBreakMode = .byTruncatingTail
        l.maximumNumberOfLines = 1
        if icon { addSubview(ic) }
        addSubview(l)
    }
    required init?(coder: NSCoder) { nil }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let height = max(0, bounds.height - 17)
        let leading: CGFloat = showsIcon ? 14 + 13 + 8 : 14
        if showsIcon { ic.frame = NSRect(x: 14, y: 8 + (height - 13) / 2, width: 13, height: 13) }
        // NSTextField's outer frame includes native optical insets. Position
        // its alignment rect so visible text follows the cell's CSS padding.
        l.frame = l.frame(forAlignmentRect: NSRect(x: leading, y: 8,
            width: max(0, bounds.width - leading - 14), height: height))
    }
}
