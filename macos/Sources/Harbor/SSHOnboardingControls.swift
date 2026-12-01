import AppKit
import HarborKit

/// Preserve the split menu's separate broad and contact shadows.
final class SSHFlowMenuSurface: NSView {
    private let surface = CALayer()
    override init(frame:NSRect) {
        super.init(frame:frame); wantsLayer = true
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false
        let broad = NSShadow(); broad.shadowColor = Theme.RGBA(0x141e37,0.16).color
        broad.shadowBlurRadius = 14; broad.shadowOffset = NSSize(width:0,height:-10); shadow = broad
        surface.cornerRadius = 10; surface.hbBg = "card"
        surface.shadowColor = Theme.RGBA(0x141e37,0.08).color.cgColor
        surface.shadowOpacity = 1; surface.shadowRadius = 1.5; surface.shadowOffset = CGSize(width:0,height:-1)
        layer?.addSublayer(surface)
    }
    required init?(coder:NSCoder) { nil }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        surface.frame = bounds
        surface.shadowPath = CGPath(roundedRect:bounds,cornerWidth:10,cornerHeight:10,transform:nil)
        layer?.shadowPath = surface.shadowPath
        CATransaction.commit()
    }
}

final class SSHFlowButton: NSButton {
    enum Kind { case plain, primary, ghost, segment, menu, clipboard, eye }
    var kind: Kind = .plain { didSet { restyle(animated:false) } }
    var text: String { didSet { title = text; setAccessibilityLabel(text); needsDisplay = true } }
    var glyph: String? { didSet { needsDisplay = true } }
    var glyphRotated = false { didSet { if glyphRotated != oldValue { rotateChevron() } } }
    var selected = false { didSet { if selected != oldValue { restyle(animated:true) } } }
    var joinsSplit = false { didSet { restyle(animated:false) } }
    var fire: (() -> Void)?
    var onArrow: (() -> Void)?
    private let chevron = CALayer()
    private var hovering = false
    private lazy var colorMotion = ControlColorMotion(in:self)
    init(_ text: String, kind: Kind = .plain, glyph: String? = nil) {
        self.text = text; self.kind = kind; self.glyph = glyph
        super.init(frame:.zero)
        title = text; isBordered = false; wantsLayer = true
        chevron.anchorPoint = CGPoint(x:0.5,y:0.5); layer?.addSublayer(chevron)
        target = self; action = #selector(activate); focusRingType = .exterior
        setAccessibilityLabel(text)
        layer?.hbBgResolver = { [weak self] in self?.restyle(animated:false); return NSColor.clear.cgColor }
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
        restyle(animated:false)
    }
    required init?(coder:NSCoder) { nil }
    var contentFont: NSFont { .systemFont(ofSize:kind == .clipboard ? 12.5 : 13,
        weight:kind == .primary || kind == .segment || kind == .clipboard ? .semibold : .medium) }
    var measuredWidth: CGFloat { ceil((text as NSString).size(withAttributes:[.font:contentFont]).width) + (glyph == nil ? 0 : text.isEmpty ? 16 : 22) + (kind == .menu ? 24 : 30) }
    var menuHeight: CGFloat { ceil(NSLayoutManager().defaultLineHeight(for:contentFont)) + 16 }
    @objc private func activate() { guard isEnabled else { return }; fire?() }
    override func keyDown(with event:NSEvent) {
        guard event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { super.keyDown(with:event); return }
        if [36,76,49].contains(event.keyCode) { performClick(nil) }
        else if [123,124,125].contains(event.keyCode), let onArrow { onArrow() }
        else { super.keyDown(with:event) }
    }
    override func mouseEntered(with event:NSEvent) { hovering = true; restyle(animated:true) }
    override func mouseExited(with event:NSEvent) { hovering = false; restyle(animated:true) }
    private func restyle(animated:Bool) {
        let foreground: NSColor
        let background: NSColor
        let hovering = self.hovering && isEnabled
        switch kind {
        case .primary:
            foreground = .white
            let base = Theme.blue
            background = hovering ? joinsSplit ? Theme.RGBA(r:base.r*0.92,g:base.g*0.92,b:base.b*0.92).color : Theme.primaryHover.color : base.color
        case .ghost: foreground = Theme.dyn("text2"); background = hovering ? Theme.btn.color : .clear
        case .plain: foreground = Theme.dyn("text"); background = hovering ? Theme.btnHover.color : Theme.btn.color
        case .segment:
            foreground = selected ? Theme.blue.color : hovering ? Theme.dyn("text2") : Theme.isDark ? Theme.dyn("text3") : Theme.RGBA(0x7c8594).color
            background = selected ? Theme.dyn("card") : .clear
        case .eye:
            foreground = hovering ? Theme.dyn("text") : Theme.isDark ? Theme.dyn("text3") : Theme.RGBA(0x7c8594).color
            background = hovering ? Theme.dyn("text").withAlphaComponent(0.06) : .clear
        case .menu: foreground = Theme.dyn("text"); background = hovering ? (Theme.isDark ? Theme.hover.color : Theme.RGBA(0xedf2f8).color) : .clear
        case .clipboard:
            foreground = selected ? Theme.blue.color : Theme.dyn(hovering ? "text" : "text2")
            background = Theme.isDark ? Theme.color(selected ? "bluePillBg" : "subtle") : Theme.RGBA(selected ? 0xebf3ff : 0xf8fafc).color
        }
        colorMotion.set([background,foreground,
                         kind == .clipboard ? (selected ? Theme.blue.color : hovering && !Theme.isDark ? Theme.RGBA(0xb7c4d6).color : Theme.line.color) : .clear],animated:animated)
        if kind == .segment, let layer {
            let from = (layer.presentation() ?? layer).shadowColor
            let shadow = NSShadow(); shadow.shadowColor = Theme.RGBA(0x141e37,selected ? 0.1 : 0).color
            shadow.shadowBlurRadius = 1.5; shadow.shadowOffset = NSSize(width:0,height:-1)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            self.shadow = shadow
            layer.shadowColor = (shadow.shadowColor as? NSColor)?.cgColor
            layer.shadowOpacity = 1; layer.shadowRadius = 1.5; layer.shadowOffset = CGSize(width:0,height:-1)
            CATransaction.commit()
            if animated,window?.isVisible == true,!ViewEntrance.reduceMotion {
                let fade = CABasicAnimation(keyPath:"shadowColor"); fade.fromValue = from; fade.toValue = layer.shadowColor
                fade.duration = 0.18; fade.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
                ViewEntrance.add(fade,to:layer,key:"harbor-auth-segment-shadow",owner:self)
            } else { layer.removeAnimation(forKey:"harbor-auth-segment-shadow") }
        }
        needsDisplay = true
    }
    private func rotateChevron() {
        let target = glyphRotated ? CGFloat.pi : 0
        let prior = (chevron.presentation() ?? chevron).value(forKeyPath:"transform.rotation.z")
        CATransaction.begin(); CATransaction.setDisableActions(true)
        chevron.setValue(target,forKeyPath:"transform.rotation.z")
        CATransaction.commit()
        if window?.isVisible == true, !isHiddenOrHasHiddenAncestor, !ViewEntrance.reduceMotion {
            let turn = CABasicAnimation(keyPath:"transform.rotation.z"); turn.fromValue = prior; turn.toValue = target
            turn.duration = 0.16; turn.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(turn,to:chevron,key:"harbor-auth-chevron",owner:self)
        } else { chevron.removeAnimation(forKey:"harbor-auth-chevron") }
        needsDisplay = true
    }
    override func viewDidHide() { super.viewDidHide(); ViewEntrance.cancel(in:self) }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { ViewEntrance.cancel(in:self) } }
    override func layout() {
        super.layout()
        if kind == .segment { layer?.shadowPath = CGPath(roundedRect:bounds,cornerWidth:8,cornerHeight:8,transform:nil) }
    }
    override func draw(_ dirtyRect:NSRect) {
        let palette = colorMotion.colors
        guard palette.count == 3 else { return }
        let foreground = palette[1]
        let radius: CGFloat = kind == .menu ? 7 : kind == .eye ? 6 : kind == .primary && joinsSplit ? 0 : 8
        let surface = NSBezierPath(roundedRect:kind == .clipboard ? bounds.insetBy(dx:0.75,dy:0.75) : bounds,
            xRadius:kind == .clipboard ? 7.25 : radius,yRadius:kind == .clipboard ? 7.25 : radius)
        palette[0].setFill(); surface.fill()
        if kind == .clipboard { palette[2].setStroke(); surface.lineWidth = 1.5; surface.stroke() }
        let font = contentFont
        let size = (text as NSString).size(withAttributes:[.font:font])
        let imageWidth: CGFloat = glyph == nil ? 0 : glyph == "chevDown" || kind == .eye ? 13 : 16, gap: CGFloat = glyph != nil && !text.isEmpty ? 6 : 0
        let x = kind == .menu ? 12 : (bounds.width-size.width-imageWidth-gap)/2
        CATransaction.begin(); CATransaction.setDisableActions(true)
        chevron.isHidden = glyph != "chevDown"
        if glyph == "chevDown" {
            chevron.bounds = NSRect(x:0,y:0,width:13,height:13)
            chevron.position = CGPoint(x:x+6.5,y:bounds.midY)
            chevron.contentsScale = window?.backingScaleFactor ?? 2
            chevron.contents = hbIcon("chevDown",size:13,tint:foreground).cgImage(forProposedRect:nil,context:nil,hints:nil)
        }
        CATransaction.commit()
        if let glyph, glyph != "chevDown" {
            let rect = NSRect(x:x,y:(bounds.height-imageWidth)/2,width:imageWidth,height:imageWidth)
            NSGraphicsContext.saveGraphicsState()
            if glyphRotated {
                let rotation = NSAffineTransform()
                rotation.translateX(by:rect.midX,yBy:rect.midY); rotation.rotate(byDegrees:180)
                rotation.translateX(by:-rect.midX,yBy:-rect.midY); rotation.concat()
            }
            hbIcon(glyph,size:imageWidth,tint:foreground).draw(in:rect)
            NSGraphicsContext.restoreGraphicsState()
        }
        (text as NSString).draw(at:NSPoint(x:x+imageWidth+gap,y:(bounds.height-size.height)/2),withAttributes:[.font:font,.foregroundColor:foreground])
    }
}

