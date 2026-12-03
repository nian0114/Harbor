import AppKit
import HarborKit

/// CSS ::after: its border follows t-green, but its outer glow is fixed green.
/// Keep the glow outside the pseudo-element's border box, so it cannot wash
/// over terminal text. The pane's existing clip contains the outer falloff.
final class WorkspaceFocusPulse: CAShapeLayer {
    private let glow = CAShapeLayer(), glowClip = CAShapeLayer()
    private static let glowColor = Theme.RGBA(0x3fd97f)

    override init() {
        super.init()
        name = "workspace-focus-pulse"; fillColor = nil; lineWidth = 1; opacity = 0
        glow.name = "workspace-focus-glow"; glow.fillColor = NSColor.black.cgColor
        glow.shadowColor = Self.glowColor.withAlpha(0).color.cgColor
        glow.shadowOpacity = 1; glow.shadowRadius = 9; glow.shadowOffset = .zero
        glowClip.fillRule = .evenOdd; glowClip.fillColor = NSColor.black.cgColor
        glow.mask = glowClip; addSublayer(glow)
    }
    override init(layer:Any) { super.init(layer:layer) }
    required init?(coder:NSCoder) { fatalError() }

    func layout(in bounds:CGRect,paneBorderWidth:CGFloat) {
        frame = bounds; glow.frame = self.bounds; glowClip.frame = self.bounds
        // Absolute inset is measured from the pane's padding edge. Shape
        // paths describe stroke centerlines, whereas CSS radii are outer.
        let box = self.bounds.insetBy(dx:paneBorderWidth+2,dy:paneBorderWidth+2)
        path = CGPath(roundedRect:box.insetBy(dx:0.5,dy:0.5),cornerWidth:5.5,cornerHeight:5.5,transform:nil)
        let outer = CGPath(roundedRect:box,cornerWidth:6,cornerHeight:6,transform:nil)
        glow.path = outer; glow.shadowPath = outer
        let mask = CGMutablePath(); mask.addRect(self.bounds); mask.addPath(outer)
        glowClip.path = mask
    }
    static func animations() -> (outline:CAAnimationGroup,glow:CAAnimationGroup) {
        let fade = CABasicAnimation(keyPath:"opacity"); fade.fromValue = 0.75; fade.toValue = 0
        let radius = CABasicAnimation(keyPath:"shadowRadius"); radius.fromValue = 6; radius.toValue = 9
        let color = CABasicAnimation(keyPath:"shadowColor")
        color.fromValue = glowColor.withAlpha(0.24).color.cgColor
        color.toValue = glowColor.withAlpha(0).color.cgColor
        func group(_ animations:[CAAnimation]) -> CAAnimationGroup {
            let group = CAAnimationGroup(); group.animations = animations; group.duration = 0.42
            group.fillMode = .both; group.timingFunction = CAMediaTimingFunction(name:.easeOut)
            return group
        }
        return (group([fade]),group([radius,color]))
    }
    func play(in owner:NSView) {
        let animations = Self.animations()
        ViewEntrance.add(animations.outline,to:self,key:"harbor-focus",owner:owner)
        ViewEntrance.add(animations.glow,to:glow,key:"harbor-focus",owner:owner)
    }
    func cancel() {
        removeAnimation(forKey:"harbor-focus"); glow.removeAnimation(forKey:"harbor-focus")
    }
}
