import AppKit
import HarborKit

/// Native text metrics plus the prototype's explicit padding. Callers outside
/// Hosts keep their existing layout until their own page is calibrated.
extension HBtn {
    var paddedContentSize: NSSize {
        let text=titleText.isEmpty ? NSSize.zero : (titleText as NSString).size(withAttributes: [.font:contentFont])
        let image=icon == nil ? 0 : contentIconSize
        let gap=image>0 && !titleText.isEmpty ? CGFloat(6) : 0
        return NSSize(width: ceil(text.width)+image+gap+(sm ? 20 : 28),height: max(ceil(text.height),image)+(sm ? 10 : 16))
    }
}

final class HostTagLabel: NSTextField {
    override var intrinsicContentSize: NSSize {
        let size=attributedStringValue.size()
        return NSSize(width: ceil(size.width)+14,height: ceil(size.height)+4)
    }
    override func draw(_ dirtyRect: NSRect) {
        let paragraph=NSMutableParagraphStyle();paragraph.alignment = .center;paragraph.lineBreakMode = .byTruncatingTail
        (stringValue as NSString).draw(in: bounds.insetBy(dx: 7,dy: 2),withAttributes: [
            .font:font ?? NSFont.systemFont(ofSize: 10.5),.foregroundColor:textColor ?? Theme.text.color,.paragraphStyle:paragraph])
    }
}

final class HostModeButton: NSButton {
    var selected=false { didSet { restyle() } }
    private(set) var hovered=false
    let iconName: String
    init(icon: String,title: String) {
        iconName=icon
        super.init(frame: .zero)
        self.title="";imagePosition = .imageOnly
        isBordered=false; wantsLayer=true;layer?.cornerRadius=7
        (cell as? NSButtonCell)?.highlightsBy=[]
        toolTip=title;setAccessibilityLabel(title)
        addTrackingArea(NSTrackingArea(rect: .zero,options: [.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner: self,userInfo: nil))
        restyle()
    }
    required init?(coder: NSCoder) { nil }
    override func mouseEntered(with event: NSEvent) { hovered=true;restyle() }
    override func mouseExited(with event: NSEvent) { hovered=false;restyle() }
    private func restyle() {
        CATransaction.begin();CATransaction.setDisableActions(true)
        layer?.hbBgResolver={ [weak self] in
            guard let self else { return nil }
            return (self.selected || self.hovered ? Theme.btn : Theme.RGBA(0,0)).color.cgColor
        }
        image=hbIcon(iconName,size: 16,tint: selected ? Theme.dyn("blue") : Theme.dyn("text2"))
        CATransaction.commit()
    }
}

final class HostGroupChip: NSButton {
    override var acceptsFirstResponder: Bool { true }
    override func layout() {
        super.layout()
        layer?.cornerRadius=min(20,bounds.height/2)
    }
}

final class HostListCell: NSView {
    let label=NSTextField(labelWithString: "")
    private var tile: NSView?
    init(text: String,mono: Bool=false,dim: Bool=false,host: HostRec?=nil) {
        super.init(frame: .zero)
        label.stringValue=text;label.font = mono ? .monospacedSystemFont(ofSize: 12.5,weight: .regular) : .systemFont(ofSize: 13,weight: host == nil ? .regular : .bold)
        label.hbText=dim ? "text3" : "text";label.lineBreakMode = .byTruncatingTail
        label.toolTip=text;label.setAccessibilityIdentifier("host-cell-text")
        addSubview(label)
        if let host {
            let tile=PassView();tile.wantsLayer=true;tile.layer?.cornerRadius=6
            let style=osTile(host.os);tile.layer?.backgroundColor=style.bg.color.cgColor
            let image=NSImageView(image: hbIcon(style.icon,size: 20,tint: .white));image.frame=NSRect(x: 1,y: 1,width: 20,height: 20)
            tile.addSubview(image);addSubview(tile);self.tile=tile
        }
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        tile?.frame=NSRect(x: 14,y: bounds.midY-11,width: 22,height: 22)
        let x: CGFloat=tile == nil ? 14 : 44
        let height=ceil(label.intrinsicContentSize.height)
        label.frame=label.frame(forAlignmentRect: NSRect(x: x,y: bounds.midY-height/2,width: max(0,bounds.width-x-14),height: height))
    }
}

/// Let the surface finish its constraint layout before sizing its scroll view.
/// Automatic child stretching here otherwise compounds each width change.
final class HostListSurface: VCardSurface {
    let scroll=NSScrollView()
    var onLayout: (() -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        contentSurface.addSubview(scroll)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        scroll.frame=contentSurface.bounds
        scroll.tile()
        onLayout?()
    }
}
