import AppKit
import CHarbor
import HarborKit

/// Live terminal chrome from prototype 99ea8d6: pane tree and status bar.
/// Single terminal tabs have no header; Workspaces retain their pane chrome,
/// including a lone picker and the session later installed in that slot.
/// Broadcast keeps the existing target scope, busy confirmation and input routing.

/// 输入镜像事件（对齐 hb_terminal_mirror_event）：
/// 源 pane 的键/字符/粘贴/裸字节 → 广播期转发给其它 pane 的 session。
enum MirrorEv {
    case key(Int32, Int32)            // hb_key raw + mods
    case unichar(UInt32, Int32)
    case paste(String)
    case raw(Data)
}

/// Native dragging keeps terminal selection out of the resize tracking loop.
/// The visible divider and its hit region are both the reference's 6pt gap.
final class WsSplitView: NSSplitView, NSViewToolTipOwner {
    override var dividerThickness: CGFloat { 6 }
    override var dividerColor: NSColor { .clear }
    var reset: (() -> Void)?
    private var positioning = false
    var editingDivider: Bool { dragging || positioning }
    override func setPosition(_ position: CGFloat, ofDividerAt index: Int) {
        let previous = positioning
        positioning = true
        defer { positioning = previous }
        super.setPosition(position, ofDividerAt:index)
    }
    private var hovering = false, dragging = false
    private var dividerTracking: NSTrackingArea?
    var dividerToolTipTag:NSView.ToolTipTag? { dividerHint.tag }
    private lazy var dividerHint:ScopedToolTip = {
        let hint = ScopedToolTip(in:self)
        hint.textAt = { _ in L("拖动调整分屏比例 · 双击恢复 50%") }
        hint.region = { [weak self] in self?.dividerRect ?? .zero }
        hint.enabled = { [weak self] in self?.dragging == false }
        return hint
    }()
    private var feedbackRect:NSRect = .zero
    private var resizeObserver:NSObjectProtocol?
    private lazy var colorMotion = ControlColorMotion(in:self,duration:0.16,reducedMotion:.preserve)
    override init(frame:NSRect) {
        super.init(frame:frame); wantsLayer = true
        resizeObserver = NotificationCenter.default.addObserver(forName:NSSplitView.didResizeSubviewsNotification,object:self,queue:.main) { [weak self] _ in
            self?.updateDividerFeedback()
        }
        layer?.hbBgResolver = { [weak self] in self?.refresh(animated:true); return NSColor.clear.cgColor }
        refresh(animated:false)
    }
    required init?(coder:NSCoder) { nil }
    deinit { if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) } }
    private var dividerRect: NSRect {
        guard let first = arrangedSubviews.first, arrangedSubviews.count == 2 else { return .zero }
        return isVertical ? NSRect(x:first.frame.maxX,y:0,width:6,height:bounds.height)
                          : NSRect(x:0,y:first.frame.maxY,width:bounds.width,height:6)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateDividerFeedback()
    }
    private func clearDividerFeedback() {
        if let dividerTracking { removeTrackingArea(dividerTracking); self.dividerTracking = nil }
        dividerHint.remove()
        feedbackRect = .zero
    }
    private func updateDividerFeedback() {
        let rect = dividerRect.intersection(visibleRect)
        guard window != nil,!isHiddenOrHasHiddenAncestor,!rect.isNull,!rect.isEmpty else { clearDividerFeedback();return }
        guard rect != feedbackRect else { dividerHint.update();return }
        clearDividerFeedback(); feedbackRect = rect
        let area = NSTrackingArea(rect:rect,options:[.mouseEnteredAndExited,.activeAlways],owner:self,userInfo:nil)
        dividerTracking = area; addTrackingArea(area)
        dividerHint.update()
        window?.invalidateCursorRects(for:self)
    }
    func view(_ view:NSView,stringForToolTip tag:NSView.ToolTipTag,point:NSPoint,userData:UnsafeMutableRawPointer?) -> String {
        dividerHint.view(view,stringForToolTip:tag,point:point,userData:userData)
    }
    override func layout() { super.layout(); updateDividerFeedback() }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(dividerRect,cursor:isVertical ? .resizeLeftRight : .resizeUpDown)
    }
    private func refresh(animated:Bool) {
        colorMotion.set([Theme.blue.color.withAlphaComponent(hovering || dragging ? 1 : 0)],animated:animated)
        needsDisplay = true
    }
    override func drawDivider(in rect:NSRect) {
        guard let color = colorMotion.colors.first else { return }
        let active = hovering || dragging
        let grip = isVertical
            ? NSRect(x:rect.midX-1,y:rect.midY-(active ? rect.height*0.6 : 34)/2,width:2,height:active ? rect.height*0.6 : 34)
            : NSRect(x:rect.midX-(active ? rect.width*0.6 : 34)/2,y:rect.midY-1,width:active ? rect.width*0.6 : 34,height:2)
        // CSS scales the declared 3pt radius down to 1pt on the 2pt axis.
        let radius = min(3,min(grip.width,grip.height)/2)
        color.setFill(); NSBezierPath(roundedRect:grip,xRadius:radius,yRadius:radius).fill()
    }
    override func mouseEntered(with event:NSEvent) {
        hovering = dividerRect.contains(convert(event.locationInWindow,from:nil)); refresh(animated:true)
    }
    override func mouseExited(with event:NSEvent) { hovering = false; refresh(animated:true) }
    override func viewDidHide() { super.viewDidHide(); clearDividerFeedback(); hovering = false; dragging = false; refresh(animated:false) }
    override func viewDidUnhide() { super.viewDidUnhide(); updateDividerFeedback() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { clearDividerFeedback(); hovering = false; dragging = false; refresh(animated:false) }
        else { updateDividerFeedback() }
    }
    override func mouseDown(with event:NSEvent) {
        let p = convert(event.locationInWindow,from:nil)
        guard dividerRect.contains(p) else { super.mouseDown(with:event); return }
        if event.clickCount == 2 { reset?(); return }
        dragging = true;dividerHint.remove();refresh(animated:true)
        defer {
            dragging = false
            dividerHint.update()
            hovering = window.map { $0.isVisible && dividerRect.contains(convert($0.mouseLocationOutsideOfEventStream,from:nil)) } ?? false
            refresh(animated:true)
        }
        super.mouseDown(with:event)
    }
}

private final class WorkspacePaneActions: NSStackView {
    var allowsInteraction = false
    override func hitTest(_ point:NSPoint) -> NSView? { allowsInteraction ? super.hitTest(point) : nil }
}

/// A stroke inside the pane border, without changing layout or input hit testing.
final class WorkspacePaneView: NSView {
    private let broadcastInset = CAShapeLayer()
    private var insetSpread: CGFloat = 0
    private let focusPulse = WorkspaceFocusPulse()
    private let dragSourceBorder = CAShapeLayer()
    private(set) var isDragSource = false
    override var isHidden: Bool { didSet { if isHidden { cancelDragPresentation() } } }
    private var hovering = false
    private var windowObserver: NSObjectProtocol?
    private var pendingActionsHide: DispatchWorkItem?
    private var actionsVisible = false
    private var appearanceState = (theme:TermTheme.for("harbor"),focused:false,membership:WorkspacePaneAppearance.Membership.none,single:true)
    weak var titleLabel: NSTextField? { didSet { updateBorder() } }
    weak var titleIcon: NSImageView? { didSet { updateBorder() } }
    var titleGlyph = "terminal" { didSet { if titleGlyph != oldValue { updateBorder() } } }
    private lazy var borderMotion: ControlColorMotion = {
        let motion = ControlColorMotion(in:self,duration:0.18)
        motion.onUpdate = { [weak self] in self?.paintBorder() }; return motion
    }()
    weak var actionGroup: NSStackView? {
        didSet {
            actionGroup?.wantsLayer = true; actionGroup?.alphaValue = 0; actionGroup?.isHidden = true
            actionGroup?.layer?.transform = CATransform3DMakeTranslation(3,0,0)
            gateActions(false); updateActions()
        }
    }
    var signalColor: Theme.RGBA { appearanceState.theme.cursor }
    var isBroadcastTarget: Bool { !appearanceState.single && appearanceState.membership == .target }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.hbBgResolver = { [weak self] in self?.updateBorder(); return NSColor.clear.cgColor }
        broadcastInset.name = "workspace-broadcast-inset"
        broadcastInset.fillColor = nil; broadcastInset.lineWidth = 0
        dragSourceBorder.name = "workspace-drag-source";dragSourceBorder.fillColor = nil;dragSourceBorder.isHidden = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited,.activeAlways,.inVisibleRect], owner: self,userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { pendingActionsHide?.cancel(); if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) } }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }; windowObserver = nil
        if let window {
            windowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: window, queue: .main) { [weak self] _ in self?.updateActions() }
        } else { hovering = false; cancelDragPresentation(); updateActions(); ViewEntrance.cancel(in:self) }
    }
    override func viewDidHide() { super.viewDidHide(); hovering = false; cancelDragPresentation(); updateActions(); ViewEntrance.cancel(in:self) }
    override func viewWillMove(toSuperview newSuperview:NSView?) {
        if newSuperview == nil { cancelDragPresentation() }
        super.viewWillMove(toSuperview:newSuperview)
    }
    private func cancelDragPresentation() {
        setDragSource(false)
        subviews.compactMap { $0 as? WorkspacePaneHeader }.first?.cancelDragTracking()
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; updateActions() }
    override func mouseExited(with event: NSEvent) { hovering = false; updateActions() }
    private func gateActions(_ enabled:Bool) {
        (actionGroup as? WorkspacePaneActions)?.allowsInteraction = enabled
        actionGroup?.arrangedSubviews.compactMap { $0 as? NSButton }.forEach { $0.isEnabled = enabled }
    }
    func updateActions() {
        guard let group = actionGroup else { return }
        let responder = window?.firstResponder as? NSView
        let focused = responder === group.superview || responder?.isDescendant(of:group) == true
        let visible = !isHiddenOrHasHiddenAncestor && (hovering || focused)
        guard visible != actionsVisible else { return }
        actionsVisible = visible; pendingActionsHide?.cancel(); pendingActionsHide = nil
        gateActions(visible)
        if visible { group.isHidden = false }
        let animate = window?.isVisible == true && !isHiddenOrHasHiddenAncestor
        if let layer = group.layer {
            let alpha = layer.presentation()?.opacity ?? layer.opacity
            let transform = layer.presentation()?.transform ?? layer.transform
            CATransaction.begin(); CATransaction.setDisableActions(true)
            group.alphaValue = visible ? 1 : 0
            layer.transform = CATransform3DMakeTranslation(visible ? 0 : 3,0,0)
            CATransaction.commit()
            if animate {
                let fade = CABasicAnimation(keyPath:"opacity"); fade.fromValue = alpha; fade.toValue = layer.opacity
                let movement = CABasicAnimation(keyPath:"transform"); movement.fromValue = transform; movement.toValue = layer.transform
                let transition = CAAnimationGroup(); transition.animations = [fade,movement]; transition.duration = 0.16
                transition.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
                ViewEntrance.add(transition,to:layer,key:"harbor-actions",owner:self,reducedMotion:.preserve)
            } else { layer.removeAnimation(forKey:"harbor-actions") }
        }
        if !visible {
            if animate {
                let hide = DispatchWorkItem { [weak self,weak group] in
                    guard let self,!self.actionsVisible else { return }; group?.isHidden = true; self.pendingActionsHide = nil
                }
                pendingActionsHide = hide; DispatchQueue.main.asyncAfter(deadline:.now()+0.16,execute:hide)
            } else { group.isHidden = true }
        }
    }
    func configureAppearance(theme:TermTheme,focused:Bool,membership:WorkspacePaneAppearance.Membership,single:Bool) {
        appearanceState = (theme,focused,membership,single)
        updateBorder(); needsLayout = true
    }
    func setDragSource(_ value:Bool) {
        guard isDragSource != value else { return }
        isDragSource = value;updateBorder();needsLayout = true
    }
    private func updateBorder() {
        let state = appearanceState
        let style = WorkspacePaneAppearance.resolve(theme:state.theme,accent:Theme.blue,
            focused:state.focused,membership:state.membership,single:state.single,dragging:isDragSource)
        let mixedBorder = !state.single && !isDragSource && state.membership != .excluded
            && (state.focused || state.membership == .target)
        let mixedInset = !state.single && state.membership == .target
        borderMotion.set([style.border.color,style.inset.color],animated:true,
                         interpolationSpaces:[mixedBorder ? .oklab : .sRGB,
                                              mixedInset ? .oklab : .sRGB])
        CATransaction.begin(); CATransaction.setDisableActions(true)
        alphaValue = CGFloat(style.opacity)
        dragSourceBorder.isHidden = !isDragSource || state.single
        focusPulse.strokeColor = state.theme.cursor.color.cgColor
        CATransaction.commit()
        titleLabel?.textColor = style.header.color
        titleIcon?.image = hbIcon(titleGlyph,size:13,tint:style.header.color)
        actionGroup?.arrangedSubviews.compactMap { $0 as? WorkspacePaneAction }.forEach {
            $0.inheritedForeground = style.header
            $0.broadcasting = !state.single && state.membership == .target
        }
    }
    private func paintBorder() {
        let colors = borderMotion.colors; guard colors.count == 2 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.borderColor = isDragSource && !appearanceState.single ? NSColor.clear.cgColor : colors[0].cgColor
        dragSourceBorder.strokeColor = colors[0].cgColor
        broadcastInset.strokeColor = colors[1].cgColor
        // CSS interpolates both the shadow color and its 0...1pt spread.
        // The 18% alpha endpoint gives their shared phase, including reversal.
        insetSpread = min(1,max(0,colors[1].alphaComponent/0.18))
        layoutBroadcastInset()
        CATransaction.commit()
    }
    private func layoutBroadcastInset() {
        broadcastInset.frame = bounds
        broadcastInset.lineWidth = insetSpread
        let inset = (layer?.borderWidth ?? 1.5)+insetSpread/2
        guard bounds.width>2*inset,bounds.height>2*inset else { broadcastInset.path = nil; return }
        broadcastInset.path = CGPath(roundedRect:bounds.insetBy(dx:inset,dy:inset),
            cornerWidth:max(0,(layer?.cornerRadius ?? 8)-inset),
            cornerHeight:max(0,(layer?.cornerRadius ?? 8)-inset),transform:nil)
    }
    func pulseFocus() {
        guard window?.isVisible == true, !isHiddenOrHasHiddenAncestor, !ViewEntrance.reduceMotion else { return }
        focusPulse.play(in:self)
    }
    func cancelFocusPulse() { focusPulse.cancel() }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        broadcastInset.removeFromSuperlayer(); layer?.addSublayer(broadcastInset)
        // CSS inset shadow lies just inside the padding edge, after the border.
        layoutBroadcastInset()
        focusPulse.removeFromSuperlayer(); layer?.addSublayer(focusPulse)
        focusPulse.layout(in:bounds,paneBorderWidth:layer?.borderWidth ?? 1.5)
        dragSourceBorder.removeFromSuperlayer();layer?.addSublayer(dragSourceBorder);dragSourceBorder.frame = bounds
        let width = layer?.borderWidth ?? 1.5
        dragSourceBorder.lineWidth = width
        dragSourceBorder.lineDashPattern = [NSNumber(value:Double(width*3)),NSNumber(value:Double(width*3))]
        if bounds.width>width,bounds.height>width {
            let radius = max(0,(layer?.cornerRadius ?? 8)-width/2)
            dragSourceBorder.path = CGPath(roundedRect:bounds.insetBy(dx:width/2,dy:width/2),cornerWidth:radius,cornerHeight:radius,transform:nil)
        } else { dragSourceBorder.path = nil }
        CATransaction.commit()
    }
}

