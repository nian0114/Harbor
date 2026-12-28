import AppKit
import HarborKit

/// Workspace footer controls have their own metrics and color transitions.
/// The on flag is presentation only; input authorization belongs to Workspace.
final class WorkspaceStatusButton:FocusVisibleButton {
    enum Kind { case broadcast, mini }
    struct Appearance:Equatable {
        let background:Theme.RGBA
        let border:Theme.RGBA
        let foreground:Theme.RGBA
    }
    let kind:Kind
    let glyph:String
    private let label=WorkspaceChromeLabel(labelWithString:"")
    private var theme=TermTheme.for("harbor"),hovering=false
    var isOn=false { didSet { if isOn != oldValue { refresh() } } }
    private let motionClock: () -> TimeInterval
    private lazy var colorMotion:ControlColorMotion = {
        let motion=ControlColorMotion(in:self,duration:transitionDuration,reducedMotion:.preserve,clock:motionClock)
        motion.onUpdate = { [weak self] in self?.paint() };return motion
    }()
    var transitionDuration:TimeInterval { kind == .broadcast ? 0.15 : 0.14 }
    var isColorAnimating:Bool { colorMotion.isAnimating }
    var contentFont:NSFont { label.font! }
    var contentIconSize:CGFloat { 13 }
    var titleText:String { label.stringValue }
    private var padding:CGFloat { kind == .broadcast ? 10 : 8 }
    private var gap:CGFloat { kind == .broadcast ? 6 : 4 }
    override var alignmentRectInsets:NSEdgeInsets { NSEdgeInsetsZero }
    override var intrinsicContentSize:NSSize {
        NSSize(width:2+padding*2+contentIconSize+gap+label.naturalWidth,height:22)
    }
    override var isEnabled:Bool { didSet { if !isEnabled { clearFeedback() } } }

    init(_ text:String,icon:String,kind:Kind,target:AnyObject?,action:Selector,
         motionClock:@escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.motionClock = motionClock
        self.kind=kind;glyph=icon
        super.init(frame:.zero)
        self.target=target;self.action=action
        isBordered=false;bezelStyle = .regularSquare;wantsLayer=true
        (cell as? NSButtonCell)?.highlightsBy=[]
        focusRingType = .exterior
        setAccessibilityElement(true);setAccessibilityRole(.button)
        label.font=NSFont(name:kind == .broadcast ? "Arial-BoldMT" : "ArialMT",size:11)
            ?? .systemFont(ofSize:11,weight:kind == .broadcast ? .semibold : .regular)
        label.explicitFallbackFont=NSFont(name:kind == .broadcast ? "PingFangSC-Semibold" : "PingFangSC-Regular",size:11)
        label.usesGrayscaleAntialiasing=true;addSubview(label);font=label.font
        layer?.cornerRadius=kind == .broadcast ? 6 : 5;layer?.borderWidth=1
        translatesAutoresizingMaskIntoConstraints=false
        heightAnchor.constraint(equalToConstant:22).isActive=true
        setContentCompressionResistancePriority(.required,for:.horizontal)
        setContentHuggingPriority(.required,for:.horizontal)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
        setContent(text);refresh()
    }
    required init?(coder:NSCoder) { fatalError() }
    func setContent(_ text:String) {
        title=text;label.stringValue=text;setAccessibilityLabel(text)
        invalidateIntrinsicContentSize();superview?.needsLayout=true;needsLayout=true
    }
    func applyTheme(_ value:TermTheme) { theme=value;refresh() }
    var visualStyle:Appearance {
        if kind == .broadcast {
            if isOn {
                func mix(_ base:Theme.RGBA,_ amount:Double)->Theme.RGBA {
                    .init(r:theme.cursor.r*amount+base.r*(1-amount),
                          g:theme.cursor.g*amount+base.g*(1-amount),
                          b:theme.cursor.b*amount+base.b*(1-amount))
                }
                return Appearance(background:mix(theme.bg,0.18),border:mix(theme.border,0.46),foreground:theme.cursor)
            }
            return Appearance(background:hovering ? theme.border : theme.line,border:theme.border,
                              foreground:hovering ? theme.fg : theme.title)
        }
        return Appearance(background:hovering ? theme.line : .init(0,0),border:hovering ? theme.border : .init(0,0),
                          foreground:hovering ? theme.fg : theme.muted)
    }
    private func refresh(animated:Bool=true) {
        let style=visualStyle
        // Only .on's two color-mix endpoints are modern. Ordinary hover and
        // foreground retain legacy sRGB interpolation on the same ease clock.
        let space:ControlColorMotion.ColorSpace = kind == .broadcast && isOn ? .oklab : .sRGB
        colorMotion.set([style.background.color,style.border.color,style.foreground.color],animated:animated,
                        interpolationSpaces:[space,space,.sRGB])
        paint()
    }
    private func paint() {
        let colors=colorMotion.colors;guard colors.count==3 else { return }
        CATransaction.begin();CATransaction.setDisableActions(true)
        layer?.backgroundColor=colors[0].cgColor;layer?.borderColor=colors[1].cgColor
        label.textColor=colors[2];CATransaction.commit();label.needsDisplay=true;needsDisplay=true
    }
    override func layout() {
        super.layout()
        let x=1+padding+contentIconSize+gap
        let available=max(0,bounds.width-x-padding-1)
        // Auto Layout snaps the button width to backing pixels. Do not turn
        // a subpixel rounding loss into a whole-word ellipsis on the count.
        let slack=0.5/max(1,window?.backingScaleFactor ?? 1)
        let width=label.naturalWidth-available <= slack ? max(available,label.naturalWidth) : available
        label.frame=NSRect(x:x,y:0,width:width,height:max(0,bounds.height))
    }
    override func draw(_ dirtyRect:NSRect) {
        let color=colorMotion.colors.last ?? visualStyle.foreground.color
        hbIcon(glyph,size:contentIconSize,tint:color).draw(in:NSRect(x:1+padding,y:(bounds.height-contentIconSize)/2,width:contentIconSize,height:contentIconSize))
    }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect:bounds,xRadius:kind == .broadcast ? 6 : 5,yRadius:kind == .broadcast ? 6 : 5).fill()
    }
    override var focusRingMaskBounds:NSRect { bounds }
    override var acceptsFirstResponder:Bool { isEnabled && !isHiddenOrHasHiddenAncestor }
    override func accessibilityPerformPress()->Bool {
        guard isEnabled,!isHiddenOrHasHiddenAncestor else { return false }
        performClick(nil);return true
    }
    override func resetCursorRects() { super.resetCursorRects();addCursorRect(bounds,cursor:.pointingHand) }
    override func mouseEntered(with event:NSEvent) { if isEnabled { hovering=true;refresh() } }
    override func mouseExited(with event:NSEvent) { hovering=false;refresh() }
    override func viewDidHide() { super.viewDidHide();clearFeedback() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow();if window == nil { clearFeedback() } }
    private func clearFeedback() { hovering=false;refresh(animated:false) }
}
