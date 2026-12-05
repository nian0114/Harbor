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

/// The original tab remains a useful return target while its existing
/// framebuffer lives in the independent window. Never imply a new connection.
final class RdPopoutPlaceholder: NSView {
    let titleLabel = vWrappedLabel("",font:.systemFont(ofSize:15,weight:.bold),token:"text")
    let detailLabel = vWrappedLabel("",font:.systemFont(ofSize:12.5),token:"text3",lineHeight:20,alignment:.center)
    let returnButton = HBtn(L("返回窗口内显示"),style:.primary,icon:"shrink")
    init(onReturn:@escaping ()->Void) {
        super.init(frame:.zero)
        wantsLayer=true;layer?.hbBg="rdBg"
        setAccessibilityIdentifier("rd-popout-placeholder")
        let tile=NSView();tile.wantsLayer=true;tile.layer?.cornerRadius=14
        tile.layer?.backgroundColor=Theme.RGBA(0x1a2338).color.cgColor
        tile.layer?.borderWidth=1;tile.layer?.hbBorder="line"
        // The later .e-ico .ic rule overrides both .lg and the tile's color.
        let icon=NSImageView(image:hbIcon("monitor",size:24,tint:Theme.dyn("text2")))
        icon.frame=NSRect(x:17,y:17,width:24,height:24);tile.addSubview(icon)
        let stack=VFlippedStack();stack.orientation = .vertical;stack.alignment = .centerX;stack.spacing=8
        stack.edgeInsets=NSEdgeInsets(top:0,left:0,bottom:60,right:0)
        titleLabel.alignment = .center;titleLabel.hbText=nil;titleLabel.textColor=Theme.RGBA(0xe8eefc).color
        detailLabel.hbText=nil;detailLabel.textColor=Theme.RGBA(0x8b96ad).color
        titleLabel.setAccessibilityIdentifier("rd-popout-title");detailLabel.setAccessibilityIdentifier("rd-popout-detail")
        returnButton.iconSizeOverride=13
        returnButton.setAccessibilityIdentifier("rd-return-to-tab");returnButton.onTap=onReturn
        for view in [tile,titleLabel,detailLabel,returnButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints=false;stack.addArrangedSubview(view)
        }
        stack.setCustomSpacing(16,after:tile);stack.setCustomSpacing(16,after:detailLabel)
        stack.translatesAutoresizingMaskIntoConstraints=false;addSubview(stack)
        let preferred=detailLabel.widthAnchor.constraint(equalToConstant:380);preferred.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo:centerXAnchor),stack.centerYAnchor.constraint(equalTo:centerYAnchor),
            stack.widthAnchor.constraint(equalTo:widthAnchor,constant:-36),
            tile.widthAnchor.constraint(equalToConstant:58),tile.heightAnchor.constraint(equalToConstant:58),
            titleLabel.widthAnchor.constraint(equalTo:stack.widthAnchor),
            detailLabel.widthAnchor.constraint(lessThanOrEqualTo:stack.widthAnchor),
            detailLabel.widthAnchor.constraint(lessThanOrEqualToConstant:380),preferred,
            returnButton.widthAnchor.constraint(equalToConstant:returnButton.intrinsicContentSize.width+28),
            returnButton.heightAnchor.constraint(equalToConstant:32),
        ])
    }
    required init?(coder:NSCoder) { nil }
    func update(host:String,resolution:String,depth:Int) {
        let heading=String(format:L("%@ 已跳出全屏显示"),host)
        let title=NSMutableAttributedString(attributedString:vSystemText(heading,font:.systemFont(ofSize:15,weight:.bold),
            fallbackFont:NSFont(name:"PingFangSC-Semibold",size:15) ?? .systemFont(ofSize:15,weight:.bold)))
        let headingParagraph=(title.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        headingParagraph.alignment = .center
        title.addAttribute(.paragraphStyle,value:headingParagraph,range:NSRange(location:0,length:title.length))
        titleLabel.attributedStringValue=title
        let detail=String(format:L("当前会话正在独立全屏窗口中运行（%@ · 请求 %d-bit）"),resolution,depth)
        detailLabel.attributedStringValue=vSystemText(detail,font:.systemFont(ofSize:12.5),
            fallbackFont:NSFont(name:"PingFangSC-Regular",size:12.5) ?? .systemFont(ofSize:12.5),lineHeight:20)
        // Retain the centered paragraph when assigning fresh attributed text.
        let text=NSMutableAttributedString(attributedString:detailLabel.attributedStringValue)
        let paragraph=NSMutableParagraphStyle();paragraph.alignment = .center
        paragraph.minimumLineHeight=20;paragraph.maximumLineHeight=20
        text.addAttribute(.paragraphStyle,value:paragraph,range:NSRange(location:0,length:text.length))
        detailLabel.attributedStringValue=text
        titleLabel.usesGrayscaleText=true;detailLabel.usesGrayscaleText=true
    }
}