/// prototype .tbtn：终端 chrome 按钮（bg t-line / border t-border /
/// fg t-title，radius 7，padding 5x11；on=绿、share-on=蓝；sm=pane-head
/// 的 padding 2x8）。颜色随终端主题（light 主题 on 态换浅绿）。
final class TBtn: FocusVisibleButton {
    enum Mode { case plain, on, share, fullscreenExit, pinned, menuOpen }
    var mode: Mode = .plain { didSet { if mode != oldValue { restyle() } } }
    var seamless = false { didSet { restyle() } }
    var inheritedForeground: Theme.RGBA? { didSet { if inheritedForeground != oldValue { restyle() } } }
    var mono = false { didSet { rebuildTitle() } }
    var usesFloatingMetrics = false { didSet { if usesFloatingMetrics != oldValue { rebuildTitle() } } }
    private var heightConstraint: NSLayoutConstraint?
    private let dropdownArrow = CALayer()
    var dropdownOpen: Bool? { didSet {
        guard dropdownOpen != oldValue else { return }
        dropdownArrow.isHidden = dropdownOpen == nil
        let angle:CGFloat = dropdownOpen == true ? .pi : 0
        let start = dropdownArrow.presentation()?.value(forKeyPath:"transform.rotation.z") ?? (oldValue == true ? CGFloat.pi : 0)
        let opacity = dropdownArrow.presentation()?.opacity ?? dropdownArrow.opacity
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dropdownArrow.transform = CATransform3DMakeRotation(angle,0,0,1); dropdownArrow.opacity = dropdownOpen == true ? 1 : 0.72
        CATransaction.commit()
        if oldValue != nil,window?.isVisible == true {
            let spin = CABasicAnimation(keyPath:"transform.rotation.z"); spin.fromValue = start; spin.toValue = angle
            let fade = CABasicAnimation(keyPath:"opacity"); fade.fromValue = opacity; fade.toValue = dropdownArrow.opacity
            let group = CAAnimationGroup(); group.animations = [spin,fade]; group.duration = 0.16
            group.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            ViewEntrance.add(group,to:dropdownArrow,key:"remote-dropdown-arrow",owner:self,reducedMotion:.preserve)
        }
        if displayedColors.count == 3 { dropdownArrow.contents = hbIcon("chevron-d",size:11,tint:displayedColors[2]).cgImage(forProposedRect:nil,context:nil,hints:nil) }
        rebuildTitle(); needsLayout = true
    } }
    /// 自定义前导图（assist 主题页的 sw-dot）；优先于 icon 名。
    var leadingImage: NSImage? { didSet { rebuildTitle() } }
    private(set) var theme = TermTheme.for("harbor")
    private var text: String
    private var icon: String?
    private let sm: Bool
    private let remoteToolbar: Bool
    private var hovering = false
    private lazy var colorMotion: ControlColorMotion = {
        let motion = ControlColorMotion(in: self)
        motion.onUpdate = { [weak self] in self?.paintColors() }
        return motion
    }()

    init(_ text: String, icon: String? = nil, sm: Bool = false, remoteToolbar: Bool = false,
         target: AnyObject? = nil, action: Selector? = nil) {
        self.text = text; self.icon = icon; self.sm = sm; self.remoteToolbar = remoteToolbar
        super.init(frame: .zero)
        self.target = target; self.action = action
        isBordered = false
        bezelStyle = .regularSquare
        alignment = .left
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        (cell as? NSButtonCell)?.highlightsBy = []
        heightConstraint = heightAnchor.constraint(equalToConstant: intrinsicContentSize.height)
        heightConstraint?.isActive = true
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self))
        dropdownArrow.isHidden = true; dropdownArrow.contentsGravity = .resizeAspect
        dropdownArrow.actions = ["contents":NSNull(),"bounds":NSNull(),"position":NSNull()]
        layer?.addSublayer(dropdownArrow)
        rebuildTitle()
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }

    func setContent(_ text: String, icon: String? = nil) {
        self.text = text; self.icon = icon
        rebuildTitle()
        invalidateIntrinsicContentSize()
    }
    var titleText: String { text }
    func applyTheme(_ t: TermTheme) { theme = t; restyle(animated: false) }

    var contentFont: NSFont {
        mono ? .monospacedSystemFont(ofSize: 12, weight: .semibold) : .systemFont(ofSize: remoteToolbar && !usesFloatingMetrics ? 11.5 : 12)
    }
    // The remote banner overrides .tbtn padding; pane-head's small controls do not.
    private var horizontalInset: CGFloat { usesFloatingMetrics ? 12 : remoteToolbar ? 10 : sm ? 9 : 12 }
    private var verticalInsets: CGFloat { usesFloatingMetrics ? 12 : remoteToolbar ? 10 : sm ? 6 : 12 }
    var contentIconSize: CGFloat { leadingImage?.size.width ?? (icon == nil ? 0 : (sm ? 13 : 16)) }
    private var textSize: NSSize {
        (text as NSString).size(withAttributes: [.font: contentFont])
    }
    override var intrinsicContentSize: NSSize {
        let gap: CGFloat = contentIconSize > 0 && !text.isEmpty ? 6 : 0
        return NSSize(width: ceil(textSize.width) + contentIconSize + gap + horizontalInset * 2 + (dropdownOpen == nil ? 0 : 17),
                      height: max(text.isEmpty ? 0 : ceil(textSize.height), contentIconSize) + verticalInsets)
    }
    override func draw(_ dirtyRect: NSRect) {
        let color = displayedColors[2]
        let iconWidth = contentIconSize
        var x: CGFloat = horizontalInset
        if let img = leadingImage ?? icon.map({ hbIcon($0, size: iconWidth, tint: color) }) {
            img.draw(in: NSRect(x: x, y: (bounds.height-iconWidth)/2, width: iconWidth, height: iconWidth))
            x += iconWidth + (text.isEmpty ? 0 : 6)
        }
        if !text.isEmpty {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            (text as NSString).draw(in: NSRect(x: x, y: (bounds.height-ceil(textSize.height))/2,
                width: max(0, bounds.width-x-horizontalInset-(dropdownOpen == nil ? 0 : 17)), height: ceil(textSize.height)),
                withAttributes: [.font: contentFont, .foregroundColor: color, .paragraphStyle: paragraph])
        }
    }
    private func colors() -> (bg: Theme.RGBA, fg: Theme.RGBA,
                              bd: Theme.RGBA) {
        if seamless {
            let fg = mode == .on ? theme.cursor : mode == .share ? theme.ansi[4] : inheritedForeground ?? theme.title
            return (.init(0xffffff,hovering ? 0.08 : 0),fg,.init(0,0))
        }
        switch mode {
        case .on:
            // CSS color-mix(in srgb) produces opaque colors against the
            // terminal background/border, not translucent paint over its bar.
            func mix(over base: Theme.RGBA, amount: Double) -> Theme.RGBA {
                Theme.RGBA(r: theme.cursor.r*amount+base.r*(1-amount),
                           g: theme.cursor.g*amount+base.g*(1-amount),
                           b: theme.cursor.b*amount+base.b*(1-amount))
            }
            return (mix(over: theme.bg, amount: 0.16), theme.cursor,
                    mix(over: theme.border, amount: 0.38))
        case .share:
            return (theme.ansi[4].withAlpha(0.14),theme.ansi[4],theme.ansi[4].withAlpha(0.3))
        case .menuOpen:
            return (.init(0x2f7cf6,0.22),.init(0xeef6ff),Theme.blue)
        case .pinned:
            let accent = Theme.blue, base = Theme.RGBA(0x0d1426), alpha = 0.24+0.6*0.76
            let bg = Theme.RGBA(r:(accent.r*0.24+base.r*0.6*0.76)/alpha,
                g:(accent.g*0.24+base.g*0.6*0.76)/alpha,b:(accent.b*0.24+base.b*0.6*0.76)/alpha,a:alpha)
            return (bg,.init(0xcbe6ff),accent.withAlpha(0.52))
        case .fullscreenExit:
            return (.init(0xe5484d,hovering ? 0.3 : 0.18),.init(0xff9c9f),.init(0xe5484d,0.42))
        case .plain:
            return (hovering ? theme.border : theme.line,
                    theme.title, theme.border)
        }
    }
    private func rebuildTitle() {
        // NSButton retains its native keyboard/AX action; content uses the same
        // measured rectangles for drawing and intrinsic size, without attachment padding.
        title = text
        setAccessibilityLabel(text.isEmpty ? toolTip : text)
        heightConstraint?.constant = intrinsicContentSize.height
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }
    var displayedColors: [NSColor] { colorMotion.colors }
    private func restyle(animated: Bool = true) {
        let c = colors()
        // Only the terminal .on surfaces have modern color-mix endpoints.
        // Foreground, ordinary hover, share and seamless controls stay sRGB.
        colorMotion.set([c.bg.color, c.bd.color, c.fg.color], animated: animated,
                        interpolationSpaces: !seamless && mode == .on ? [.oklab, .oklab, .sRGB] : [])
        paintColors()
        rebuildTitle()
    }
    private func paintColors() {
        let current = displayedColors
        guard current.count == 3 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.backgroundColor = current[0].cgColor
        layer?.borderColor = current[1].cgColor
        CATransaction.commit()
        if dropdownOpen != nil {
            dropdownArrow.contents = hbIcon("chevron-d",size:11,tint:current[2]).cgImage(forProposedRect:nil,context:nil,hints:nil)
        }
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        dropdownArrow.frame = NSRect(x:bounds.width-horizontalInset-11,y:(bounds.height-11)/2,width:11,height:11)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { hovering = false }
        restyle(animated: false)
    }
    override func viewDidHide() {
        super.viewDidHide(); hovering = false; restyle(animated: false)
    }
    override func mouseEntered(with event: NSEvent) {
        hovering = true; restyle()
    }
    override func mouseExited(with event: NSEvent) {
        hovering = false; restyle()
    }
}