/// A floating caption covers the border; both secure and revealed editors use
/// native single-line metrics so the eye toggle cannot move the baseline.
final class SSHFloatingField: ModalFieldBox {
    let control: NSControl
    let revealed: NSTextField?
    let eye = SSHFlowButton(L("显示密码"),kind:.eye,glyph:"eyeOff")
    private let captionSurface = NSView()
    private let outline = CAShapeLayer()
    private let focusHalo = CALayer()
    private lazy var focusMotion: ControlColorMotion = {
        let motion = ControlColorMotion(in:self,duration:0.15)
        motion.onUpdate = { [weak self] in self?.paintFocus() }; return motion
    }()
    private let captionLabel = NSTextField(labelWithString:"")
    private(set) var isRevealed = false
    var caption: String { didSet { captionLabel.stringValue = caption; needsLayout = true } }
    init(_ caption: String, control: NSControl, secure: Bool = false) {
        self.caption = caption; self.control = control
        revealed = secure ? NSTextField() : nil
        super.init(frame:.zero)
        focusCornerRadius = 10; focusRingAlpha = 0.12; layer?.borderWidth = 0; layer?.hbBg = "content"
        outline.fillColor = nil; outline.lineWidth = 1.5; layer?.insertSublayer(outline,at:0)
        focusHalo.borderWidth = 2; focusHalo.cornerRadius = 12; layer?.insertSublayer(focusHalo,at:0)
        control.font = .systemFont(ofSize:13.5); control.focusRingType = .none
        if let field = control as? NSTextField { field.isBordered = false; field.drawsBackground = false; field.hbText = "text" }
        if let popup = control as? NSPopUpButton { popup.isBordered = false }
        addSubview(control)
        if let revealed {
            revealed.font = control.font; revealed.isBordered = false; revealed.drawsBackground = false
            revealed.focusRingType = .none; revealed.hbText = "text"; revealed.isHidden = true
            addSubview(revealed); addSubview(eye)
            eye.text = ""; eye.setAccessibilityLabel(L("显示密码")); eye.toolTip = L("显示密码")
            eye.fire = { [weak self] in self?.toggleVisibility() }
        }
        captionLabel.font = .systemFont(ofSize:11.5,weight:.medium)
        captionLabel.stringValue = caption
        captionSurface.wantsLayer = true
        captionSurface.layer?.hbBgResolver = { [weak self] in self?.refreshFocus(animated:false); return Theme.dyn("content").cgColor }
        captionSurface.addSubview(captionLabel); addSubview(captionSurface)
        refreshFocus(animated:false)
    }
    required init?(coder:NSCoder) { nil }
    var activeField: NSTextField? { isRevealed ? revealed : control as? NSTextField }
    var stringValue: String {
        get { activeField?.currentEditor()?.string ?? activeField?.stringValue ?? "" }
        set { (control as? NSTextField)?.stringValue = newValue; revealed?.stringValue = newValue }
    }
    func toggleVisibility() {
        let editor = activeField?.currentEditor() as? NSTextView
        guard editor?.hasMarkedText() != true else { return }
        let value = stringValue, selection = editor?.selectedRange()
        window?.makeFirstResponder(nil)
        stringValue = value; isRevealed.toggle()
        control.isHidden = isRevealed; revealed?.isHidden = !isRevealed
        eye.glyph = isRevealed ? "eye" : "eyeOff"
        let label = isRevealed ? L("隐藏密码") : L("显示密码")
        eye.setAccessibilityLabel(label); eye.toolTip = label
        if let field = activeField {
            window?.makeFirstResponder(field)
            if let selection { (field.currentEditor() as? NSTextView)?.setSelectedRange(selection) }
        }
    }
    override func focusDidChange(_ focused:Bool) { refreshFocus(animated:true) }
    private func refreshFocus(animated:Bool) {
        focusMotion.set([
            isInputFocused ? Theme.blue.color : (Theme.isDark ? Theme.dyn("line") : Theme.RGBA(0xcfd6df).color),
            isInputFocused ? Theme.blue.color : (Theme.isDark ? Theme.dyn("text3") : Theme.RGBA(0x8c95a4).color),
            Theme.blue.color.withAlphaComponent(isInputFocused ? 0.12 : 0)
        ],animated:animated)
    }
    private func paintFocus() {
        let colors = focusMotion.colors; guard colors.count == 3 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        outline.strokeColor = colors[0].cgColor; captionLabel.textColor = colors[1]
        focusHalo.borderColor = colors[2].cgColor
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        outline.path = bounds.width > 1.5 ? CGPath(roundedRect:bounds.insetBy(dx:0.75,dy:0.75),cornerWidth:10,cornerHeight:10,transform:nil) : nil
        focusHalo.frame = bounds.insetBy(dx:-2,dy:-2)
        captionSurface.frame = NSRect(x:12,y:bounds.height-8,width:min(max(0,bounds.width-24),captionLabel.intrinsicContentSize.width+10),height:16)
        layoutSingleLineField(captionLabel,in:NSRect(x:5,y:0,width:max(0,captionSurface.bounds.width-10),height:16))
        let area = NSRect(x:14,y:0,width:max(0,bounds.width-(revealed == nil ? 28 : 54)),height:bounds.height)
        if let field = control as? NSTextField { layoutSingleLineField(field,in:area) }
        else { control.frame = NSRect(x:area.minX,y:(bounds.height-24)/2,width:area.width,height:24) }
        if let revealed { layoutSingleLineField(revealed,in:area); eye.frame = NSRect(x:bounds.width-36,y:(bounds.height-28)/2,width:28,height:28) }

    }
}

