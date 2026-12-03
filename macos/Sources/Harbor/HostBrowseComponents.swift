import AppKit
import HarborKit

/// Native text metrics plus the prototype's explicit padding. Callers outside
/// Hosts keep their existing layout until their own page is calibrated.
extension HBtn {
    var paddedContentSize: NSSize {
        let text=titleText.isEmpty ? NSSize.zero : (titleText as NSString).size(withAttributes: [.font:contentFont])
        let image=icon == nil ? 0 : contentIconSize
        let gap=image>0 && !titleText.isEmpty ? CGFloat(6) : 0
        return NSSize(width: ceil(text.width)+image+gap+(sm ? 20 : 28),height: max(ceil(text.height),image,minimumContentHeight)+(sm ? 10 : 16))
    }
}

final class HostTagLabel: NSTextField {
    // Custom drawing already supplies the padding; NSTextField's cell insets
    // must not enlarge the background or consume an adjacent stack gap.
    override var alignmentRectInsets: NSEdgeInsets {
        NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
    }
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
    override var isEnabled: Bool { didSet { if !isEnabled { hovered=false };restyle() } }
    override func mouseEntered(with event: NSEvent) { guard isEnabled else { return };hovered=true;restyle() }
    override func mouseExited(with event: NSEvent) { hovered=false;restyle() }
    override func viewDidHide() { super.viewDidHide();hovered=false;restyle() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { hovered=false;restyle() }
    }
    private func restyle() {
        CATransaction.begin();CATransaction.setDisableActions(true)
        layer?.hbBgResolver={ [weak self] in
            guard let self else { return nil }
            // hbIcon draws its own color; NSButton.contentTintColor cannot
            // retint it. Resolve again for retained controls on skin changes.
            self.image=hbIcon(self.iconName,size: 16,tint: Theme.c(self.selected ? "blue" : self.hovered ? "text" : "text2").color)
            return (self.selected || self.hovered ? Theme.btn : Theme.RGBA(0,0)).color.cgColor
        }
        CATransaction.commit()
    }
}

final class HostGroupChip: NSButton {
    private let dropOutline = CAShapeLayer()
    private var dropState = ""
    private lazy var dropColors:ControlColorMotion = {
        let motion = ControlColorMotion(in:self,duration:0.16)
        motion.onUpdate = { [weak self] in
            guard let self,self.dropColors.colors.count == 3 else { return }
            let colors = self.dropColors.colors
            self.layer?.backgroundColor = colors[0].cgColor
            self.dropOutline.strokeColor = colors[1].cgColor
            self.attributedTitle = NSAttributedString(string:self.title,attributes:[
                .font:NSFont.systemFont(ofSize:12,weight:.semibold),.foregroundColor:colors[2]])
        }
        return motion
    }()
    func setHostDrop(valid:Bool,dragging:Bool,hot:Bool,selected:Bool) {
        let state = "\(valid)/\(dragging)/\(hot)/\(selected)"
        guard state != dropState,let layer else { return }
        let first = dropState.isEmpty; dropState = state
        let target = valid && dragging, blue = target ? hot : selected
        let from = layer.presentation() ?? layer
        let priorTransform = from.transform, priorOpacity = from.shadowOpacity
        let priorRadius = from.shadowRadius, priorColor = from.shadowColor, priorOffset = from.shadowOffset
        if first {
            dropColors.set([from.backgroundColor.flatMap(NSColor.init(cgColor:)) ?? Theme.card.color,
                            from.borderColor.flatMap(NSColor.init(cgColor:)) ?? Theme.line.color,
                            attributedTitle.length > 0 ? attributedTitle.attribute(.foregroundColor,at:0,effectiveRange:nil) as? NSColor ?? Theme.dyn("text2") : Theme.dyn("text2")],animated:false)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if dropOutline.superlayer == nil {
            dropOutline.name = "host-group-drop"; dropOutline.fillColor = nil; layer.addSublayer(dropOutline)
        }
        dropOutline.lineWidth = target ? 1.5 : 1
        dropOutline.lineDashPattern = target && !hot ? [4,3] : nil
        layer.borderWidth = 0
        layer.shadowColor = Theme.blue.color.cgColor; layer.shadowOpacity = target && hot ? 0.35 : 0
        layer.shadowRadius = 7; layer.shadowOffset = CGSize(width:0,height:-4)
        let final = ViewEntrance.transform(for:layer,scale:target && hot ? 1.06 : 1)
        layer.transform = final
        CATransaction.commit()
        dropColors.set([blue ? Theme.blue.color : target ? Theme.bluePillBg.color : Theme.card.color,
                        target ? hot ? Theme.blue.color : Theme.RGBA(0x7aaefc).color : blue ? Theme.blue.color : Theme.line.color,
                        blue ? .white : target ? Theme.blue.color : Theme.dyn("text2")],animated:true)
        if !ViewEntrance.reduceMotion,window?.isVisible == true {
            let scale = CABasicAnimation(keyPath:"transform"); scale.fromValue = priorTransform; scale.toValue = final
            scale.duration = 0.22; scale.timingFunction = CAMediaTimingFunction(controlPoints:0.34,1.42,0.64,1)
            ViewEntrance.add(scale,to:layer,key:"host-drop-scale",owner:self)
            let shadow = CAAnimationGroup()
            let changes:[(String,Any?,Any?)] = [("shadowOpacity",priorOpacity,layer.shadowOpacity),
                                 ("shadowRadius",priorRadius,layer.shadowRadius),
                                 ("shadowColor",priorColor,layer.shadowColor),
                                 ("shadowOffset",NSValue(size:priorOffset),NSValue(size:layer.shadowOffset))]
            shadow.animations = changes.map { path,from,to in
                let a = CABasicAnimation(keyPath:path); a.fromValue = from; a.toValue = to; a.duration = 0.18; return a
            }
            shadow.duration = 0.18; shadow.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(shadow,to:layer,key:"host-drop-shadow",owner:self)
        }
        needsLayout = true
    }
    override var acceptsFirstResponder: Bool { true }
    override func layout() {
        super.layout()
        layer?.cornerRadius=min(20,bounds.height/2)
        dropOutline.frame = bounds
        dropOutline.path = CGPath(roundedRect:bounds.insetBy(dx:dropOutline.lineWidth/2,dy:dropOutline.lineWidth/2),cornerWidth:bounds.height/2,cornerHeight:bounds.height/2,transform:nil)
        layer?.shadowPath = CGPath(roundedRect:bounds,cornerWidth:bounds.height/2,cornerHeight:bounds.height/2,transform:nil)
    }
}

final class HostListCell: NSView {
    let label=InheritingTextField(labelWithString: "")
    private var tile: NSView?
    init(text: String,mono: Bool=false,dim: Bool=false,host: HostRec?=nil) {
        super.init(frame: .zero)
        label.stringValue=text;label.font = mono ? .monospacedSystemFont(ofSize: 12.5,weight: .regular) : .systemFont(ofSize: 13,weight: host == nil ? .regular : .bold)
        label.hbText=dim ? "text3" : "inherit";label.lineBreakMode = .byTruncatingTail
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
