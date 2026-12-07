import AppKit
import HarborKit

/// A miniature app window shows the actual independent chrome palette.
final class AppearanceAppThemeButton:FocusVisibleButton {
    let skin:AppTheme
    private var hovered=false
    private let halo=CAShapeLayer()
    private lazy var colors=ControlColorMotion(in:self,duration:0.16)
    // CSS snaps border widths to device pixels before resolving the flex box.
    // The 1.5px border is 1pt at 1x and 1.5pt at 2x, including its layout inset.
    private var borderWidth:CGFloat {
        let scale = max(1, window?.backingScaleFactor ?? 1)
        return floor(1.5*scale)/scale
    }
    private var contentInset:CGFloat { 8+borderWidth }
    // The reference metadata line box is 16.5pt, rounded to a backing pixel.
    // Keep its half point at 2x instead of rounding the whole card to points.
    private var metadataHeight:CGFloat {
        let scale=max(1,window?.backingScaleFactor ?? 1)
        return ceil(16.5*scale)/scale
    }
    private var naturalHeight:CGFloat { 2*contentInset+64+7+metadataHeight }
    var previewRect:NSRect {
        NSRect(x:contentInset,y:contentInset,width:max(0,bounds.width-2*contentInset),height:64)
    }
    var themeTag:String {
        switch skin.id {
        case "harbor-light":return L("默认 · 海港青")
        case "nordic-mist":return L("全浅色")
        case "warm-sand":return L("暖浅色")
        case "midnight-slate":return L("暗色")
        case "graphite-pro":return L("暗灰")
        case "forest-night":return L("护眼暗绿")
        default:return ""
        }
    }
    private var previewTermBorder:NSColor {
        let alpha:CGFloat = skin.id == "nordic-mist" ? 0.32 : skin.id == "warm-sand" ? 0.42 : 0.45
        return skin.color("titlebar-term-border").color.withAlphaComponent(alpha)
    }
    private func restyle(animated:Bool) {
        colors.set([(state == .on || hovered ? Theme.blue : Theme.line).color,
                    (state == .on ? Theme.blue : Theme.text).color],animated:animated)
        let target:Float=state == .on ? 1 : 0
        let current=halo.presentation()?.opacity ?? halo.opacity
        CATransaction.begin();CATransaction.setDisableActions(true)
        halo.strokeColor=Theme.c("accent-ring").color.cgColor
        halo.opacity=target;halo.removeAnimation(forKey:"harbor-app-theme-halo")
        if animated,window?.isVisible == true,!isHiddenOrHasHiddenAncestor,
           !ViewEntrance.reduceMotion,abs(current-target)>0.001 {
            let fade=CABasicAnimation(keyPath:"opacity")
            fade.fromValue=current;fade.toValue=target;fade.duration=0.2
            fade.timingFunction=CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(fade,to:halo,key:"harbor-app-theme-halo",owner:self)
        }
        CATransaction.commit()
        needsDisplay=true
    }
    override var isFlipped:Bool { true }
    override var intrinsicContentSize:NSSize { NSSize(width:180,height:naturalHeight) }
    override var state:NSControl.StateValue { didSet { restyle(animated:true) } }
    init(skin:AppTheme) {
        self.skin=skin; super.init(frame:.zero)
        title=skin.name; isBordered=false; setButtonType(.onOff)
        setAccessibilityIdentifier("appearance-app-theme-"+skin.id)
        setAccessibilityLabel(skin.name+" · "+themeTag); toolTip = skin.name+" · "+themeTag
        wantsLayer=true; translatesAutoresizingMaskIntoConstraints=false
        layer?.masksToBounds=false
        if #available(macOS 14, *) { clipsToBounds=false }
        halo.fillColor=nil;halo.lineWidth=2
        layer?.addSublayer(halo)
        layer?.hbBgResolver = { [weak self] in self?.restyle(animated:false);return NSColor.clear.cgColor }
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
        restyle(animated:false)
    }
    required init?(coder:NSCoder) { nil }
    override func mouseEntered(with event:NSEvent) { hovered=true;restyle(animated:true) }
    override func mouseExited(with event:NSEvent) { hovered=false;restyle(animated:true) }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); invalidateIntrinsicContentSize()
        if window == nil { ViewEntrance.cancel(in:self) }
        superview?.needsLayout = true; restyle(animated:false)
    }
    override func viewDidHide() {
        super.viewDidHide();hovered=false;ViewEntrance.cancel(in:self);restyle(animated:false)
    }
    override func layout() {
        super.layout()
        CATransaction.begin();CATransaction.setDisableActions(true)
        halo.frame=bounds;halo.contentsScale=window?.backingScaleFactor ?? 1
        halo.path=CGPath(roundedRect:bounds.insetBy(dx:-1,dy:-1),cornerWidth:11,cornerHeight:11,transform:nil)
        CATransaction.commit()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties(); invalidateIntrinsicContentSize()
        superview?.needsLayout = true; needsDisplay = true
    }
    override func draw(_ dirtyRect:NSRect) {
        let current=colors.colors
        func fill(_ rect:NSRect,_ color:NSColor,radius:CGFloat=0) {
            color.setFill()
            NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).fill()
        }
        let width=borderWidth
        let border=NSBezierPath(roundedRect:bounds.insetBy(dx:width/2,dy:width/2),xRadius:10-width/2,yRadius:10-width/2)
        fill(bounds,Theme.card.color,radius:10)
        (current.first ?? Theme.line.color).setStroke();border.lineWidth=width;border.stroke()
        let box=previewRect, inner=box.insetBy(dx:1,dy:1)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect:inner,xRadius:6,yRadius:6).addClip()
        fill(inner,skin.color("content").color)
        let bar=NSRect(x:inner.minX,y:inner.minY,width:inner.width,height:14)
        fill(bar,skin.color("titlebar").color)
        for (index,color) in [Theme.RGBA(0xff5f57),Theme.RGBA(0xfebc2e),Theme.RGBA(0x28c840)].enumerated() {
            fill(NSRect(x:bar.minX+6+CGFloat(index)*7,y:bar.midY-2,width:4,height:4),color.color.withAlphaComponent(0.75),radius:2)
        }
        fill(NSRect(x:bar.minX+30,y:bar.midY-3.5,width:18,height:7),skin.color("titlebar-tab").color,radius:2.5)
        let term=NSRect(x:bar.minX+51,y:bar.midY-3.5,width:24,height:7)
        fill(term,skin.color("titlebar-term-tab").color,radius:2.5)
        let termEdge=NSBezierPath(roundedRect:term.insetBy(dx:0.5,dy:0.5),xRadius:2,yRadius:2)
        previewTermBorder.setStroke();termEdge.lineWidth=1;termEdge.stroke()
        let body=NSRect(x:inner.minX,y:bar.maxY,width:inner.width,height:inner.maxY-bar.maxY)
        let side=NSRect(x:body.minX,y:body.minY,width:body.width*0.24,height:body.height)
        fill(side,skin.color("sidebar").color)
        for (index,fraction) in [CGFloat(0.85),0.70,0.78].enumerated() {
            let ink=skin.color(index == 0 ? "blue" : "text").color.withAlphaComponent(index == 0 ? 0.75 : 0.25)
            fill(NSRect(x:side.minX+4,y:side.minY+5+CGFloat(index)*7,width:max(0,side.width-8)*fraction,height:4),ink,radius:2)
        }
        let main=NSRect(x:side.maxX,y:body.minY,width:body.maxX-side.maxX,height:body.height)
        let column=max(0,(main.width-16)/2)
        let inks=[skin.color("blue").color,Theme.RGBA(0xe95420).color,Theme.RGBA(0x22a06b).color,Theme.RGBA(0xf0a13a).color]
        for (index,ink) in inks.enumerated() {
            let card=NSRect(x:main.minX+6+CGFloat(index%2)*(column+4),y:main.minY+6+CGFloat(index/2)*18,width:column,height:14)
            fill(card,skin.color("card").color,radius:4)
            fill(NSRect(x:card.minX+4,y:card.midY-3,width:6,height:6),ink,radius:2)
            fill(NSRect(x:card.minX+13,y:card.midY-1.5,width:max(0,card.width-17),height:3),skin.color("text").color.withAlphaComponent(0.45),radius:1.5)
        }
        NSGraphicsContext.restoreGraphicsState()
        let outline=NSBezierPath(roundedRect:box.insetBy(dx:0.5,dy:0.5),xRadius:6.5,yRadius:6.5)
        NSColor(srgbRed:128/255,green:128/255,blue:128/255,alpha:0.22).setStroke();outline.lineWidth=1;outline.stroke()
        let meta=NSRect(x:box.minX,y:box.maxY+7,width:box.width,height:metadataHeight)
        let nameFont=NSFont.systemFont(ofSize:12,weight:.semibold),tagFont=NSFont.systemFont(ofSize:10)
        let tagWidth=min(meta.width,ceil((themeTag as NSString).size(withAttributes:[.font:tagFont]).width))
        let checkWidth:CGFloat=state == .on ? 17 : 0
        let nameWidth=min(ceil((skin.name as NSString).size(withAttributes:[.font:nameFont]).width),max(0,meta.width-tagWidth-4-checkWidth))
        let paragraph=NSMutableParagraphStyle();paragraph.lineBreakMode = .byTruncatingTail
        func text(_ value:String,font:NSFont,color:NSColor,rect:NSRect) {
            let height=ceil((value as NSString).size(withAttributes:[.font:font]).height)
            (value as NSString).draw(in:NSRect(x:rect.minX,y:rect.midY-height/2,width:rect.width,height:height),withAttributes:[.font:font,.foregroundColor:color,.paragraphStyle:paragraph])
        }
        text(skin.name,font:nameFont,color:current.count>1 ? current[1] : Theme.text.color,rect:NSRect(x:meta.minX,y:meta.minY,width:nameWidth,height:meta.height))
        if state == .on { hbIcon("check",size:13,tint:Theme.blue.color).draw(in:NSRect(x:meta.minX+nameWidth+4,y:meta.midY-6.5,width:13,height:13)) }
        text(themeTag,font:tagFont,color:Theme.text3.color,rect:NSRect(x:meta.maxX-tagWidth,y:meta.minY,width:tagWidth,height:meta.height))
    }
}

