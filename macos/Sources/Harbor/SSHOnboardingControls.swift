import AppKit
import CoreText
import HarborKit

/// The split menu uses the same skin-aware shadow as other custom overlays.
final class SSHFlowMenuSurface: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame); wantsLayer = true
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false
        layer?.cornerRadius = 10; layer?.borderWidth = 1; layer?.hbBorder = "overlayBorder"
        layer?.hbBg = "card"
        vApplyPopupShadow(self, radius: 10)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        vUpdatePopupShadow(self, radius: 10)
    }
}

final class SSHFlowButton: FocusVisibleButton {
    enum Kind { case plain, primary, ghost, segment, menu, clipboard, eye }
    var kind: Kind = .plain { didSet { restyle(animated:false); window?.invalidateCursorRects(for: self) } }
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
    var contentFont: NSFont {
        // The reference's native HTML menu button resolves to Arial, whose
        // Latin line box differs from SF. Other onboarding buttons keep SF.
        if kind == .menu, let font = NSFont(name:"Arial",size:13) { return font }
        if kind == .clipboard { return ClipboardButtonTypography.font }
        return .systemFont(ofSize:kind == .clipboard ? 12.5 : 13,
            weight:kind == .primary || kind == .segment || kind == .clipboard ? .semibold : .medium)
    }
    var measuredWidth: CGFloat { ceil((text as NSString).size(withAttributes:[.font:contentFont]).width) + (glyph == nil ? 0 : text.isEmpty ? 16 : 22) + (kind == .menu ? 24 : 30) }
    private var menuLineBox: (height:CGFloat,descent:CGFloat) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:[.font:contentFont]))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        CTLineGetTypographicBounds(line,&ascent,&descent,nil)
        // Include the shaped fallback runs: 15pt Latin or 18pt CJK at 13pt.
        return (ascent.rounded()+descent.rounded(),descent.rounded())
    }
    var menuHeight: CGFloat { menuLineBox.height + 16 }
    @objc private func activate() { guard isEnabled else { return }; fire?() }
    override func keyDown(with event:NSEvent) {
        guard event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { super.keyDown(with:event); return }
        if [36,76,49].contains(event.keyCode) { performClick(nil) }
        else if [123,124,125].contains(event.keyCode), let onArrow { onArrow() }
        else { super.keyDown(with:event) }
    }
    override func mouseEntered(with event:NSEvent) {
        guard isEnabled else { return }
        hovering = true; restyle(animated:true)
    }
    override func mouseExited(with event:NSEvent) { hovering = false; restyle(animated:true) }
    override var isEnabled: Bool {
        didSet { if !isEnabled { hovering = false }; restyle(animated:false); window?.invalidateCursorRects(for: self) }
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        if kind == .clipboard, isEnabled { addCursorRect(visibleRect, cursor: .pointingHand) }
    }
    private func restyle(animated:Bool) {
        let foreground: NSColor
        let background: NSColor
        let hovering = self.hovering && isEnabled
        switch kind {
        case .primary:
            foreground = .white
            background = hovering ? Theme.primaryHover.color : Theme.blue.color
        case .ghost: foreground = Theme.dyn("text2"); background = hovering ? Theme.btn.color : .clear
        case .plain: foreground = Theme.dyn("text"); background = hovering ? Theme.btnHover.color : Theme.btn.color
        case .segment:
            foreground = selected ? Theme.blue.color : Theme.dyn(hovering ? "text" : "text2")
            background = selected ? Theme.dyn("card") : .clear
        case .eye:
            foreground = Theme.dyn(hovering ? "text" : "text3")
            background = hovering ? Theme.hover.color : .clear
        case .menu: foreground = Theme.dyn("text"); background = hovering ? (Theme.isDark ? Theme.hover.color : Theme.hover.color) : .clear
        case .clipboard:
            foreground = Theme.color(selected ? "bluePillFg" : hovering ? "text" : "text2")
            background = Theme.color(selected ? "bluePillBg" : "subtle")
        }
        colorMotion.set([background,foreground,
                         kind == .clipboard ? Theme.color(selected ? "blue" : hovering ? "lineStrong" : "line") : .clear],animated:animated)
        if kind == .segment, let layer {
            let from = (layer.presentation() ?? layer).shadowColor
            let shadow = vSurfaceShadow(flipped: isFlipped)
            if !selected { shadow.shadowColor = (shadow.shadowColor as? NSColor)?.withAlphaComponent(0) }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            self.shadow = shadow
            layer.shadowColor = (shadow.shadowColor as? NSColor)?.cgColor
            layer.shadowOpacity = 1; layer.shadowRadius = shadow.shadowBlurRadius; layer.shadowOffset = shadow.shadowOffset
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
    override func viewDidHide() {
        super.viewDidHide(); hovering = false; restyle(animated:false)
        ViewEntrance.cancel(in:self)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            hovering = false; restyle(animated:false); ViewEntrance.cancel(in:self)
        }
    }
    override func layout() {
        super.layout()
        if kind == .segment { layer?.shadowPath = CGPath(roundedRect:bounds,cornerWidth:8,cornerHeight:8,transform:nil) }
        noteFocusRingMaskChanged()
    }
    private var surfaceRadius: CGFloat { kind == .menu ? 7 : kind == .eye ? 6 : kind == .primary && joinsSplit ? 0 : 8 }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect:bounds,xRadius:surfaceRadius,yRadius:surfaceRadius).fill()
    }
    override func draw(_ dirtyRect:NSRect) {
        let palette = colorMotion.colors
        guard palette.count == 3 else { return }
        let foreground = palette[1]
        let radius = surfaceRadius
        let border = ClipboardButtonTypography.borderWidth(in: self)
        let surface = NSBezierPath(roundedRect:kind == .clipboard ? bounds.insetBy(dx:border/2,dy:border/2) : bounds,
            xRadius:kind == .clipboard ? radius-border/2 : radius,yRadius:kind == .clipboard ? radius-border/2 : radius)
        palette[0].setFill(); surface.fill()
        if kind == .clipboard { palette[2].setStroke(); surface.lineWidth = border; surface.stroke() }
        if kind == .clipboard {
            ClipboardButtonTypography.draw(text, in: self, color: foreground)
            return
        }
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
        if kind == .menu, let context = NSGraphicsContext.current?.cgContext {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:[.font:font,.foregroundColor:foreground]))
            let box = menuLineBox
            context.saveGState()
            if isFlipped { context.translateBy(x:0,y:bounds.height); context.scaleBy(x:1,y:-1) }
            context.textMatrix = .identity
            context.textPosition = CGPoint(x:x+imageWidth+gap,y:(bounds.height-box.height)/2+box.descent)
            CTLineDraw(line,context)
            context.restoreGState()
        } else {
            (text as NSString).draw(at:NSPoint(x:x+imageWidth+gap,y:(bounds.height-size.height)/2),withAttributes:[.font:font,.foregroundColor:foreground])
        }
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
    var hasError = false { didSet { refreshFocus(animated:true) } }
    private(set) var isRevealed = false
    var caption: String { didSet { captionLabel.stringValue = caption; needsLayout = true } }
    init(_ caption: String, control: NSControl, secure: Bool = false) {
        self.caption = caption; self.control = control
        revealed = secure ? NSTextField() : nil
        super.init(frame:.zero)
        focusCornerRadius = 10; layer?.borderWidth = 0; layer?.hbBg = "content"
        outline.fillColor = nil; outline.lineWidth = 1.5; layer?.insertSublayer(outline,at:0)
        focusHalo.name = "ssh-field-focus-halo"
        focusHalo.borderWidth = 3; focusHalo.cornerRadius = 13; layer?.insertSublayer(focusHalo,at:0)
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
    /// A new connection must never inherit a revealed password editor. Unlike
    /// the eye action, reset does not move focus or preserve an input selection.
    func resetSecret() {
        if let editor = activeField?.currentEditor() as? NSTextView {
            editor.unmarkText(); window?.makeFirstResponder(nil)
        }
        stringValue = ""; isRevealed = false
        control.isHidden = false; revealed?.isHidden = true
        eye.glyph = "eyeOff"
        eye.setAccessibilityLabel(L("显示密码")); eye.toolTip = L("显示密码")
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
            isInputFocused ? Theme.blue.color : (hasError ? Theme.RGBA(0xe5484d).color.withAlphaComponent(0.65) : Theme.c("lineStrong").color),
            isInputFocused ? Theme.blue.color : (hasError ? Theme.c("pillErrFg").color : Theme.text3.color),
            Theme.c("accentRing").color.withAlphaComponent(isInputFocused ? Theme.c("accentRing").a : 0)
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
        focusHalo.frame = bounds.insetBy(dx:-3,dy:-3)
        captionSurface.frame = NSRect(x:12,y:bounds.height-8,width:min(max(0,bounds.width-24),captionLabel.intrinsicContentSize.width+10),height:16)
        layoutSingleLineField(captionLabel,in:NSRect(x:5,y:0,width:max(0,captionSurface.bounds.width-10),height:16))
        let area = NSRect(x:14,y:0,width:max(0,bounds.width-(revealed == nil ? 28 : 54)),height:bounds.height)
        if let field = control as? NSTextField { layoutSingleLineField(field,in:area) }
        else { control.frame = NSRect(x:area.minX,y:(bounds.height-24)/2,width:area.width,height:24) }
        if let revealed { layoutSingleLineField(revealed,in:area); eye.frame = NSRect(x:bounds.width-36,y:(bounds.height-28)/2,width:28,height:28) }

    }
}