final class Workspace: NSObject, NSSplitViewDelegate {
    static let statusBarHeight: CGFloat = 27 // 16pt content + 5pt insets + 1pt top rule.
    static let workspaceStatusBarHeight: CGFloat = 33 // 22pt controls + 5pt insets + 1pt rule.
    weak var tab: TermTab?
    let model: WsModel
    /// A lone picker and its later replacement remain a Workspace. Only a
    /// removal that leaves one real terminal demotes back to single-tab chrome.
    private(set) var isWorkspace=false
    /// leafId → 叶子页对象（TermTab/SSHTab）
    private(set) var pages: [UUID: TermTab] = [:]
    // Prototype panes[] order survives docking and picker replacement. Its
    // focused index is retained (then clamped) when a pane leaves the tree.
    private var paneOrder: [UUID] = []
    typealias SharePresenter = (Session,String,String,MainWindow?) -> Void
    private let presentShare: SharePresenter
    private var boxes: [UUID: NSView] = [:]        // leafId → pane box
    private var margins: [UUID: NSView] = [:]      // leafId → layout wrapper
    private var heads: [UUID: NSView] = [:]
    private var broadcastBadges: [UUID:WorkspaceBroadcastPill] = [:]
    private let presetStack = NSStackView()
    private let workspaceStatusSeparator = NSView()
    private var headH: [UUID: NSLayoutConstraint] = [:]
    private var headBtns: [UUID: (img: NSImageView, lbl: NSTextField,
                                  reconn: WorkspacePaneAction, watch: WorkspacePaneAction,
                                  share: WorkspacePaneAction, minimize: WorkspacePaneAction,
                                  badge: NSTextField, close: WorkspacePaneAction)] = [:]
    /// 内节点 → 渲染出的 splitView（focus 还原 / frac 回收用）
    private var splitOf: [ObjectIdentifier: (sv: NSSplitView,
                                             node: WsModel.Node)] = [:]
    private var applyingFractions = false
    private var awaitingRestoredLayout = false
    private var dirtyMetadataLeaves = Set<UUID>()
    private let metadataVisibility: (() -> Bool)?
    private lazy var metadataRefresh = VisiblePageRefresh(isVisible: { [weak self] in
        guard let self else { return false }
        return self.metadataVisibility?() ?? (self.view.window != nil && !self.view.isHiddenOrHasHiddenAncestor)
    }) { [weak self] in self?.renderMetadataChanges() }
    #if DEBUG
    private(set) var metadataPresentationCount = 0
    #endif