final class AppearanceAppThemeGrid:NSView {
    private let buttons:[AppearanceAppThemeButton]
    private var height:NSLayoutConstraint!
    private var viewportObserver:NSObjectProtocol?
    override var isFlipped:Bool { true }
    init(buttons:[AppearanceAppThemeButton]) {
        self.buttons=buttons;super.init(frame:.zero)
        wantsLayer=true;layer?.masksToBounds=false
        if #available(macOS 14, *) { clipsToBounds=false }
        buttons.forEach { $0.translatesAutoresizingMaskIntoConstraints=true;addSubview($0) }
        height=heightAnchor.constraint(equalToConstant:222);height.isActive=true
    }
    required init?(coder:NSCoder) { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer=viewportObserver { NotificationCenter.default.removeObserver(observer) }
        viewportObserver=window.map { window in
            NotificationCenter.default.addObserver(forName:NSWindow.didResizeNotification,
                object:window,queue:.main) { [weak self] _ in self?.needsLayout=true }
        }
        needsLayout=true
    }
    deinit {
        if let observer=viewportObserver { NotificationCenter.default.removeObserver(observer) }
    }
    override func layout() {
        super.layout()
        let columns=DesktopViewport.isCompact(self) ? 2 : 3,rows=(buttons.count+columns-1)/columns
        let width=max(0,(bounds.width-CGFloat(columns-1)*10)/CGFloat(columns))
        let rowHeight=buttons.map(\.intrinsicContentSize.height).max() ?? 106
        height.constant=CGFloat(rows)*rowHeight+CGFloat(max(0,rows-1))*10
        for (i,button) in buttons.enumerated() { button.frame=NSRect(x:CGFloat(i%columns)*(width+10),y:CGFloat(i/columns)*(rowHeight+10),width:width,height:rowHeight) }
    }
}
