import AppKit
import HarborKit

/// Pane actions have their own compact, transparent style. Keep native button
/// dispatch and accessibility while drawing the reference's actual13pt SVG:
/// the later .ic.sm rule overrides .pane-act .ic's declared15pt size.
final class WorkspacePaneAction: FocusVisibleButton, TactileTarget, KeyboardFocusAppearance {
    struct Appearance {
        let foreground: Theme.RGBA
        let opacity: CGFloat
    }
    let glyph: String
    let isClose: Bool
    var mode: TBtn.Mode = .plain { didSet { if mode != oldValue { refresh() } } }
    var inheritedForeground = TermTheme.for("harbor").title { didSet { if inheritedForeground != oldValue { refresh() } } }
    var broadcasting = false { didSet { if broadcasting != oldValue { refresh() } } }
    private var theme = TermTheme.for("harbor"), hovering = false, keyboardFocus = false
    private let outline = CAShapeLayer()
    private lazy var colorMotion = ControlColorMotion(in:self,duration:0.14,reducedMotion:.preserve)
    var tactileStyle: TactileStyle { .paneAction }
    var contentIconSize: CGFloat { 13 }
    override var intrinsicContentSize: NSSize { NSSize(width:20,height:20) }
    override var isEnabled: Bool { didSet { if !isEnabled { clearFeedback() } } }

    init(icon:String,isClose:Bool = false,target:AnyObject?,action:Selector) {
        glyph = icon; self.isClose = isClose
        super.init(frame:.zero)
        self.target = target; self.action = action
        title = ""; isBordered = false; bezelStyle = .regularSquare; wantsLayer = true
        setAccessibilityElement(true); setAccessibilityRole(.button)
        focusRingType = .none; layer?.cornerRadius = 4; layer?.masksToBounds = false
        layer?.backgroundColor = NSColor.clear.cgColor
        (cell as? NSButtonCell)?.highlightsBy = []
        outline.name = "pane-action-focus"; outline.fillColor = nil; outline.lineWidth = 1.5; outline.isHidden = true
        layer?.addSublayer(outline)
        layer?.hbBgResolver = { [weak self] in self?.refresh(); return NSColor.clear.cgColor }
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
        setContentHuggingPriority(.required,for:.horizontal)
        setContentCompressionResistancePriority(.required,for:.horizontal)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant:20),heightAnchor.constraint(equalToConstant:20)])
        refresh()
    }
    required init?(coder:NSCoder) { fatalError() }
    func applyTheme(_ value:TermTheme) { theme = value; refresh() }
    var visualStyle: Appearance {
        let color: Theme.RGBA
        if hovering && isClose { color = .init(0xff7b72) }
        else if hovering && broadcasting { color = theme.cursor }
        else if mode == .on { color = theme.cursor }
        else if mode == .share { color = .init(0x5ca8ff) }
        else if hovering { color = theme.fg }
        else { color = inheritedForeground }
        return Appearance(foreground:color,opacity:hovering || showsKeyboardFocus || mode == .on || mode == .share ? 1 : 0.78)
    }
    private var showsKeyboardFocus: Bool { keyboardFocus && KeyboardFocusVisibility.isVisible(in: window) }
    func refreshKeyboardFocusAppearance() { refresh(animated: false) }
    private func refresh(animated:Bool = true) {
        let style = visualStyle
        colorMotion.set([style.foreground.color],animated:animated)
        let from = layer?.presentation()?.opacity ?? layer?.opacity ?? Float(alphaValue)
        let opacityChanged = abs(Float(alphaValue)-Float(style.opacity)) > 0.0001
        let animate = animated && window?.isVisible == true && !isHiddenOrHasHiddenAncestor
        CATransaction.begin(); CATransaction.setDisableActions(true)
        alphaValue = style.opacity
        outline.strokeColor = Theme.blue.color.cgColor; outline.isHidden = !showsKeyboardFocus
        CATransaction.commit()
        if animate, opacityChanged, let layer {
            let fade = CABasicAnimation(keyPath:"opacity"); fade.fromValue = from; fade.toValue = style.opacity
            fade.duration = 0.14; fade.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(fade,to:layer,key:"pane-action-opacity",owner:self,reducedMotion:.preserve)
        } else if !animate { layer?.removeAnimation(forKey:"pane-action-opacity") }
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        outline.frame = bounds
        outline.path = CGPath(roundedRect:bounds.insetBy(dx:-2.75,dy:-2.75),cornerWidth:6.75,cornerHeight:6.75,transform:nil)
        CATransaction.commit()
    }
    override func draw(_ dirtyRect:NSRect) {
        let color = colorMotion.colors.first ?? visualStyle.foreground.color
        hbIcon(glyph,size:13,tint:color).draw(in:NSRect(x:(bounds.width-13)/2,y:(bounds.height-13)/2,width:13,height:13))
    }
    override func resetCursorRects() { super.resetCursorRects(); addCursorRect(bounds,cursor:.pointingHand) }
    override func mouseEntered(with event:NSEvent) { guard isEnabled else { return }; hovering = true; refresh() }
    override func mouseExited(with event:NSEvent) { hovering = false; refresh() }
    override var acceptsFirstResponder: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }
    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        keyboardFocus = true; refresh(); return true
    }
    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        keyboardFocus = false; refresh(); return true
    }
    override func mouseDown(with event:NSEvent) { keyboardFocus = false; refresh(); super.mouseDown(with:event) }
    override func viewDidHide() { super.viewDidHide(); clearFeedback() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { clearFeedback() } }
    private func clearFeedback() {
        hovering = false; keyboardFocus = false; refresh(animated:false)
        layer?.removeAnimation(forKey:"pane-action-opacity"); TactileFeedback.forView(self)?.finish()
    }
}
