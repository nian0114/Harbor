import AppKit
import HarborKit

/// Native buttons keep keyboard activation, focus rings and accessibility actions.
final class MarkdownModeControl: NSStackView {
    private let segments = [MarkdownSegment(L("渲染视图")), MarkdownSegment(L("Raw 原文"))]
    var onChange: ((Bool) -> Void)?
    var showsRaw = false {
        didSet { refresh() }
    }

    init() {
        super.init(frame:.zero)
        setAccessibilityIdentifier("markdown-mode")
        setAccessibilityRole(.radioGroup)
        wantsLayer = true
        layer?.hbBg = "surface-3"
        layer?.cornerRadius = 7
        spacing = 0
        edgeInsets = .init(top:2,left:2,bottom:2,right:2)
        for (index,button) in segments.enumerated() {
            addArrangedSubview(button)
            button.onTap = { [weak self] in
                guard let self else { return }
                let raw = index == 1
                if self.showsRaw != raw { self.onChange?(raw) }
            }
        }
        refresh()
    }
    required init?(coder:NSCoder) { nil }

    private func refresh() {
        for (index,button) in segments.enumerated() {
            let selected = showsRaw == (index == 1)
            button.state = selected ? .on : .off
            button.setAccessibilityValue(selected ? 1 : 0)
            button.layer?.hbBg = selected ? "card" : nil
            button.hbShadowResolver = { [weak button] in
                guard let button, button.state == .on else { return nil }
                return vSurfaceShadow(flipped:button.isFlipped)
            }
            button.needsDisplay = true
        }
    }
}

private final class MarkdownSegment: FocusVisibleButton {
    init(_ label: String) {
        super.init(frame:.zero)
        title = label
        font = .systemFont(ofSize:11.5,weight:.semibold)
        isBordered = false
        focusRingType = .exterior
        wantsLayer = true
        layer?.cornerRadius = 5
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(label)
        setContentCompressionResistancePriority(.required,for:.horizontal)
    }
    required init?(coder:NSCoder) { nil }
    override var intrinsicContentSize: NSSize {
        let size = (title as NSString).size(withAttributes:[.font:font!])
        return NSSize(width:ceil(size.width)+18,height:ceil(size.height)+8)
    }
    override func draw(_ dirtyRect: NSRect) {
        let attributes: [NSAttributedString.Key:Any] = [.font:font!,
            .foregroundColor:Theme.color(state == .on ? "blue" : "text2")]
        let size = (title as NSString).size(withAttributes:attributes)
        (title as NSString).draw(at:NSPoint(x:bounds.midX-size.width/2,y:bounds.midY-size.height/2),
                                withAttributes:attributes)
    }
    override func keyDown(with event: NSEvent) {
        guard [123,124].contains(event.keyCode), let parent = superview as? MarkdownModeControl else {
            super.keyDown(with:event); return
        }
        let raw = event.keyCode == 124
        if parent.showsRaw != raw { parent.onChange?(raw) }
        window?.makeFirstResponder(parent.arrangedSubviews[raw ? 1 : 0])
    }
}

final class MarkdownPinButton: FocusVisibleButton {
    private let glyph = CALayer()
    private var hovered = false
    private var pinned = false
    private let rotationKey = "markdown-pin-rotation"

    init() {
        super.init(frame:.zero)
        isBordered = false
        focusRingType = .exterior
        setAccessibilityIdentifier("markdown-pin")
        setAccessibilityRole(.checkBox)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 1
        glyph.bounds = CGRect(x:0,y:0,width:14,height:14)
        glyph.position = CGPoint(x:14,y:14)
        layer?.addSublayer(glyph)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],
                                       owner:self,userInfo:nil))
        layer?.hbBgResolver = { [weak self] in self?.updateColors() }
        update(pinned:false,animated:false)
    }
    required init?(coder:NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {}
    override func mouseEntered(with event:NSEvent) { hovered = true; refresh() }
    override func mouseExited(with event:NSEvent) { hovered = false; refresh() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); refresh() }

    private func updateColors() -> CGColor? {
        let tint = Theme.color(pinned ? "blue" : hovered ? "text" : "text3")
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glyph.contentsScale = scale
        glyph.contents = hbIcon("pin",size:14*scale,tint:tint).cgImage(forProposedRect:nil,context:nil,hints:nil)
        CATransaction.commit()
        if pinned { return Theme.color(hovered ? "accent-soft-hover" : "accent-soft").cgColor }
        return hovered ? Theme.btn.color.cgColor : NSColor.clear.cgColor
    }
    private func refresh() { layer?.backgroundColor = updateColors() }

    func update(pinned: Bool, animated: Bool) {
        let changed = self.pinned != pinned
        self.pinned = pinned
        state = pinned ? .on : .off
        setAccessibilityValue(pinned ? 1 : 0)
        layer?.hbBorder = pinned ? "accent-border" : nil
        refresh()
        // CSS rotates clockwise in a downward-positive coordinate system.
        let angle = (isFlipped ? -1.0 : 1.0) * 32 * Double.pi / 180
        let target = pinned ? 0 : angle
        let from = glyph.presentation()?.value(forKeyPath:"transform.rotation.z") ?? (pinned ? angle : 0)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glyph.setValue(target,forKeyPath:"transform.rotation.z")
        CATransaction.commit()
        glyph.removeAnimation(forKey:rotationKey)
        guard changed, animated, !ViewEntrance.reduceMotion else { return }
        let rotation = CABasicAnimation(keyPath:"transform.rotation.z")
        rotation.fromValue = from; rotation.toValue = target
        rotation.duration = 0.18
        rotation.timingFunction = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)
        ViewEntrance.add(rotation,to:glyph,key:rotationKey,owner:self)
    }
}
