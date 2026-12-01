import AppKit
import HarborKit

/// Local chrome stays outside the framebuffer and never intercepts remote input.
final class RdStatusBadge: NSView {
    let label = NSTextField(labelWithString: "")
    private let material = NSVisualEffectView(), tint = NSView()
    override init(frame:NSRect) {
        super.init(frame:frame); wantsLayer = true
        setAccessibilityIdentifier("rd-status-badge")
        layer?.cornerRadius = 15; layer?.masksToBounds = true
        layer?.borderWidth = 1; layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        material.material = .hudWindow; material.blendingMode = .withinWindow; material.state = .active
        tint.wantsLayer = true; tint.layer?.backgroundColor = Theme.RGBA(0x0a0f1e,0.64).color.cgColor
        label.font = .systemFont(ofSize:11); label.textColor = Theme.RGBA(0xdbe6fa).color
        label.lineBreakMode = .byTruncatingTail
        [material,tint,label].forEach { addSubview($0) }
    }
    required init?(coder:NSCoder) { nil }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    func fit(in available:NSRect, text:String) {
        label.stringValue = text; label.toolTip = text
        let height = ceil(label.intrinsicContentSize.height)+10
        let width = min(max(0,available.width-24),ceil(label.intrinsicContentSize.width)+22)
        frame = NSRect(x:available.maxX-12-width,y:available.maxY-10-height,width:width,height:height)
        needsLayout = true
    }
    override func layout() {
        super.layout(); material.frame = bounds; tint.frame = bounds
        layer?.cornerRadius = bounds.height/2
        layoutSingleLineField(label,in:bounds.insetBy(dx:11,dy:5))
    }
}

/// Retain the same controls when popping out. Long toolbars scroll, rather than
/// compressing actions or rebuilding the connection to fit a new window.
final class RdFloatingToolbar: NSView {
    let scroll = NSScrollView()
    private let material = NSVisualEffectView(), tint = NSView()
    private weak var content: NSView?
    init(content:NSView) {
        self.content = content
        super.init(frame:.zero); wantsLayer = true
        setAccessibilityIdentifier("rd-floating-toolbar")
        layer?.cornerRadius = 12; layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowBlurRadius = 16; shadow.shadowOffset = NSSize(width:0,height:-12); self.shadow = shadow
        material.material = .hudWindow; material.blendingMode = .withinWindow; material.state = .active
        material.wantsLayer = true; material.layer?.cornerRadius = 12; material.layer?.masksToBounds = true
        tint.wantsLayer = true; tint.layer?.cornerRadius = 12; tint.layer?.backgroundColor = Theme.RGBA(0x0d1426,0.86).color.cgColor
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        content.translatesAutoresizingMaskIntoConstraints = true; scroll.documentView = content
        [material,tint,scroll].forEach { addSubview($0) }
    }
    required init?(coder:NSCoder) { nil }
    func fit(in available:NSRect, preferredWidth:CGFloat, preferredHeight:CGFloat = 40) {
        let natural = max(1,ceil(preferredWidth)), width = min(natural+2,max(0,available.width-24))
        let height = max(1,preferredHeight)+2
        frame = NSRect(x:available.midX-width/2,y:available.maxY-10-height,width:width,height:height)
        content?.frame = NSRect(x:0,y:0,width:natural,height:height-2)
        needsLayout = true; layoutSubtreeIfNeeded()
        var origin = scroll.contentView.bounds.origin
        origin.x = min(max(0,origin.x),max(0,natural-scroll.contentSize.width)); origin.y = 0
        scroll.contentView.scroll(to:origin); scroll.reflectScrolledClipView(scroll.contentView)
    }
    func detachContent() { scroll.documentView = nil; content = nil; removeFromSuperview() }
    override func layout() {
        super.layout(); material.frame = bounds; tint.frame = bounds; scroll.frame = bounds.insetBy(dx:1,dy:1)
        layer?.shadowPath = CGPath(roundedRect:bounds,cornerWidth:12,cornerHeight:12,transform:nil)
    }
}