    let view = ViewportContentView()
    private let bodyHost = NSView()
    private var bodyTrailing:NSLayoutConstraint!
    private var boardWidth:NSLayoutConstraint?
    private lazy var boardButton=WorkspaceStatusButton(L("协作板"),icon:"nodes",kind:.mini,target:self,action:#selector(toggleBoard))
    private var treeView: NSView?
    private let bar = NSView()
    private let barSep = NSView()
    private let ttIcon = NSImageView()
    private let ttLabel = NSTextField(labelWithString: "")
    private let rightStack = NSStackView()
    private var bcastBtn: WorkspaceStatusButton!
    private var collaborationBtn:WorkspaceStatusButton!
    private lazy var restoreBtn=WorkspaceStatusButton(L("恢复成员"),icon:"plus",kind:.mini,target:self,action:#selector(restoreMembers))
    private var minimized=Set<UUID>()
    private var emptyStage:CollaborationEmptyStage?
    private var revealInactive=false
    private var collaboration:CollaborationWorkspace? { (tab as? WsTab)?.collaboration }
    private var agentCandidates:[UUID:CollaborationGraph.Tool]=[:]
    private var processTimer:Timer?
    private var processObservers:[NSObjectProtocol]=[]
    private var focusBtn: TBtn!
    private var shareBtn: TBtn!
    private var watchBtn: TBtn!
    private var searchBtn: TBtn!
    private var reconnBtn: TBtn!
    private var assistBtn: TBtn!
    // term-status（prototype .term-status）
    private let statusView = NSView()
    private var statusHeight: NSLayoutConstraint!
    private let statusSep = NSView()
    private let stOk = NSTextField(labelWithString: "")
    private let stTerm = NSTextField(labelWithString: "xterm-256color")
    private let stEnc = NSTextField(labelWithString: "UTF-8")
    private let stWatch = NSTextField(labelWithString: "")
    private let stShare = NSTextField(labelWithString: "")
    private let stShareIcon = NSImageView()
    private let stShareGroup = NSStackView()
    private let stSb = NSTextField(labelWithString: "")
    private let leftStack = NSStackView()
    private var chromeTheme = TermTheme.for("harbor")
    private var themeObs: NSObjectProtocol?
    let findHost = NSView()          // find bar 宿主（⌘F，见 find 补丁）
    private var findH: NSLayoutConstraint?

    private(set) var broadcast = false
    private var broadcastScope: TerminalInputScope?
    private var broadcastTopology: [UUID: String] = [:]
    private var broadcastRequest: UUID?
    private var broadcastTimer: Timer?
    /// Also changes on disable/re-enable, so a pending Snippet cannot inherit
    /// a later authorization with an accidentally identical target list.
    private(set) var broadcastRevision: UInt64 = 0
    private(set) var focusRevision: UInt64 = 0
    var focusMode = false
    /// focus 模式下被独占的 pane box / 原 margin / 原槽位
    private var fmBox: NSView?
    private var fmMargin: NSView?
    private var fmCons: [NSLayoutConstraint]?
    private var fmSlot: (node: WsModel.Node, index: Int, frac: Float)?

    init(seed: TermTab, presentShare: @escaping SharePresenter = { session,title,host,window in
        ShareDialog.present(sess:session,title:title,host:host,in:window)
    }, metadataVisibility: (() -> Bool)? = nil,restoredModel:WsModel? = nil,additionalSeeds:[TermTab] = [],restoreWorkspaceMode:Bool = false) {
        self.presentShare = presentShare
        self.metadataVisibility = metadataVisibility
        model = restoredModel ?? WsModel(firstId: seed.wsLeafId)
        awaitingRestoredLayout = restoredModel != nil
        isWorkspace = seed is WorkspacePickerTab || additionalSeeds.count > 0 || restoreWorkspaceMode
        super.init()
        buildChrome()
        view.onViewportChange = { [weak self] in self?.applyAssistViewport(); self?.layoutBoard() }
        view.onVisibilityChange = { [weak self] in
            guard let self else { return }
            if self.metadataVisibility?() ?? (self.view.window != nil && !self.view.isHiddenOrHasHiddenAncestor) {
                self.metadataRefresh.resume()
            } else { self.metadataRefresh.suspend() }
            self.updateProcessObservation()
        }
        for leaf in [seed]+additionalSeeds {
            leaf.wsLeaf = self; pages[leaf.wsLeafId] = leaf
            paneOrder.append(leaf.wsLeafId); wireLeaf(leaf)
        }
        rebuild()
        focus(model.focused, grab: false)
        themeObs = NotificationCenter.default.addObserver(
            forName: TerminalView.nTheme, object: nil,
            queue: .main) { [weak self] n in
                guard let self, let t = n.object as? TerminalView,
                      self.allTerms.contains(where: { $0 === t })
                else { return }
                self.applyChrome(t.theme)
            }
        applyChrome(seed.term?.theme ?? TermTheme.for("harbor"))
        for name in [NSWindow.didBecomeKeyNotification,NSWindow.didResignKeyNotification,NSWindow.didMiniaturizeNotification,NSWindow.didDeminiaturizeNotification] {
            processObservers.append(NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main) { [weak self] notification in
                guard let self,notification.object as AnyObject? === self.view.window else { return }; self.updateProcessObservation()
            })
        }
        updateProcessObservation()
    }

    deinit {
        broadcastTimer?.invalidate()
        processTimer?.invalidate(); processObservers.forEach(NotificationCenter.default.removeObserver)
        if let o = themeObs { NotificationCenter.default.removeObserver(o) }
    }

    // ---------------- 工具栏 + 状态栏（prototype term-toolbar/term-status） ----------------
    private var assistW: NSLayoutConstraint?
    private var assistPanel: AssistPanel?
    private(set) var assistOn = false
    var assistVisible: Bool { assistOn && view.bounds.width >= 560 }

    private func buildChrome() {
        view.wantsLayer = true
        // Retired chrome controls remain detached for old internal callers;
        // the live page consists solely of the panes and the status bar.
        func button(_ label: String, _ icon: String?) -> TBtn { TBtn(label, icon: icon) }
        watchBtn = button(L("监控 关"), "eye"); shareBtn = button(L("共享"), "broadcast")
        searchBtn = button("", "search"); reconnBtn = button(L("重连"), "refresh")
        bcastBtn = WorkspaceStatusButton(L("键盘广播：关"),icon:"broadcast",kind:.broadcast,target:self,action:#selector(toggleBroadcast))
        collaborationBtn=WorkspaceStatusButton(L("协作画布"),icon:"grid",kind:.mini,target:self,action:#selector(openCollaboration))
        collaborationBtn.setAccessibilityIdentifier("workspace-collaboration")
        assistBtn = button(L("助手栏"), "panel"); focusBtn = button(L("专注"), "focus")
        statusView.wantsLayer = true; statusSep.wantsLayer = true
        statusView.setAccessibilityIdentifier("terminal-status")
        for (label,id) in [(stOk,"state"),(stTerm,"term"),(stEnc,"encoding"),(stWatch,"watch"),(stShare,"share"),(stSb,"scrollback")] {
            label.font = .systemFont(ofSize: 11.5); label.setAccessibilityIdentifier("terminal-status-"+id)
        }
        stShare.textColor = Theme.RGBA(0x6cb8ff).color
        stShareIcon.image = hbIcon("broadcast",size:13,tint:Theme.RGBA(0x6cb8ff).color)
        stShareGroup.orientation = .horizontal; stShareGroup.alignment = .centerY; stShareGroup.spacing = 4
        stShareGroup.addArrangedSubview(stShareIcon); stShareGroup.addArrangedSubview(stShare)
        leftStack.orientation = .horizontal; leftStack.spacing = 14; leftStack.alignment = .centerY
        [stOk,stTerm,stEnc,stWatch,stShareGroup].forEach { leftStack.addArrangedSubview($0) }
        bcastBtn.setAccessibilityIdentifier("workspace-broadcast")
        for (label,icon,aid,hint,action) in [(L("向右分屏"),"cols","workspace-split-right",L("向右分屏 (⌘D)"),#selector(statusSplitRight)),(L("向下分屏"),"rows","workspace-split-down",L("向下分屏 (⌘⇧D)"),#selector(statusSplitDown)),("2×2","grid","workspace-grid",L("一键 2×2 四宫格布局"),#selector(gridPreset))] {
            let b = WorkspaceStatusButton(label,icon:icon,kind:.mini,target:self,action:action)
            b.toolTip=hint
            b.setAccessibilityIdentifier(aid); presetStack.addArrangedSubview(b)
        }
        presetStack.spacing = 6
        workspaceStatusSeparator.wantsLayer = true
        workspaceStatusSeparator.setAccessibilityIdentifier("workspace-status-separator")
        workspaceStatusSeparator.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            workspaceStatusSeparator.widthAnchor.constraint(equalToConstant:1),
            workspaceStatusSeparator.heightAnchor.constraint(equalToConstant:14),
        ])
        leftStack.addArrangedSubview(bcastBtn); leftStack.addArrangedSubview(workspaceStatusSeparator)
        leftStack.addArrangedSubview(presetStack)
        leftStack.addArrangedSubview(collaborationBtn)
        [bodyHost,statusView,statusSep,leftStack,stSb].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(bodyHost); view.addSubview(statusView)
        statusView.addSubview(statusSep); statusView.addSubview(leftStack); statusView.addSubview(stSb)
        bodyTrailing=bodyHost.trailingAnchor.constraint(equalTo:view.trailingAnchor)
        statusHeight = statusView.heightAnchor.constraint(equalToConstant: Self.statusBarHeight)
        NSLayoutConstraint.activate([
            bodyHost.leadingAnchor.constraint(equalTo:view.leadingAnchor), bodyTrailing,
            bodyHost.topAnchor.constraint(equalTo:view.topAnchor), bodyHost.bottomAnchor.constraint(equalTo:statusView.topAnchor),
            statusView.leadingAnchor.constraint(equalTo:view.leadingAnchor),statusView.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            statusView.bottomAnchor.constraint(equalTo:view.bottomAnchor),statusHeight,
            statusSep.leadingAnchor.constraint(equalTo:statusView.leadingAnchor),statusSep.trailingAnchor.constraint(equalTo:statusView.trailingAnchor),
            statusSep.topAnchor.constraint(equalTo:statusView.topAnchor),statusSep.heightAnchor.constraint(equalToConstant:1),
            leftStack.leadingAnchor.constraint(equalTo:statusView.leadingAnchor,constant:14),leftStack.centerYAnchor.constraint(equalTo:statusView.centerYAnchor,constant:0.5),
            leftStack.trailingAnchor.constraint(lessThanOrEqualTo:stSb.leadingAnchor,constant:-14),
            stSb.trailingAnchor.constraint(equalTo:statusView.trailingAnchor,constant:-14),stSb.centerYAnchor.constraint(equalTo:statusView.centerYAnchor,constant:0.5),
        ])
    }

    /// 单叶 = termToolbar（监控/共享/search/重连）；
    /// 多叶 = workspaceView toolbar（Broadcast/助手栏/Focus）。
    private var barKey = ""
    private func syncBarButtons() {
        // 99ea8d6: actions live in the active Tab or the corresponding pane header.
    }

    /// term-status 内容（焦点叶状态/监控/共享 + scrollback 设置）。
    @objc private func statusSplitRight() { _ = splitFocused(horizontal:true) }
    @objc private func statusSplitDown() { _ = splitFocused(horizontal:false) }
    @objc private func openCollaboration() {
        guard let tab=tab as? WsTab else { return }
        if let existing=tab.collaboration { existing.showDesign(); return }
        _=sampleAgentCandidates(); guard !agentCandidates.isEmpty else { return }
        do { let controller=try tab.enableCollaboration(); controller.adoptAgentCandidates(agentCandidates); controller.showDesign() }
        catch { terminalInputFeedback(L("无法打开协作工作区，请检查本地数据目录"),in:view) }
    }
    private func sampleAgentCandidates() -> Bool {
        var next:[UUID:CollaborationGraph.Tool]=[:]
        for leaf in leavesList { if let tool=leaf.session?.foregroundAgentProcess?.suggestedTool { next[leaf.wsLeafId]=tool } }
        let changed=next != agentCandidates; agentCandidates=next; return changed
    }
    private func updateProcessObservation() {
        let visible=view.window?.isKeyWindow == true && view.window?.isMiniaturized == false && !view.isHiddenOrHasHiddenAncestor
        guard visible else { processTimer?.invalidate(); processTimer=nil; return }
        if processTimer == nil {
            let timer=Timer(timeInterval:0.75,repeats:true) { [weak self] _ in if self?.sampleAgentCandidates() == true { self?.updateStatus() } }
            timer.tolerance=0.15; processTimer=timer; RunLoop.main.add(timer,forMode:.common)
        }
        if sampleAgentCandidates() { updateStatus() }
    }
    func collaborationChanged() {
        restoreBtn.setAccessibilityIdentifier("workspace-restore-members")
        leftStack.addArrangedSubview(restoreBtn)
        if let drawer=collaboration?.drawer {
            boardButton.setAccessibilityIdentifier("workspace-board")
            leftStack.addArrangedSubview(boardButton)
            drawer.translatesAutoresizingMaskIntoConstraints=false; drawer.isHidden=true
            view.addSubview(drawer,positioned:.above,relativeTo:bodyHost)
            let width=drawer.widthAnchor.constraint(equalToConstant:0)
            boardWidth=width
            NSLayoutConstraint.activate([width,drawer.trailingAnchor.constraint(equalTo:view.trailingAnchor),
                drawer.topAnchor.constraint(equalTo:bodyHost.topAnchor),drawer.bottomAnchor.constraint(equalTo:bodyHost.bottomAnchor)])
            drawer.onLayoutChange={ [weak self] in self?.layoutBoard() }
            drawer.onClose={ [weak self] in self?.toggleBoard() }
        }
        // A single terminal keeps its Tab identity, with a header while collaborating.
        rebuild(); layoutNow()
    }
    private func layoutBoard() {
        if assistOn { applyAssistViewport(); return }
        guard let drawer=collaboration?.drawer,let boardWidth else { return }
        let width=drawer.pinned ? min(332,view.bounds.width*0.34) : min(380,view.bounds.width*0.42)
        let inset=drawer.pinned && !drawer.isHidden ? -width : 0
        if boardWidth.constant != width { boardWidth.constant=width }
        if bodyTrailing.constant != inset { bodyTrailing.constant=inset }
    }
    @objc private func toggleBoard() {
        guard let drawer=collaboration?.drawer else { return }
        if assistOn { setAssist(false) }
        drawer.isHidden.toggle(); boardButton.isOn = !drawer.isHidden
        layoutBoard(); layoutNow()
        if drawer.isHidden { restoreTerminalFocus() }
        else { drawer.refresh(); drawer.focusComposer() }
    }
    @objc private func minimizeMember(_ sender:NSButton) {
        guard collaboration != nil,let id=leafOfBtn(sender),let leaf=pages[id],
              !(leaf is WorkspacePickerTab),!leaf.wsDead,minimized.insert(id).inserted else { return }
        stopBroadcast(changed:true)
        revealInactive=false
        rebuild(); layoutNow()
        if let target=visibleMember {
            focus(focusedLeaf == nil ? target : model.focused,grab:true)
        } else { view.window?.makeFirstResponder(emptyStage?.primary) }
    }
    private var visibleMember:WsModel.Node? {
        model.leaves.first { node in
            guard let id=node.leafId,let leaf=pages[id] else { return false }
            return !minimized.contains(id) && !(leaf is WorkspacePickerTab) && !leaf.wsDead
        }
    }
    @objc private func restoreMembers() {
        let target=model.leaves.first { node in node.leafId.map(minimized.contains) == true }
        minimized.removeAll(); revealInactive=true
        rebuild(); layoutNow(); focus(target ?? model.focused,grab:true)
    }
    func updateCollaborationStage() {
        guard let collaboration else { return }
        restoreBtn.isHidden=minimized.isEmpty
        let active=visibleMember != nil
        if active { revealInactive=false }
        guard !active && !revealInactive else {
            emptyStage?.removeFromSuperview(); emptyStage=nil; treeView?.isHidden=false
            return
        }
        treeView?.isHidden=true
        let stage=emptyStage ?? CollaborationEmptyStage()
        if emptyStage == nil {
            emptyStage=stage; bodyHost.addSubview(stage); pinBox(stage,in:bodyHost,inset:8)
            stage.secondary.onTap={ [weak self] in self?.restoreMembers() }
        }
        let count=minimized.filter { pages[$0]?.running == true }.count
        stage.configure(background:count,hasOtherPanes:paneCount>minimized.count || minimized.count>count,
                        external:collaboration.externalMember != nil)
        stage.applyTheme(chromeTheme)
        stage.primary.onTap={ [weak self,weak collaboration] in
            if count>0 { self?.restoreMembers() } else { collaboration?.openOrAddMember() }
        }
    }
    private func updateStatus() {
        let workspace = isWorkspace || collaboration != nil
        bcastBtn?.isHidden = !workspace; presetStack.isHidden = !workspace || collaboration != nil
        workspaceStatusSeparator.isHidden = !workspace || collaboration != nil
        _=sampleAgentCandidates()
        let enabled=(tab as? WsTab)?.collaboration != nil
        collaborationBtn.isHidden = !enabled && agentCandidates.isEmpty
        let collaborationTitle=enabled ? L("协作画布") : L("开启 Agent 协作")
        if collaborationBtn.titleText != collaborationTitle { collaborationBtn.setContent(collaborationTitle) }
        leftStack.spacing = workspace ? 10 : 14
        // Workspace status prioritizes its own controls over single-session metadata.
        for view in [stOk,stTerm,stEnc,stWatch,stShareGroup] { view.isHidden = workspace }
        let leaf = focusedLeaf
        let onboarding = !isWorkspace && (leaf as? SSHTab)?.onboarding != nil
        statusView.isHidden = onboarding
        statusHeight.constant = onboarding ? 0 : workspace ? Self.workspaceStatusBarHeight : Self.statusBarHeight
        let dead = leaf?.wsDead ?? false
        let state = leaf?.sessionListState ?? .connecting
        switch state {
        case .connecting, .reconnecting, .failed:
            stOk.stringValue = "● " + state.label
            stOk.textColor = state.color.color
        default:
            stOk.stringValue = dead ? L("● 会话已结束") : L("● 已连接")
            stOk.textColor = (dead ? chromeTheme.ansi[3] : chromeTheme.cursor).color
        }
        stWatch.stringValue = dead ? leaf?.terminalExitSummary ?? "" : ""
        stWatch.toolTip = dead ? leaf?.terminalExitSummary : nil
        stWatch.isHidden = workspace || stWatch.stringValue.isEmpty
        let wTitle = (leaf?.watchOn ?? false) ? L("监控 开") : L("监控 关")
        if watchBtn.titleText != wTitle {
            watchBtn.setContent(wTitle, icon: "eye")
        }
        watchBtn.mode = (leaf?.watchOn ?? false) ? .on : .plain
        if !workspace, let leaf, leaf.shareOn, let sid = leaf.shareId {
            stShareGroup.isHidden = false
            stShare.stringValue = String(
                format: L("共享中 · %d 人"),
                ShareService.shared.participants(sid).count)
        } else {
            stShareGroup.isHidden = true
        }
        let sb = Int(Vault.shared.setting("scrollback") ?? "10000") ?? 10000
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        stSb.stringValue = workspace
            ? String(format:L("%d 分屏 · ⌘D / ⌘⇧D 分屏 · ⌘⇧B 广播"),paneCount)
            : String(format:L("回滚 %@ 行"),f.string(from:NSNumber(value:sb)) ?? "\(sb)")
        refreshBroadcastTitle()
        updateCollaborationStage()
    }

    /// 终端主题 → chrome 全量取色（prototype .term-view 的 --t-* 变量）。
    func applyChrome(_ t: TermTheme) {
        chromeTheme = t
        stShare.textColor=t.ansi[4].color;stShareIcon.image=hbIcon("broadcast",size:13,tint:t.ansi[4].color)
        let transparent=allTerms.contains { $0.backgroundOpacity < 1 }
        view.layer?.backgroundColor = (transparent ? NSColor.clear : t.bg.color).cgColor
        bar.layer?.backgroundColor = t.bar.color.cgColor
        barSep.layer?.backgroundColor = t.line.color.cgColor
        ttLabel.textColor = t.title.color
        statusView.layer?.backgroundColor = t.bar.color.cgColor
        statusSep.layer?.backgroundColor = t.line.color.cgColor
        workspaceStatusSeparator.layer?.backgroundColor = t.border.color.cgColor
        for l in [stTerm, stEnc, stWatch, stSb] { l.textColor = t.muted.color }
        presetStack.arrangedSubviews.compactMap { $0 as? WorkspaceStatusButton }.forEach { $0.applyTheme(t) }
        bcastBtn.applyTheme(t)
        collaborationBtn.applyTheme(t)
        if collaboration != nil { restoreBtn.applyTheme(t); boardButton.applyTheme(t) }
        for b in [watchBtn, shareBtn, searchBtn, reconnBtn,
                  assistBtn, focusBtn] { b?.applyTheme(t) }
        for (id, h) in heads {
            h.layer?.backgroundColor = (transparent ? t.bg.color.withAlphaComponent(allTerms.first?.backgroundOpacity ?? 1) : NSColor.clear).cgColor
            (pages[id] as? WorkspacePickerTab)?.applyTheme(t)
            (h as? WorkspacePaneHeader)?.applyActionBackground(t.bg.color)
            broadcastBadges[id]?.applyTheme(t)
            guard let hb = headBtns[id] else { continue }
            hb.watch.applyTheme(t); hb.share.applyTheme(t)
            hb.reconn.applyTheme(t); hb.close.applyTheme(t); hb.minimize.applyTheme(t)
        }
        assistPanel?.applyTheme(t)
        applyBorders()
        updateTitle()
        updateStatus()
    }

    /// find bar 展开/收起（find 补丁调用）
    func setFindBar(_ v: NSView?) {
        // Retired by 99ea8d6; never attach a find bar to a live terminal.
    }

    // ---------------- 叶子管理 ----------------
    private func wireLeaf(_ leaf: TermTab) {
        let id = leaf.wsLeafId
        leaf.onChange = { [weak self] in self?.leafMeta(id) }
        if let t = leaf.term {
            t.onFocusRequest = { [weak self] in
                self?.leafById(id).map { self?.focus($0, grab: false) }
            }
        }
        applyMirror(leaf)
    }

    /// Model identity and broadcast authorization update immediately. Only the
    /// expensive header/status/share presentation is coalesced or hidden.
    private func leafMeta(_ id: UUID) {
        guard pages[id] != nil else { return }
        assistPanel?.bind(focusedLeaf)
        _ = validateBroadcast()
        tab?.syncFromWorkspace()
        dirtyMetadataLeaves.insert(id)
        metadataRefresh.invalidate()
    }
    private func renderMetadataChanges() {
        #if DEBUG
        metadataPresentationCount += 1
        #endif
        let changed = dirtyMetadataLeaves
        dirtyMetadataLeaves.removeAll(keepingCapacity: true)
        for id in changed { renderLeafMetadata(id) }
        updateTitle()
        syncBarButtons()
        renderShareState()
    }
    private func renderLeafMetadata(_ id: UUID) {
        if let hb = headBtns[id], let leaf = pages[id] {
            if hb.lbl.stringValue != leaf.paneDisplayTitle { hb.lbl.stringValue = leaf.paneDisplayTitle }
            hb.reconn.isHidden = !leaf.wsDead
            hb.minimize.isHidden = collaboration == nil || leaf is WorkspacePickerTab || leaf.wsDead
            (boxes[id] as? WorkspacePaneView)?.titleGlyph = leaf.wsHeadIconName
            hb.watch.mode = leaf.watchOn ? .on : .plain
            let bg = leaf.watchBadge
            hb.badge.stringValue =
                bg == "err" ? "×" : bg == "pending" ? "●"
                : bg == "ok" ? "✓" : ""
            hb.badge.textColor =
                bg == "err" ? Theme.red.color
                : bg == "pending" ? Theme.amber.color
                : Theme.green.color
            hb.share.mode = leaf.shareOn ? .share : .plain
            heads[id]?.needsLayout = true
        }
    }

    func leafById(_ id: UUID) -> WsModel.Node? { model.leaf(id) }
    var paneCount: Int { model.leafCount }
    var focusedLeaf: TermTab? {
        model.focused.leafId.flatMap { minimized.contains($0) ? nil : pages[$0] } }
    var leavesList: [TermTab] { model.leaves.compactMap {
        $0.leafId.flatMap { pages[$0] } } }
    var allTerms: [TerminalView] { leavesList.compactMap { $0.term } }
    var anyRunning: Bool { leavesList.contains { $0.running } }

    func focus(_ n: WsModel.Node, grab: Bool) {
        focus(n,grab:grab,changed:model.focused.leafId != n.leafId)
    }

    private func focus(_ n:WsModel.Node, grab:Bool, changed:Bool) {
        if let id=n.leafId,minimized.contains(id) {
            guard grab else { return }
            minimized.remove(id); rebuild(); layoutNow()
        }
        if changed {
            focusRevision &+= 1
            for (id, page) in pages where id != n.leafId {
                if let term = page.term, term.selAnchor != nil { term.clearSelection() }
            }
            for case let pane as WorkspacePaneView in boxes.values { pane.cancelFocusPulse() }
        }
        model.setFocus(n)
        assistPanel?.bind(focusedLeaf)
        if changed { SessionLayoutEvents.changed() }
        applyBorders()
        if changed, let id = n.leafId { (boxes[id] as? WorkspacePaneView)?.pulseFocus() }
        if let id = n.leafId, let leaf = pages[id] {
            if grab { leaf.activateRestoredSession(); view.window?.makeFirstResponder((leaf.stateDefaultAction as NSResponder?) ?? leaf.term) }
            leafMeta(id)
        }
        tab?.syncFromWorkspace()
        metadataRefresh.flush()
    }

    /// 布局定稿：求解约束并应用 split frac —— 之后叶子 term
    /// 持有真实 frame，startSession() 读到有效 rows/cols。
    func startPaneEntrance() {
        guard view.window?.isVisible == true, paneCount > 1 else { return }
        for (index,leaf) in leavesList.enumerated() {
            if let box = boxes[leaf.wsLeafId] { ViewEntrance.show(box,duration:0.38,offset:8,scale:0.995,delay:Double(index)*0.07) }
        }
    }
    func splitView(_ splitView:NSSplitView, effectiveRect proposed:NSRect, forDrawnRect drawn:NSRect, ofDividerAt index:Int) -> NSRect {
        drawn
    }
    func layoutNow() {
        let wasApplying = applyingFractions
        applyingFractions = true
        defer { applyingFractions = wasApplying; awaitingRestoredLayout = false }
        view.layoutSubtreeIfNeeded()
        applyFractions()
        treeView?.layoutSubtreeIfNeeded()
    }

    /// Split into an explicit host choice; never clone a live credential/session.
    @discardableResult
    func splitFocused(horizontal: Bool) -> Bool {
        guard model.canSplit else { return false }
        return insertPane(WorkspacePickerTab(),beside:model.focused.leafId!,zone:horizontal ? .right : .bottom)
    }

    @discardableResult
    func insertPane(_ leaf:TermTab, beside target:UUID, zone:WsModel.Dock) -> Bool {
        guard model.canSplit, pages[leaf.wsLeafId] == nil, let targetNode = model.leaf(target) else { return false }
        let node = WsModel.Node(leafId:leaf.wsLeafId)
        guard let inner = model.split(target:targetNode,newLeaf:node,horizontal:zone == .left || zone == .right) else { return false }
        if zone == .left || zone == .top { inner.a = node; inner.b = targetNode }
        isWorkspace=true
        stopBroadcast(changed:true)
        leaf.wsLeaf = self; pages[leaf.wsLeafId] = leaf; wireLeaf(leaf)
        paneOrder.append(leaf.wsLeafId)
        rebuild(); layoutNow(); focus(node,grab:true); return true
    }

    func replacePicker(_ picker:WorkspacePickerTab, with leaf:TermTab) {
        let id = picker.wsLeafId
        guard pages[id] === picker else { return }
        stopBroadcast(changed:true); picker.wsLeaf = nil; picker.onChange = nil
        removePaneViews(id); leaf.adoptPaneIdentity(id); leaf.wsLeaf = self
        pages[id] = leaf; wireLeaf(leaf); rebuild(); layoutNow()
        (view.window as? MainWindow)?.applySettings()
        leaf.startSession(); if let node = model.leaf(id) { focus(node,grab:true) }
    }

    private func removePaneViews(_ id:UUID) {
        minimized.remove(id)
        pages[id]?.view.removeFromSuperview()
        boxes.removeValue(forKey:id)?.removeFromSuperview(); margins.removeValue(forKey:id)?.removeFromSuperview()
        heads[id] = nil; headH[id] = nil; headBtns[id] = nil; broadcastBadges[id] = nil
    }

    /// Transfer ownership without killing, reconnecting or recreating the PTY.
    func takePane(_ id:UUID) -> TermTab? {
        guard let leaf = pages[id], let node = model.leaf(id) else { return nil }
        let previousFocus = model.focused.leafId
        stopBroadcast(changed:true); closeFind()
        removePaneViews(id); pages[id] = nil; leaf.wsLeaf = nil; leaf.onChange = nil
        leaf.term?.inputMirror = nil; leaf.term?.onFocusRequest = nil
        if paneCount > 1 {
            _ = model.removeLeaf(node);demoteAfterRemoval();rebuild();layoutNow()
        } else { isWorkspace=false }
        finishPaneRemoval(id,previousFocus:previousFocus,grab:false)
        return leaf
    }

    private func finishPaneRemoval(_ id:UUID, previousFocus:UUID?, grab:Bool) {
        let index = paneOrder.firstIndex(where: { $0 == previousFocus }) ?? 0
        paneOrder.removeAll { $0 == id }
        guard !paneOrder.isEmpty,
              let target = model.leaf(paneOrder[min(index,paneOrder.count-1)]) else { return }
        // removeLeaf may already have assigned its fallback node. Compare the
        // actual pre-removal focus so revisions and pulses see the real change.
        focus(target,grab:grab,changed:previousFocus != target.leafId)
    }
    private func demoteAfterRemoval() {
        if paneCount == 1, !(leavesList.first is WorkspacePickerTab) { isWorkspace=false }
    }
    @discardableResult
    func dockPane(_ source:UUID, beside target:UUID, zone:WsModel.Dock) -> Bool {
        guard model.dock(source,beside:target,zone:zone) else { return false }
        stopBroadcast(changed:true); rebuild(); layoutNow()
        if let n = model.leaf(source) { focus(n,grab:true) }; return true
    }
    @objc func gridPreset() {
        while paneCount < 4 {
            guard splitFocused(horizontal:true) else { return }
        }
        // Match panes[] order and focused=0 in the reference, independently
        // of earlier docking. Never discard the fifth/sixth live session.
        model.grid(orderedIDs:paneOrder)
        if paneCount > 4 { stopBroadcast(changed:true) }
        rebuild(); layoutNow()
        if let first=paneOrder.first, let node=model.leaf(first) { focus(node,grab:true) }
    }

    /// 添加外来 pane（Workspace 选择器）——追加到最后一叶的右侧。
    func balancePanes() {
        model.balance(orderedIDs:paneOrder); rebuild(); layoutNow()
        focus(model.focused,grab:false)
    }
    func addPane(_ leaf: TermTab, horizontal: Bool = true,
                 frac: Float = 0.5) {
        guard model.canSplit, pages[leaf.wsLeafId] == nil else { return }
        stopBroadcast(changed: true)
        leaf.wsLeaf = self
        pages[leaf.wsLeafId] = leaf
        wireLeaf(leaf)
        if let last = model.leaves.last {
            let nl = WsModel.Node(leafId: leaf.wsLeafId)
            _ = model.split(target: last, newLeaf: nl,
                            horizontal: horizontal, frac: frac)
            isWorkspace=true
            paneOrder.append(leaf.wsLeafId)
            rebuild()
            focus(nl, grab: true)
        }
    }

    /// 关闭指定叶（pane-head × / ⌘⇧W）：free 会话；单叶 → tab 关闭流程。
    @discardableResult
    func closeLeaf(_ id: UUID, preserveFocus: Bool = false) -> Bool {
        // A delayed pane action must not be interpreted as closing the tab.
        guard let n = model.leaf(id) else { return false }
        guard model.leafCount > 1 else {
            if let w = view.window as? MainWindow {
                w.closeTab(w.selTab)
            }
            return false
        }
        let ownerWindow = view.window
        let keyboardFocus = preserveFocus ? ownerWindow.map { FocusBookmark(window:$0) } : nil
        defer { if let ownerWindow { keyboardFocus?.restore(in:ownerWindow) } }
        let previousFocus = model.focused.leafId
        stopBroadcast(changed: true)
        if focusMode { toggleFocusMode() }   // 先还原布局再摘
        pages[id]?.kill(); pages[id]?.wsLeaf = nil
        removePaneViews(id); pages[id] = nil
        _ = model.removeLeaf(n)
        demoteAfterRemoval()
        rebuild()
        // Settle the replacement split tree under the fraction write guard.
        // A later parent layout must not save AppKit's provisional sizes as
        // new user-selected ratios for surviving ancestor nodes.
        layoutNow()
        if preserveFocus,let previousFocus,previousFocus != id,let target=model.leaf(previousFocus) {
            paneOrder.removeAll { $0 == id }
            focus(target,grab:false)
        } else {
            finishPaneRemoval(id,previousFocus:previousFocus,grab:!preserveFocus || !view.isHiddenOrHasHiddenAncestor)
        }
        return true
    }

    func closeFocused() {
        if let id = focusedLeaf?.wsLeafId { _ = closeLeaf(id) }
    }

    func killAll() { leavesList.forEach { $0.kill() } }

    // ---------------- 广播 ----------------
    private var inputTopology: [UUID: String] {
        Dictionary(uniqueKeysWithValues: leavesList.map {
            ($0.wsLeafId, $0.session?.inputIdentity.uuidString ?? "")
        })
    }
    func inputTargetTitle(_ leaf: TermTab) -> String {
        guard paneCount > 1, let index = leavesList.firstIndex(where: { $0 === leaf }) else { return leaf.wsHeadTitle }
        return String(format: L("分屏 %d · %@"), index + 1, leaf.wsHeadTitle)
    }
    var broadcastTargets: [TermTab] {
        guard validateBroadcast(), let scope = broadcastScope else { return [] }
        return scope.contexts.compactMap { pages[$0.pane] }
    }
    @objc func toggleBroadcast() { setBroadcast(!broadcast) }

    private func restoreTerminalFocus() {
        guard let window = view.window, window.attachedSheet == nil,
              let terminal = focusedLeaf?.term else { return }
        window.makeFirstResponder(terminal)
    }
    func setBroadcast(_ on: Bool, participants:Set<UUID>? = nil) {
        if !on { stopBroadcast(); restoreTerminalFocus(); return }
        guard !broadcast, broadcastRequest == nil else { return }
        let candidates = leavesList.filter { !minimized.contains($0.wsLeafId) }
        let contexts = candidates.compactMap { leaf in
            leaf.session?.inputContext(pane: leaf.wsLeafId)
        }
        guard contexts.filter({ $0.allowed }).count >= 2,
              let source = focusedLeaf?.wsLeafId,
              contexts.contains(where: { $0.pane == source && $0.allowed }),
              let window = view.window else {
            terminalInputFeedback(L("广播需要至少两个可用终端，敏感输入不可参与"), in: view)
            return
        }
        let topology = inputTopology
        let request = UUID()
        broadcastRequest = request
        let alert = NSAlert()
        alert.messageText = L("选择广播目标")
        alert.informativeText = L("逐键实时镜像到勾选的终端。忙碌或状态未知的目标可能正在运行程序；确认前请核实。输入状态或目标变化后会自动停止广播。")
        alert.addButton(withTitle: L("开启广播"))
        alert.addButton(withTitle: L("取消"))
        // Return is cancellation: enabling input replication is explicit.
        let stack = NSStackView()
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
        var choices: [(TerminalInputContext, NSButton)] = []
        for leaf in candidates {
            guard let context = contexts.first(where: { $0.pane == leaf.wsLeafId }) else { continue }
            let title = inputTargetTitle(leaf) + " · " + context.state.label
                + (context.pane == source ? " · " + L("当前输入源") : "")
            let choice = NSButton(checkboxWithTitle: title, target: nil, action: nil)
            choice.state = context.allowed && (participants?.contains(context.pane) ?? true) ? .on : .off
            choice.isEnabled = context.allowed
            choice.setAccessibilityIdentifier("broadcast-target-" + context.pane.uuidString)
            stack.addArrangedSubview(choice)
            choices.append((context, choice))
        }
        alert.accessoryView = stack
        DialogRegistry.shared.present(alert: alert, kind: "broadcast-targets", in: window,
                                      requiresExplicitAction: true) { [weak self] ok in
            guard let self, self.broadcastRequest == request else { return }
            self.broadcastRequest = nil
            guard ok else { self.restoreTerminalFocus(); return }
            let selected = choices.filter { $0.1.state == .on }.map { $0.0 }
            guard selected.count >= 2, self.inputTopology == topology,
                  self.focusedLeaf?.wsLeafId == source,
                  let scope = TerminalInputScope(selected),
                  scope.matches(self.currentInputContexts(for: scope)) else {
                terminalInputFeedback(L("广播未开启：目标或输入状态已变化，请重新选择"), in: self.view)
                return
            }
            self.broadcastScope = scope
            self.broadcastTopology = topology
            self.broadcast = true
            self.broadcastRevision &+= 1
            self.applyBroadcast()
            self.restoreTerminalFocus()
            let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
                _ = self?.validateBroadcast()
            }
            self.broadcastTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }
    private func currentInputContexts(for scope: TerminalInputScope) -> [TerminalInputContext] {
        scope.contexts.compactMap { context in
            pages[context.pane]?.session?.inputContext(pane: context.pane)
        }
    }
    @discardableResult
    private func validateBroadcast() -> Bool {
        guard broadcast else { return false }
        guard let scope = broadcastScope, inputTopology == broadcastTopology,
              scope.matches(currentInputContexts(for: scope)) else {
            stopBroadcast(changed: true)
            return false
        }
        return true
    }
    private func stopBroadcast(changed: Bool = false) {
        let wasOn = broadcast
        broadcastRequest = nil
        broadcast = false; broadcastScope = nil; broadcastTopology = [:]
        broadcastTimer?.invalidate(); broadcastTimer = nil
        if wasOn {
            broadcastRevision &+= 1
            applyBroadcast()
            if changed { terminalInputFeedback(L("广播已停止：目标或输入状态发生变化"), in: view) }
        }
    }
    private func applyBroadcast() {
        leavesList.forEach { applyMirror($0) }
        applyBorders()
        refreshBroadcastTitle()
        for (id,badge) in broadcastBadges {
            badge.isHidden = !broadcast || pages[id]?.session == nil
            let included = broadcastScope?.contexts.contains { $0.pane == id } == true
            badge.included = included
        }
        bcastBtn.isOn = broadcast
        let hint = broadcastScope.map { scope in
            scope.contexts.compactMap { pages[$0.pane].map { inputTargetTitle($0) } }.joined(separator: "\n")
        } ?? L("选择目标并开启逐键实时镜像")
        bcastBtn.toolTip=L("切换键盘输入广播 (⌘⇧B)")+"\n"+hint
    }
    var broadcastLivePaneCount:Int {
        leavesList.filter { !($0 is WorkspacePickerTab) && !$0.wsDead }.count
    }
    private func refreshBroadcastTitle() {
        let title = broadcast
            ? String(format:L("键盘广播中 · %d/%d 屏"),broadcastScope?.contexts.count ?? 0,broadcastLivePaneCount)
            : L("键盘广播：关")
        if bcastBtn.titleText != title { bcastBtn.setContent(title) }
    }
    @objc private func onPaneBroadcast(_ sender:NSButton) {
        guard validateBroadcast(),let id = leafOfBtn(sender),let scope = broadcastScope else { return }
        let included = Set(scope.contexts.map(\.pane))
        if included.contains(id) {
            let remaining = scope.contexts.filter { $0.pane != id }
            guard !remaining.isEmpty, let updated = TerminalInputScope(remaining) else { stopBroadcast(); return }
            broadcastScope = updated; broadcastRevision &+= 1; applyBroadcast()
        } else {
            // Adding a target always reconfirms live/busy context and target identity.
            stopBroadcast(); setBroadcast(true,participants:included.union([id]))
        }
        restoreTerminalFocus()
    }
    private func sendInput(_ event: MirrorEv, to session: Session) {
        guard session.alive else { return }
        switch event {
        case .key(let key, let mods):
            hb_session_key(session.sess, hb_key(rawValue: UInt32(key)), mods)
        case .unichar(let char, let mods):
            hb_session_unichar(session.sess, char, mods)
        case .paste(let text):
            text.withCString { hb_session_paste(session.sess, $0) }
        case .raw(let data):
            guard !data.isEmpty else { return }
            data.withUnsafeBytes { bytes in
                hb_session_write(session.sess, bytes.baseAddress!.assumingMemoryBound(to: CChar.self), data.count)
            }
        }
    }
    /// Checked before the source receives the event, so its own Enter cannot
    /// change the context between the local send and mirror validation.
    private func mirror(_ event: MirrorEv, source: UUID) {
        let targets = broadcastTargets
        guard broadcast else { return }
        guard targets.contains(where: { $0.wsLeafId == source }) else { return }
        for leaf in targets where leaf.wsLeafId != source {
            if let session = leaf.session { sendInput(event, to: session) }
        }
    }
    private func applyMirror(_ leaf: TermTab) {
        let source = leaf.wsLeafId
        leaf.term?.inputMirror = broadcast ? { [weak self] event in
            self?.mirror(event, source: source)
        } : nil
    }
    private func routeInput(_ event: MirrorEv) {
        guard let source = focusedLeaf, let session = source.session, session.alive else { return }
        mirror(event, source: source.wsLeafId)
        sendInput(event, to: session)
    }
    /// Dev and keyboard input share exactly the same safety checks.
    func routeWrite(_ data: Data) { routeInput(.raw(data)) }
    func routeKey(_ key: Int32, _ mods: Int32) { routeInput(.key(key, mods)) }
    func routeUnichar(_ char: UInt32, _ mods: Int32) { routeInput(.unichar(char, mods)) }

    // ---------------- Focus 模式（⌘⇧M） ----------------
    @discardableResult
    private func pinBox(_ box: NSView, in mv: NSView,
                        inset: CGFloat) -> [NSLayoutConstraint] {
        box.translatesAutoresizingMaskIntoConstraints = false
        let cs = [
            box.leadingAnchor.constraint(equalTo: mv.leadingAnchor,
                                         constant: inset),
            box.trailingAnchor.constraint(equalTo: mv.trailingAnchor,
                                          constant: -inset),
            box.topAnchor.constraint(equalTo: mv.topAnchor,
                                     constant: inset),
            box.bottomAnchor.constraint(equalTo: mv.bottomAnchor,
                                        constant: -inset),
        ]
        NSLayoutConstraint.activate(cs)
        return cs
    }

    /// 助手栏（prototype assist 栏）：右侧 Snippets 快捷发送面板。
    @objc func toggleAssist() { setAssist(!assistOn); restoreTerminalFocus() }
    func setAssist(_ on: Bool) {
        guard on != assistOn else { return }
        if on, collaboration?.drawer.isHidden == false { toggleBoard() }
        assistOn = on
        if on {
            let panel = AssistPanel(frame:.zero)
            panel.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(panel)
            let width = panel.widthAnchor.constraint(equalToConstant:300)
            assistPanel = panel; assistW = width
            NSLayoutConstraint.activate([width,panel.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-8),
                panel.topAnchor.constraint(equalTo:bodyHost.topAnchor,constant:8),
                panel.bottomAnchor.constraint(equalTo:bodyHost.bottomAnchor,constant:-8)])
            panel.onClose = { [weak self] in self?.toggleAssist() }
            panel.bind(focusedLeaf)
            panel.applyTheme(chromeTheme)
            applyAssistViewport()
        } else {
            assistPanel?.removeFromSuperview(); assistPanel = nil; assistW = nil
            bodyTrailing.constant = 0
            layoutBoard()
        }
        layoutNow()
    }

    private func applyAssistViewport() {
        guard let panel = assistPanel else { return }
        panel.isHidden = !assistVisible
        let width = min(340,max(288,round(view.bounds.width * 0.24)))
        assistW?.constant = width
        bodyTrailing.constant = assistVisible ? -width-8 : 0
    }

    @objc func toggleFocusMode() {
        focusMode = false
    }

    // ---------------- 渲染 ----------------
    private func boxFor(_ n: WsModel.Node) -> NSView? {
        guard let id = n.leafId else { return nil }
        if let b = boxes[id] { return b }
        guard let leaf = pages[id] else { return nil }
        // Pane margins belong to the workspace root; nested leaves have none.
        let box = WorkspacePaneView()
        box.wantsLayer = true
        box.layer?.cornerRadius = isWorkspace ? 8 : 0
        box.layer?.masksToBounds = true
        box.layer?.borderWidth = 1.5
        box.layer?.borderColor = NSColor.clear.cgColor
        let head = buildHead(id: id, leaf: leaf)
        let content = leaf.view
        [head, content].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false }
        box.addSubview(head); box.addSubview(content)
        let hh = head.heightAnchor.constraint(equalToConstant: WorkspacePaneHeader.height)
        NSLayoutConstraint.activate([
            head.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            head.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            head.topAnchor.constraint(equalTo: box.topAnchor),
            hh,
            content.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            content.topAnchor.constraint(equalTo: head.bottomAnchor),
            content.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])
        head.isHidden = !isWorkspace
        hh.constant = isWorkspace ? (head as? WorkspacePaneHeader)?.preferredHeight ?? WorkspacePaneHeader.height : 0
        headH[id] = hh
        // margin 容器（splitView arranged 子级）
        let mv = NSView()
        mv.translatesAutoresizingMaskIntoConstraints = false
        mv.addSubview(box)
        pinBox(box, in: mv, inset: 0)
        box.actionGroup = head.subviews.compactMap { $0 as? NSStackView }.first
        (head as? WorkspacePaneHeader)?.onFocus = { [weak box] in box?.updateActions() }
        box.titleGlyph = leaf.wsHeadIconName
        box.titleLabel = headBtns[id]?.lbl; box.titleIcon = headBtns[id]?.img
        boxes[id] = box
        margins[id] = mv
        heads[id] = head
        box.setAccessibilityIdentifier("pane-\(id.uuidString.prefix(8))")
        return box
    }

