import AppKit
import HarborKit

/// A miniature app window shows the actual independent chrome palette.
final class AppearanceAppThemeButton:NSButton {
    let skin:AppTheme
    private var hovered=false
    private lazy var colors=ControlColorMotion(in:self,duration:0.16)
    private func restyle(animated:Bool) {
        colors.set([(state == .on || hovered ? Theme.blue : Theme.line).color,
                    (state == .on ? Theme.blue : Theme.text).color],animated:animated)
        needsDisplay=true
    }
    override var isFlipped:Bool { true }
    override var intrinsicContentSize:NSSize { NSSize(width:180,height:110) }
    override var state:NSControl.StateValue { didSet { restyle(animated:true) } }
    init(skin:AppTheme) {
        self.skin=skin; super.init(frame:.zero)
        title=skin.name; isBordered=false; setButtonType(.onOff)
        setAccessibilityIdentifier("appearance-app-theme-"+skin.id); setAccessibilityLabel(skin.name)
        wantsLayer=true; translatesAutoresizingMaskIntoConstraints=false
        heightAnchor.constraint(equalToConstant:110).isActive=true
        layer?.hbBgResolver = { [weak self] in self?.restyle(animated:false);return NSColor.clear.cgColor }
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
        restyle(animated:false)
    }
    required init?(coder:NSCoder) { nil }
    override func mouseEntered(with event:NSEvent) { hovered=true;restyle(animated:true) }
    override func mouseExited(with event:NSEvent) { hovered=false;restyle(animated:true) }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow();restyle(animated:false) }
    override func draw(_ dirtyRect:NSRect) {
        let current=colors.colors
        func fill(_ rect:NSRect,_ role:String,radius:CGFloat=0) {
            skin.color(role).color.setFill()
            NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).fill()
        }
        let border=NSBezierPath(roundedRect:bounds.insetBy(dx:0.75,dy:0.75),xRadius:9,yRadius:9)
        Theme.card.color.setFill(); border.fill()
        if state == .on {
            let halo=NSBezierPath(roundedRect:bounds.insetBy(dx:0.75,dy:0.75),xRadius:9,yRadius:9)
            Theme.c("accentRing").color.setStroke();halo.lineWidth=5.5;halo.stroke()
        }
        (current.first ?? Theme.line.color).setStroke();border.lineWidth=1.5;border.stroke()
        let box=NSRect(x:10,y:10,width:max(0,bounds.width-20),height:64)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect:box,xRadius:7,yRadius:7).addClip()
        fill(box,"content");fill(NSRect(x:box.minX,y:box.minY,width:box.width,height:18),"titlebar")
        fill(NSRect(x:box.minX+26,y:box.minY+4,width:38,height:12),"titlebarTab",radius:3)
        fill(NSRect(x:box.minX+68,y:box.minY+4,width:38,height:12),"tabTermBg",radius:3)
        fill(NSRect(x:box.minX,y:box.minY+18,width:34,height:46),"sidebar")
        fill(NSRect(x:box.minX+5,y:box.minY+25,width:24,height:6),"sidebarAct",radius:2)
        fill(NSRect(x:box.minX+43,y:box.minY+27,width:max(0,box.width-54),height:30),"card",radius:4)
        fill(NSRect(x:box.minX+49,y:box.minY+33,width:max(0,min(44,box.width-66)),height:5),"blue",radius:2)
        NSGraphicsContext.restoreGraphicsState()
        let attributes:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:12,weight:.semibold),.foregroundColor:current.count > 1 ? current[1] : Theme.text.color]
        (skin.name as NSString).draw(in:NSRect(x:12,y:84,width:max(0,bounds.width-36),height:18),withAttributes:attributes)
        if state == .on { hbIcon("check",size:12,tint:Theme.blue.color).draw(in:NSRect(x:bounds.width-24,y:85,width:12,height:12)) }
    }
}

final class AppearanceAppThemeGrid:NSView {
    private let buttons:[AppearanceAppThemeButton]
    private var height:NSLayoutConstraint!
    override var isFlipped:Bool { true }
    init(buttons:[AppearanceAppThemeButton]) {
        self.buttons=buttons;super.init(frame:.zero)
        buttons.forEach { $0.translatesAutoresizingMaskIntoConstraints=true;addSubview($0) }
        height=heightAnchor.constraint(equalToConstant:230);height.isActive=true
    }
    required init?(coder:NSCoder) { nil }
    override func layout() {
        super.layout()
        let columns=bounds.width < 720 ? 2 : 3,rows=(buttons.count+columns-1)/columns
        let width=max(0,(bounds.width-CGFloat(columns-1)*10)/CGFloat(columns))
        height.constant=CGFloat(rows)*110+CGFloat(max(0,rows-1))*10
        for (i,button) in buttons.enumerated() { button.frame=NSRect(x:CGFloat(i%columns)*(width+10),y:CGFloat(i/columns)*120,width:width,height:110) }
    }
}
