import AppKit
import CoreText
import HarborKit

/// The SVG is 17pt; the prototype's 6x8 padding and inline line box make
/// a 33x30 target. Keep the native action, tooltip and accessibility behavior.
class TitlebarIconButton: FocusVisibleButton {
    private var hovered = false
    var highlightsForegroundOnHover = false { didSet { restyle() } }
    /// Custom vector images draw their own tint rather than contentTintColor.
    var iconName: String? { didSet { restyle() } }
    override init(frame: NSRect) {
        super.init(frame: frame)
        title = ""; isBordered = false; wantsLayer = true
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false
        layer?.cornerRadius = 7
        layer?.hbBgResolver = { [weak self] in self?.restyle();return self?.layer?.backgroundColor }
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner: self,userInfo: nil))
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        // AppKit updates a button's backing layer while laying out its cell.
        // Preserve the absolute badge's overflow after that update as well.
        layer?.masksToBounds = false
    }
    override var isEnabled: Bool { didSet { restyle() } }
    override func mouseEntered(with event: NSEvent) { hovered = true; restyle() }
    override func mouseExited(with event: NSEvent) { hovered = false; restyle() }
    override func viewDidHide() { super.viewDidHide(); hovered = false; restyle() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { hovered = false; restyle() }
    }
    private func restyle() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.backgroundColor = hovered && isEnabled ? (Theme.appThemeID == nil ? NSColor.white.withAlphaComponent(0.08) : Theme.c("titlebarHoverStrong").color).cgColor : nil
        if highlightsForegroundOnHover {
            contentTintColor = hovered && isEnabled && Theme.appThemeID != nil
                ? Theme.c("titlebarTabText").color : Theme.titlebarText.color
        }
        if let iconName {
            image = hbIcon(iconName,size: IconMetrics.titlebar,
                tint: highlightsForegroundOnHover && hovered && isEnabled && Theme.appThemeID != nil
                    ? Theme.c("titlebarTabText").color : Theme.titlebarText.color)
        }
        CATransaction.commit()
    }
}

/// Native text-field cell insets and line leading are asymmetric at this size.
/// Center the visible digit contours, keeping NSTextField's value/font API.
private final class UnreadBadgeLabel: NSTextField {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let font else { return }
        let value = NSAttributedString(string:stringValue,attributes:[.font:font,.foregroundColor:NSColor.white])
        let line = CTLineCreateWithAttributedString(value)
        let ink = CTLineGetBoundsWithOptions(line,.useGlyphPathBounds)
        guard !ink.isEmpty else { return }
        context.saveGState()
        if isFlipped {
            context.translateBy(x:0,y:bounds.minY+bounds.maxY)
            context.scaleBy(x:1,y:-1)
        }
        context.textMatrix = .identity
        context.textPosition = CGPoint(x:bounds.midX-ink.midX,y:bounds.midY-ink.midY)
        CTLineDraw(line,context)
        context.restoreGState()
    }
}

