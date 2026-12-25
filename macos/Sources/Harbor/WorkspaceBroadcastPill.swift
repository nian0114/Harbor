import AppKit
import HarborKit

/// A compact text control, separate from toolbar buttons and their press scale.
/// Presentation never changes the authorized broadcast scope.
final class WorkspaceBroadcastPill: FocusVisibleButton {
    private let text = WorkspaceChromeLabel(labelWithString:"")
    private var theme = TermTheme.for("harbor"), hovering = false
    private lazy var colorMotion: ControlColorMotion = {
        let motion = ControlColorMotion(in:self,duration:0.15,reducedMotion:.preserve)
        motion.onUpdate = { [weak self] in self?.paint() }; return motion
    }()
    var included = true { didSet { if included != oldValue { updateText(); refresh() } } }
    var contentFont: NSFont { text.font! }
    var foreground: Theme.RGBA { included ? theme.cursor : hovering ? theme.title : theme.muted }
    override var intrinsicContentSize: NSSize { NSSize(width:text.naturalWidth+4,height:text.intrinsicContentSize.height) }
    override var isHidden: Bool { didSet { if isHidden != oldValue { superview?.needsLayout = true } } }

    init(target:AnyObject?,action:Selector) {
        super.init(frame:.zero)
        self.target = target; self.action = action
        isBordered = false; bezelStyle = .regularSquare; wantsLayer = true; focusRingType = .exterior
        (cell as? NSButtonCell)?.highlightsBy = []
        setAccessibilityElement(true); setAccessibilityRole(.button)
        text.font = NSFont(name:"Arial-BoldMT",size:11.5) ?? .systemFont(ofSize:11.5,weight:.semibold)
        text.explicitFallbackFont = CJKFontFallback.face(weight: 700, size: 11.5)
        text.usesGrayscaleAntialiasing = true
        addSubview(text)
        layer?.hbBgResolver = { [weak self] in self?.refresh(); return NSColor.clear.cgColor }
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
        updateText(); refresh()
    }
    required init?(coder:NSCoder) { fatalError() }
    func applyTheme(_ value:TermTheme) { theme = value; refresh() }
    private func updateText() {
        title = included ? "● "+L("广播中") : L("已排除")
        text.stringValue = title
        setAccessibilityLabel(included ? L("广播中") : L("已排除"))
        toolTip = included ? L("点击排除此分屏（不接收广播）") : L("点击恢复接收键盘广播")
        invalidateIntrinsicContentSize(); superview?.needsLayout = true; needsLayout = true
    }
    private func paint() { text.textColor = colorMotion.colors.first ?? foreground.color; text.needsDisplay = true }
    private func refresh() {
        colorMotion.set([foreground.color],animated:true)
        let opacity:CGFloat = hovering ? 1 : 0.92
        let changed = abs(alphaValue-opacity)>0.0001
        let from = layer?.presentation()?.opacity ?? Float(alphaValue)
        let animate = window?.isVisible == true && !isHiddenOrHasHiddenAncestor
        CATransaction.begin(); CATransaction.setDisableActions(true); alphaValue = opacity; CATransaction.commit()
        if animate,changed,let layer {
            let fade = CABasicAnimation(keyPath:"opacity"); fade.fromValue = from; fade.toValue = opacity
            fade.duration = 0.15; fade.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(fade,to:layer,key:"pane-pill-opacity",owner:self,reducedMotion:.preserve)
        } else if !animate { layer?.removeAnimation(forKey:"pane-pill-opacity") }
        paint()
    }
    override func layout() {
        super.layout()
        guard bounds.width>4,bounds.height>0 else { text.frame = .zero; return }
        text.frame = bounds.insetBy(dx:2,dy:0)
    }
    override func draw(_ dirtyRect:NSRect) {}
    override func drawFocusRingMask() { bounds.fill() }
    override var focusRingMaskBounds: NSRect { bounds }
    override func resetCursorRects() { super.resetCursorRects(); addCursorRect(bounds,cursor:.pointingHand) }
    override func mouseEntered(with event:NSEvent) { hovering = true; refresh() }
    override func mouseExited(with event:NSEvent) { hovering = false; refresh() }
    override func viewDidHide() { super.viewDidHide(); hovering = false; refresh() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { hovering = false; refresh() } }
}
