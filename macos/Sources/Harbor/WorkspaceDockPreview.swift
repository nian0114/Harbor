import AppKit
import HarborKit

/// A noninteractive overlay. View geometry is final for routing, while the
/// backing layers interpolate the four CSS rectangle properties together.
final class WorkspaceDockPreview:NSView {
    private let glow = CAShapeLayer(), clip = CAShapeLayer()
    override init(frame:NSRect) {
        super.init(frame:frame);wantsLayer = true
        layer?.cornerRadius = 9;layer?.borderWidth = 2;layer?.masksToBounds = true;layer?.zPosition = 180
        setAccessibilityIdentifier("workspace-dock-preview");setAccessibilityElement(false)
        glow.name = "workspace-dock-inset-glow";glow.fillColor = NSColor.black.cgColor;glow.fillRule = .evenOdd
        glow.shadowOpacity = 1;glow.shadowRadius = 12;glow.shadowOffset = .zero
        clip.fillColor = NSColor.black.cgColor;glow.mask = clip;layer?.addSublayer(glow)
        layer?.hbBgResolver = { [weak self] in
            self?.updateColors();return Theme.c("accent-soft-strong").color.cgColor
        }
        updateColors();needsLayout = true
    }
    required init?(coder:NSCoder) { nil }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    private func updateColors() {
        CATransaction.begin();CATransaction.setDisableActions(true)
        layer?.borderColor = Theme.blue.color.cgColor
        glow.shadowColor = Theme.c("accent-glow").color.cgColor
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        CATransaction.begin();CATransaction.setDisableActions(true)
        glow.frame = bounds;clip.frame = glow.bounds
        glow.isHidden = bounds.width<=4 || bounds.height<=4
        if !glow.isHidden {
            let inner = CGPath(roundedRect:glow.bounds.insetBy(dx:2,dy:2),cornerWidth:7,cornerHeight:7,transform:nil)
            let outside = CGMutablePath();outside.addRect(glow.bounds.insetBy(dx:-48,dy:-48));outside.addPath(inner)
            glow.path = outside;glow.shadowPath = outside;clip.path = inner
        }
        CATransaction.commit()
    }
    /// Native window coordinates grow upward. Shrink each selected half by3pt
    /// on every edge, with the reference's explicit zero-size clamp.
    static func targetFrame(_ rect:NSRect,zone:WsModel.Dock) -> NSRect {
        var box = rect
        switch zone {
        case .left:box.size.width/=2
        case .right:box.size.width/=2;box.origin.x+=box.width
        case .top:box.size.height/=2;box.origin.y+=box.height
        case .bottom:box.size.height/=2
        case .center:break
        }
        return NSRect(x:box.minX+3,y:box.minY+3,width:max(0,box.width-6),height:max(0,box.height-6))
    }
    static func geometryMotion(_ path:String,from:Any,to:Any) -> CABasicAnimation {
        let motion = CABasicAnimation(keyPath:path);motion.fromValue = from;motion.toValue = to
        motion.duration = 0.12;motion.timingFunction = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)
        return motion
    }
    func move(to rect:NSRect,animated:Bool) {
        guard frame != rect else { return }
        let old = layer?.presentation() ?? layer,oldPosition = old?.position,oldBounds = old?.bounds
        let oldGlow = glow.presentation() ?? glow,oldClip = clip.presentation() ?? clip
        let glowPosition = oldGlow.position,glowBounds = oldGlow.bounds
        let glowPath = oldGlow.path,shadowPath = oldGlow.shadowPath,clipPath = oldClip.path
        let clipPosition = oldClip.position,clipBounds = oldClip.bounds
        CATransaction.begin();CATransaction.setDisableActions(true)
        frame = rect;needsLayout = true;layoutSubtreeIfNeeded()
        CATransaction.commit()
        guard animated,superview != nil,window?.isVisible == true,!isHiddenOrHasHiddenAncestor,!ViewEntrance.reduceMotion,
              let layer,let oldPosition,let oldBounds,oldBounds.width>0,oldBounds.height>0 else {
            ViewEntrance.cancel(in:self);return
        }
        func add(_ target:CALayer,_ path:String,_ from:Any,_ to:Any) {
            ViewEntrance.add(Self.geometryMotion(path,from:from,to:to),to:target,key:"harbor-dock-"+path,owner:self)
        }
        CATransaction.begin();CATransaction.setDisableActions(true)
        add(layer,"position",NSValue(point:oldPosition),NSValue(point:layer.position))
        add(layer,"bounds",NSValue(rect:oldBounds),NSValue(rect:layer.bounds))
        add(glow,"position",NSValue(point:glowPosition),NSValue(point:glow.position))
        add(glow,"bounds",NSValue(rect:glowBounds),NSValue(rect:glow.bounds))
        add(clip,"position",NSValue(point:clipPosition),NSValue(point:clip.position))
        add(clip,"bounds",NSValue(rect:clipBounds),NSValue(rect:clip.bounds))
        if let glowPath,let current = glow.path { add(glow,"path",glowPath,current) }
        if let shadowPath,let current = glow.shadowPath { add(glow,"shadowPath",shadowPath,current) }
        if let clipPath,let current = clip.path { add(clip,"path",clipPath,current) }
        CATransaction.commit()
    }
    override func viewDidHide() { super.viewDidHide();ViewEntrance.cancel(in:self) }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow();if window == nil { ViewEntrance.cancel(in:self) } }
}