final class UnreadBadge: NSView {
    let label: NSTextField = UnreadBadgeLabel(labelWithString: "")
    private(set) var count = 0
    private static let font = NSFont.systemFont(ofSize: 10,weight: .semibold)
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityIdentifier("bell-badge")
        wantsLayer = true; layer?.hbBg = "red"; layer?.cornerRadius = 8
        label.font = Self.font; label.textColor = .white; label.alignment = .center
        label.setAccessibilityElement(false)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor,constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor,constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.heightAnchor.constraint(equalToConstant: ceil(NSLayoutManager().defaultLineHeight(for: Self.font))),
        ])
        autoresizingMask = [.minXMargin,.minYMargin]
        setCount(0)
    }
    required init?(coder: NSCoder) { nil }
    override var intrinsicContentSize: NSSize {
        NSSize(width: max(16,ceil((label.stringValue as NSString).size(withAttributes: [.font:Self.font]).width)+8),height: 16)
    }
    func setCount(_ value: Int) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        count = max(0,value); label.stringValue = String(count); isHidden = count == 0
        invalidateIntrinsicContentSize()
        frame.size = intrinsicContentSize
        if let parent = superview {
            frame.origin = NSPoint(x: parent.bounds.maxX-frame.width,
                y: parent.isFlipped ? parent.bounds.minY : parent.bounds.maxY-frame.height)
            autoresizingMask = parent.isFlipped ? [.minXMargin,.maxYMargin] : [.minXMargin,.minYMargin]
        }
        needsLayout = true
        CATransaction.commit()
    }
    override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); setCount(count) }
    // The badge is an overlay on the bell, not a second click target.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class WindowChromeBar: NSView {
    let strip: TabStrip
    let sidebar, bell: TitlebarIconButton
    private let separator = PassView()
    private(set) var paneDropActive = false
    private lazy var dropMotion:ControlColorMotion = {
        let motion = ControlColorMotion(in:self,duration:0.15,reducedMotion:.preserve,interpolationSpaces:[.oklab])
        motion.onUpdate = { [weak self] in self?.applyDropColors() }
        return motion
    }()
    var displayedDropColors:[NSColor] { dropMotion.colors }
    func setPaneDropActive(_ value:Bool) {
        guard paneDropActive != value else { return }
        paneDropActive = value
        // Removing the reference class removes its transition declaration too.
        // Only entry interpolates; exit restores the resting surface directly.
        restyleDrop(animated:value)
    }
    static func paneDetachHit(_ point:NSPoint,titlebar:NSRect) -> Bool {
        point.x >= titlebar.minX && point.x <= titlebar.maxX && point.y >= titlebar.minY-8
    }
    func acceptsPaneDetach(at point:NSPoint) -> Bool {
        !isHiddenOrHasHiddenAncestor && Self.paneDetachHit(point,titlebar:convert(bounds,to:nil))
    }
    private func restyleDrop(animated:Bool) {
        let a = Theme.blue,b = Theme.c("titlebar"),amount = paneDropActive ? 0.14 : 0
        let background = Theme.RGBA(r:a.r*amount+b.r*(1-amount),g:a.g*amount+b.g*(1-amount),b:a.b*amount+b.b*(1-amount))
        dropMotion.set([background.color,a.withAlpha(paneDropActive ? a.a : 0).color,
                        Theme.c("accent-border").withAlpha(paneDropActive ? Theme.c("accent-border").a : 0).color],animated:animated)
        applyDropColors()
    }
    private func applyDropColors() {
        CATransaction.begin();CATransaction.setDisableActions(true)
        layer?.backgroundColor = dropMotion.colors.first?.cgColor
        CATransaction.commit();needsDisplay = true
    }
    init(strip: TabStrip, sidebar: TitlebarIconButton, bell: TitlebarIconButton) {
        self.strip = strip; self.sidebar = sidebar; self.bell = bell
        super.init(frame: NSRect(x: 0,y: 0,width: 1400,height: 52))
        setAccessibilityIdentifier("window-chrome")
        wantsLayer = true
        layer?.hbBgResolver = { [weak self] in
            self?.restyleDrop(animated:self?.paneDropActive == true);return self?.dropMotion.colors.first?.cgColor
        }
        for view in [strip,bell,sidebar] { addSubview(view) }
        separator.setAccessibilityIdentifier("titlebar-separator")
        separator.wantsLayer = true
        separator.layer?.hbBgResolver = {
            Theme.appThemeID == nil ? NSColor.clear.cgColor : Theme.c("titlebarBorder").color.cgColor
        }
        addSubview(separator)
        sidebar.isHidden = true
        needsLayout = true; layoutSubtreeIfNeeded()
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidHide() { super.viewDidHide();setPaneDropActive(false) }
    override func viewWillMove(toSuperview newSuperview:NSView?) {
        if newSuperview == nil { setPaneDropActive(false) }
        super.viewWillMove(toSuperview:newSuperview)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { setPaneDropActive(false) }
    }
    override func draw(_ dirtyRect:NSRect) {
        let colors = displayedDropColors
        guard colors.count == 3 else { return }
        // CSS inset shadows live inside the padding box, above its background.
        // Keep the existing1px bottom border outside both inset shadows.
        colors[2].setFill()
        let ring = NSBezierPath(rect:NSRect(x:0,y:1,width:bounds.width,height:max(0,bounds.height-1)))
        if bounds.width>2,bounds.height>3 {
            ring.appendRect(NSRect(x:1,y:2,width:bounds.width-2,height:bounds.height-3))
        }
        ring.windingRule = .evenOdd;ring.fill()
        colors[1].setFill()
        NSRect(x:0,y:1,width:bounds.width,height:2).fill()
    }
    override func mouseDown(with event: NSEvent) {
        guard event.type == .leftMouseDown, let window, let superview,
              hitTest(superview.convert(event.locationInWindow,from:nil)) === self else { return }
        window.performDrag(with:event)
    }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); needsLayout = true }
    override func layout() {
        super.layout()
        // CSS height52 includes its bottom1px border. Center children in
        // the51px content box above that border, not in the entire surface.
        let contentHeight = max(0,bounds.height-1)
        let y = 1+(contentHeight-30)/2
        sidebar.frame = sidebar.isHidden ? .zero : NSRect(x:bounds.maxX-47,y:y,width:33,height:30)
        bell.frame = NSRect(x: bounds.maxX-47-(sidebar.isHidden ? 0 : 39),y: y,width: 33,height: 30)
        // 84 preserves the native traffic-light slot (14 + 52 + 8 + 10 in CSS).
        strip.frame = NSRect(x: 84,y: 1,width: max(0,bell.frame.minX-10-84),height: contentHeight)
        separator.frame = NSRect(x: 0,y: 0,width: bounds.width,height: 1)
    }
}