final class SSHOnboardingProgress: NSView {
    private(set) var nodes: [NSView] = []
    private let track = NSView(), fill = NSView()
    private var count = 0
    private(set) var current: Int?
    private var failed = false
    override var isFlipped: Bool { true }
    init() {
        super.init(frame:.zero); wantsLayer = true
        track.wantsLayer = true; track.layer?.cornerRadius = 1.5; track.layer?.backgroundColor = Theme.RGBA(0x555c6e).color.cgColor
        fill.wantsLayer = true; fill.layer?.hbBg = "blue"; track.addSubview(fill); addSubview(track)
        setAccessibilityIdentifier("ssh-onboarding-progress")
    }
    required init?(coder:NSCoder) { nil }
    func update(count: Int, current: Int?, failed: Bool = false) {
        self.current = current; self.failed = failed
        if self.count != count {
            self.count = count; nodes.forEach { $0.removeFromSuperview() }; nodes.removeAll()
            let glyphs = count == 2 ? ["user","terminal"] : ["plug","fingerprint","passdots","terminal"]
            for (index,glyph) in glyphs.enumerated() {
                let node = NSView(); node.wantsLayer = true; node.layer?.cornerRadius = 13
                node.addSubview(NSImageView(image:hbIcon(glyph,size:14,tint:.white)))
                node.setAccessibilityIdentifier("ssh-onboarding-node-\(index)")
                addSubview(node); nodes.append(node)
            }
        }
        for (index,node) in nodes.enumerated() {
            guard let layer = node.layer else { continue }
            let color = (failed && index == current ? Theme.red : current.map { index <= $0 } == true ? Theme.blue : Theme.RGBA(0x555c6e)).color.cgColor
            guard layer.backgroundColor != color else { continue }
            let prior = (layer.presentation() ?? layer).backgroundColor
            CATransaction.begin(); CATransaction.setDisableActions(true); layer.backgroundColor = color; CATransaction.commit()
            if window?.isVisible == true, !isHiddenOrHasHiddenAncestor, !ViewEntrance.reduceMotion, prior != nil {
                let change = CABasicAnimation(keyPath:"backgroundColor"); change.fromValue = prior; change.toValue = color
                change.duration = 0.22; change.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
                ViewEntrance.add(change,to:layer,key:"harbor-auth-node",owner:self)
            } else { layer.removeAnimation(forKey:"harbor-auth-node") }
        }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        track.frame = NSRect(x:14,y:12.5,width:max(0,bounds.width-28),height:3)
        let prior = fill.layer?.presentation()?.bounds.width ?? fill.frame.width
        let ratio = count == 4 ? CGFloat(current ?? 0)/3 : 0
        fill.frame = NSRect(x:0,y:0,width:track.bounds.width*ratio,height:3)
        if window?.isVisible == true, abs(prior-fill.frame.width)>0.5, !ViewEntrance.reduceMotion, let layer = fill.layer {
            layer.anchorPoint = NSPoint(x:0,y:0.5); layer.position = NSPoint(x:0,y:1.5)
            let animation = CABasicAnimation(keyPath:"bounds.size.width"); animation.fromValue = prior; animation.toValue = fill.frame.width
            animation.duration = 0.55; animation.timingFunction = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)
            ViewEntrance.add(animation,to:layer,key:"ssh-auth-progress")
        }
        for (index,node) in nodes.enumerated() {
            node.frame = NSRect(x:CGFloat(index)*max(0,bounds.width-26)/CGFloat(max(1,count-1)),y:1,width:26,height:26)
            node.subviews.first?.frame = NSRect(x:6,y:6,width:14,height:14)
        }
    }
}