    private func buildHead(id: UUID, leaf: TermTab) -> NSView {
        let h = WorkspacePaneHeader()
        h.wantsLayer = true
        let ic = NSImageView(image: hbIcon(leaf.wsHeadIconName, size: 13,
                                           tint: chromeTheme.title.color))
        let lbl = WorkspaceChromeLabel(labelWithString: leaf.paneDisplayTitle)
        lbl.font = .systemFont(ofSize: 12)
        lbl.usesGrayscaleAntialiasing = true
        lbl.textColor = chromeTheme.title.color
        lbl.lineBreakMode = .byTruncatingTail
        func headBtn(_ icon: String, _ act: Selector, _ aid: String,
                     _ tip: String) -> WorkspacePaneAction {
            let b = WorkspacePaneAction(icon:icon,isClose:aid == "pane-close",target:self,action:act)
            b.toolTip = tip
            b.setAccessibilityLabel(tip)
            b.identifier = NSUserInterfaceItemIdentifier(
                "\(aid)-\(id.uuidString.prefix(8))")
            b.setAccessibilityIdentifier(aid)
            return b
        }
        let shr = headBtn("broadcast", #selector(onHeadShare(_:)),
                          "pane-share", L("共享"))
        let eye = headBtn("eye", #selector(onHeadWatch(_:)),
                          "pane-watch", L("监控设置"))
        let reconn = headBtn("refresh", #selector(onHeadReconn(_:)),
                             "pane-reconn", L("重新连接"))
        reconn.isHidden = !leaf.wsDead
        let x = headBtn("x", #selector(onHeadClose(_:)),
                        "pane-close", L("关闭分屏"))
        x.isHidden = paneCount < 2
        eye.mode = leaf.watchOn ? .on : .plain
        shr.mode = leaf.shareOn ? .share : .plain
        // Empty slots have no session to share or monitor.
        shr.isHidden = leaf is WorkspacePickerTab
        eye.isHidden = leaf is WorkspacePickerTab
        // watch 命中角标（对齐 hb_window_set_watch_dot）
        let badge = NSTextField(labelWithString: "")
        badge.font = .systemFont(ofSize: 11, weight: .bold)
        let minimize=headBtn("minus",#selector(minimizeMember(_:)),"pane-minimize",L("最小化成员，保留后台终端"))
        minimize.isHidden = collaboration == nil || leaf is WorkspacePickerTab || leaf.wsDead
        let actions = WorkspacePaneActions(views: [shr, eye, reconn, minimize, x])
        let bc = WorkspaceBroadcastPill(target:self,action:#selector(onPaneBroadcast(_:)))
        bc.identifier = NSUserInterfaceItemIdentifier("pane-broadcast-\(id.uuidString.prefix(8))")
        bc.setAccessibilityIdentifier("pane-broadcast")
        broadcastBadges[id] = bc; bc.isHidden = true
        actions.setAccessibilityIdentifier("pane-actions-"+id.uuidString.prefix(8))
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 10
        h.install(icon:ic,title:lbl,pill:bc,badge:badge,actions:actions)
        if !(leaf is WorkspacePickerTab) {
            h.onRename = { [weak self,weak leaf] draft in
                guard let self,let leaf,self.pages[id] === leaf else { return }
                leaf.renamePane(draft)
                self.renderLeafMetadata(id)
            }
        }
        h.setAccessibilityHelp(h.dragHint)
        // 点击 head 区聚焦该 pane
        h.identifier = NSUserInterfaceItemIdentifier(
            "panehead-\(id.uuidString.prefix(8))")
        h.onSelect = { [weak self] in if let self, let n = self.model.leaf(id) { self.focus(n,grab:true) } }
        h.permitsPointerTracking = { [weak self,weak h,weak leaf] event in
            guard let self,let h,let leaf,let window=self.view.window,
                  h.window === window,event.window === window,window.isVisible,!window.isMiniaturized,
                  !h.isHiddenOrHasHiddenAncestor,h.isDescendant(of:self.view),
                  self.pages[id] === leaf,leaf.wsLeaf === self else { return false }
            if event.type == .leftMouseDown {
                guard let root=window.contentView else { return false }
                return root.hitTest(root.convert(event.locationInWindow,from:nil)) === h
            }
            return true
        }
        h.onDragBegin = { [weak self,weak h] in
            guard let self,let window = self.view.window as? MainWindow else { return }
            h?.onDragCancelled = { [weak window] in window?.cancelDocking() }
            window.beginPaneDrag(from:self,id:id)
        }
        h.onDrag = { [weak self] event,ended in
            guard let self, let window = self.view.window as? MainWindow else { return }
            window.dragPane(from:self,id:id,event:event,ended:ended)
        }
        headBtns[id] = (ic, lbl, reconn, eye, shr, minimize, badge, x)
        return h
    }

    @objc private func onPaneClick(_ g: NSClickGestureRecognizer) {
        guard let aid = g.view?.identifier?.rawValue,
              aid.hasPrefix("panehead-") else { return }
        let hex = String(aid.dropFirst(9))
        if let n = model.leaves.first(where: {
            $0.leafId?.uuidString.hasPrefix(hex) == true }) {
            focus(n, grab: true)
        }
    }
    private func leafOfBtn(_ b: NSButton) -> UUID? {
        guard let s = b.identifier?.rawValue,
              let dash = s.lastIndex(of: "-") else { return nil }
        let hex = String(s[s.index(after: dash)...])
        return model.leaves.first(where: {
            $0.leafId?.uuidString.hasPrefix(hex) == true })?.leafId
    }
    @objc private func onHeadWatch(_ b: NSButton) {
        leafOfBtn(b).flatMap { pages[$0] }?.openWatch()
    }
    @objc private func onHeadReconn(_ b: NSButton) {
        leafOfBtn(b).flatMap { pages[$0] }?.wsReconnect()
    }
    @objc private func onHeadClose(_ b: NSButton) {
        guard paneCount > 1 else { return }
        leafOfBtn(b).map { _ = closeLeaf($0) }
    }
    @objc private func onSearchBtn() { openFind() }
    @objc private func onShareBtn() {
        guard let leaf = focusedLeaf, let s = leaf.session
        else { return }
        presentShare(s,leaf.shareTitle,leaf.shareHost,view.window as? MainWindow)
    }
    @objc private func onHeadShare(_ b: NSButton) {
        guard let id = leafOfBtn(b), let source = pages[id],
              !(source is WorkspacePickerTab) else { return }
        // Prototype openShareModal(tabId) resolves the focused session. Unlike
        // watch/reconnect, a header share action does not select its own pane.
        onShareBtn()
    }
    /// 叶共享态变化 → bar 按钮文案 + tab 蓝点（对齐 wire_refresh）。
    func syncShareState() {
        tab?.shareOn = leavesList.contains { $0.shareOn }
        metadataRefresh.invalidate()
    }
    private func renderShareState() {
        let on = focusedLeaf?.shareOn == true
        let title = on ? L("共享中") : L("共享")
        if shareBtn.titleText != title {
            shareBtn.setContent(title, icon: "broadcast")
        }
        shareBtn.mode = on ? .share : .plain
        if let id = model.focused.leafId,
           let hb = headBtns[id] {
            hb.share.mode = pages[id]?.shareOn == true ? .share : .plain
        }
        updateStatus()
    }

    /// ⌘F：焦点 pane 的查找栏（findHost 承载，绑定打开时的焦点 term）。
    private lazy var findBar: FindBar = {
        let b = FindBar()
        b.onClose = { [weak self] in self?.closeFind() }
        return b
    }()
    private var findTerm: TerminalView?
    var isFindOpen: Bool { findTerm != nil }

    func openFind() {
        // Terminal find is retired; Cmd-F remains available to the remote shell.
    }
    func closeFind() {
        findTerm?.findClear()
        findTerm?.onFindClose = nil
        findTerm = nil
        setFindBar(nil)
        if let f = focusedLeaf { view.window?.makeFirstResponder(f.term) }
    }
    /// dev hook：find 计数 n/总数
    var findCountText: String { findTerm == nil ? "" : findBar.countText }
    /// dev hook：设 find needle
    func devFindSet(_ s: String) {
        // Retired screenshot state.
    }
    /// dev hook：find 上/下一条
    func devFindStep(_ dir: Int) {
        // Retired screenshot state.
    }
    /// dev hook：聚焦第 i 个 pane
    func devFocusPane(_ i: Int) {
        let ls = model.leaves
        guard i >= 0 && i < ls.count else { return }
        focus(ls[i], grab: true)
    }
    /// dev hook：工作区状态摘要（panes/focused/broadcast/focusMode）
    var devState: String {
        "panes=\(model.leafCount) focused=\(model.focused.leafId != nil) " +
        "broadcast=\(broadcast ? 1 : 0) focus=\(focusMode ? 1 : 0) " +
        "find=\(findTerm == nil ? "off" : findBar.countText) " +
        "targets=\(broadcastScope?.contexts.count ?? 0) " +
        "inputs=" + leavesList.map { leaf in
            let context = leaf.session?.inputContext(pane: leaf.wsLeafId)
            return "\(leaf.wsLeafId):\(context.map { String(describing: $0.state) } ?? "ended")"
        }.joined(separator: ",")
    }

    /// 方向移动焦点（⌘⌥方向，对齐 hb_workspace_move_focus 几何最近）。
    func moveFocus(dir: Int) {   // 0左 1右 2上 3下
        guard !focusMode, let cur = focusedLeaf?.wsLeafId,
              let cbox = boxes[cur] else { return }
        let p0 = cbox.convert(
            NSPoint(x: cbox.bounds.midX, y: cbox.bounds.midY), to: view)
        var best: WsModel.Node?
        var bestD = CGFloat.greatestFiniteMagnitude
        for n in model.leaves where n.leafId != cur {
            guard let id = n.leafId, !minimized.contains(id), let b = boxes[id] else { continue }
            let p = b.convert(
                NSPoint(x: b.bounds.midX, y: b.bounds.midY), to: view)
            let dx = p.x - p0.x, dy = p.y - p0.y
            // 只取目标方向上的候选；mac 坐标 y 向上 → dir 2上=dy>0
            if (dir == 0 && dx >= -1) || (dir == 1 && dx <= 1) ||
               (dir == 2 && dy <= 1) || (dir == 3 && dy >= -1) { continue }
            let d = dir <= 1 ? abs(dx) + abs(dy) * 2
                             : abs(dy) + abs(dx) * 2
            if d < bestD { bestD = d; best = n }
        }
        if let best { focus(best, grab: true) }
    }

    func paneAt(_ windowPoint:NSPoint) -> (UUID,NSRect)? {
        guard let window=view.window,window.attachedSheet == nil,
              let hit=WindowOverlay.hit(in:window,at:windowPoint) else { return nil }
        for node in model.leaves {
            guard let id = node.leafId,let box = boxes[id] else { continue }
            let rect = box.convert(box.bounds,to:nil)
            if rect.contains(windowPoint),!box.isHiddenOrHasHiddenAncestor,
               hit === box || hit.isDescendant(of:box) { return (id,rect) }
        }
        return nil
    }

    private func render(_ n: WsModel.Node) -> NSView? {
        if n.isLeaf {
            guard let id = n.leafId else { return nil }
            if minimized.contains(id) { return nil }
            _ = boxFor(n)                     // 确保 box+margin 已建
            return margins[id]
        }
        guard let a = n.a, let b = n.b else { return nil }
        // Collapse only the presentation tree. Keep model, sessions and ratios intact.
        guard let va=render(a) else { return render(b) }
        guard let vb=render(b) else { return va }
        let sv = WsSplitView()
        sv.isVertical = n.horizontal   // true → 左右排布（split right）
        sv.dividerStyle = .thin
        sv.delegate = self
        sv.reset = { [weak self,weak n] in
            guard let self,let n else { return }; n.frac = 0.5; self.layoutNow()
        }
        sv.addArrangedSubview(va); sv.addArrangedSubview(vb)
        splitOf[ObjectIdentifier(n)] = (sv, n)
        return sv
    }

    private func rebuild() {
        assistPanel?.bind(focusedLeaf)
        SessionLayoutEvents.changed()
        treeView?.removeFromSuperview()
        splitOf.removeAll()
        let tv = render(model.root)
        tv?.translatesAutoresizingMaskIntoConstraints = false
        if let tv {
            let inset: CGFloat = isWorkspace || collaboration != nil ? 6 : 0
            bodyHost.addSubview(tv)
            NSLayoutConstraint.activate([
                tv.leadingAnchor.constraint(equalTo: bodyHost.leadingAnchor,constant:inset),
                tv.trailingAnchor.constraint(
                    equalTo: bodyHost.trailingAnchor,constant:-inset),
                tv.topAnchor.constraint(equalTo: bodyHost.topAnchor,constant:inset),
                tv.bottomAnchor.constraint(equalTo: bodyHost.bottomAnchor,constant:-inset),
            ])
        }
        treeView = tv
        let single = !isWorkspace && collaboration == nil
        for (id, h) in heads {
            headBtns[id]?.close.isHidden = paneCount < 2
            headBtns[id]?.minimize.isHidden = collaboration == nil || pages[id] is WorkspacePickerTab || pages[id]?.wsDead != false
            h.needsLayout=true
            h.isHidden = single
            headH[id]?.constant = single ? 0 : (h as? WorkspacePaneHeader)?.preferredHeight ?? WorkspacePaneHeader.height
            // Layout edits retain the panes' presentation. Only an explicitly
            // installed Workspace plays the staggered startPaneEntrance().
            boxes[id]?.layer?.cornerRadius = single ? 0 : 8
        }
        applyBorders()
        updateTitle()
        syncBarButtons()
        applyChrome(chromeTheme); applyBroadcast(); tab?.syncFromWorkspace()
        // frac 要等 splitView 有 frame 后才能写
        DispatchQueue.main.async { [weak self] in self?.applyFractions() }
    }

    private func applyFractions() {
        let wasApplying = applyingFractions
        applyingFractions = true
        defer { applyingFractions = wasApplying }
        // Parent dimensions must settle before applying a nested ratio. Native
        // resize notifications during this pass must not replace model intent.
        func apply(_ node: WsModel.Node) {
            if let value = splitOf[ObjectIdentifier(node)] {
                applyFrac(value.sv,node:node)
                value.sv.layoutSubtreeIfNeeded()
            }
            if let a = node.a { apply(a) }
            if let b = node.b { apply(b) }
        }
        apply(model.root)
    }
    private func applyFrac(_ sv: NSSplitView, node: WsModel.Node) {
        guard sv.arrangedSubviews.count == 2 else { return }
        let dim = node.horizontal ? sv.bounds.width : sv.bounds.height
        guard dim > 1 else { return }
        let wasApplying = applyingFractions
        applyingFractions = true
        defer { applyingFractions = wasApplying }
        sv.setPosition(dim * CGFloat(node.frac)-sv.dividerThickness/2, ofDividerAt: 0)
    }

    func splitView(_ sv:NSSplitView,constrainMinCoordinate proposed:CGFloat,ofSubviewAt index:Int) -> CGFloat {
        (sv.isVertical ? sv.bounds.width : sv.bounds.height)*0.18-sv.dividerThickness/2
    }
    func splitView(_ sv:NSSplitView,constrainMaxCoordinate proposed:CGFloat,ofSubviewAt index:Int) -> CGFloat {
        (sv.isVertical ? sv.bounds.width : sv.bounds.height)*0.82-sv.dividerThickness/2
    }

    // 拖动 → frac 回写模型
    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !applyingFractions,!awaitingRestoredLayout, let sv = notification.object as? NSSplitView else { return }
        // Full-screen transitions also post resize notifications with rounded pane sizes.
        guard (sv as? WsSplitView)?.editingDivider == true else { return }
        SessionLayoutEvents.changed()
        for (_, v) in splitOf where v.sv === sv {
            guard sv.arrangedSubviews.count == 2 else { continue }
            let dim = v.node.horizontal ? sv.bounds.width
                                        : sv.bounds.height
            let aDim = v.node.horizontal
                ? sv.arrangedSubviews[0].frame.width
                : sv.arrangedSubviews[0].frame.height
            if dim > 1 { v.node.frac = Float(min(0.82,max(0.18,(aDim+sv.dividerThickness/2) / dim))) }
        }
    }

    private func applyBorders() {
        let single = !isWorkspace && collaboration == nil
        for (id, b) in boxes {
            let included = broadcastScope?.contexts.contains(where: { $0.pane == id }) == true
            let membership: WorkspacePaneAppearance.Membership = included ? .target
                : broadcast && pages[id]?.session != nil ? .excluded : .none
            (b as? WorkspacePaneView)?.configureAppearance(theme:chromeTheme,
                focused:model.focused.leafId == id,membership:membership,single:single)
        }
    }

    private func updateTitle() {
        if isWorkspace {
            ttLabel.stringValue = String(format: L("工作区 · %d 分屏"), model.leafCount)
            ttIcon.image = hbIcon("cols", size: 15,
                                  tint: chromeTheme.title.color)
        } else if let f = focusedLeaf {
            ttLabel.stringValue = f.wsBarTitle
            ttIcon.image = hbIcon(f.wsIconName, size: 15,
                                  tint: chromeTheme.title.color)
        } else {
            ttLabel.stringValue = L("工作区")
        }
    }

    @objc private func onWatchBtn() { focusedLeaf?.openWatch() }
    @objc private func onReconnBtn() { focusedLeaf?.wsReconnect() }
}
