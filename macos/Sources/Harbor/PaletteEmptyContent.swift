import AppKit
import HarborKit

/// The caption uses the same 12.5px normal text runs as other empty surfaces.
/// Its CSS padding surrounds the actual line box, not an AppKit cell height.
final class PaletteEmptyContent:NSView {
    let label=NotificationTextLabel(L("无匹配结果 — 试试主机名或「日志」"),role:.emptyTitle)
    override var isFlipped:Bool { true }
    override init(frame:NSRect) {
        super.init(frame:frame)
        label.alignment = .center
        label.setAccessibilityIdentifier("pal-empty")
        addSubview(label)
    }
    convenience init() { self.init(frame:.zero) }
    required init?(coder:NSCoder) { nil }
    func height(for width:CGFloat)->CGFloat {
        52+label.textLayout(width:max(1,width-52)).height
    }
    override func layout() {
        super.layout()
        let width=max(1,bounds.width-52)
        label.preferredMaxLayoutWidth=width
        label.frame=NSRect(x:26,y:26,width:width,height:label.textLayout(width:width).height)
    }
}
