import AppKit
import CHarbor
import HarborKit

private final class SidebarDocument: NSView { override var isFlipped: Bool { true } }

/// The account chip stays reachable; only navigation scrolls in a short window.
final class SidebarView: NSView {
    var onSelect: ((Int) -> Void)?
    private var items: [SideItem] = []
    private var orderedItems: [SideItem] = []
    private let navigation = NSScrollView()
    private let document = SidebarDocument()
    private let edge = NSView(), separator = NSView()
    let account = SidebarAccountChip()
    private var accountObserver: NSObjectProtocol?
    var compact = false {
        didSet {
            guard oldValue != compact else { return }
            items.forEach { $0.compact = compact }; account.compact = compact
            needsLayout = true
        }
    }
    init() {
        super.init(frame: .zero)
        wantsLayer = true; layer?.hbBg = "sidebar"
        edge.wantsLayer = true; edge.layer?.hbBg = "line"
        separator.wantsLayer = true; separator.layer?.hbBg = "line"
        separator.setAccessibilityIdentifier("sidebar-separator")
        navigation.drawsBackground = false; navigation.borderType = .noBorder
        navigation.hasVerticalScroller = true; navigation.autohidesScrollers = true
        navigation.scrollerStyle = .overlay; navigation.documentView = document
        navigation.setAccessibilityIdentifier("sidebar-navigation")
        [edge,separator,navigation,account].forEach { addSubview($0) }
        let order = kSections.indices.sorted { a,b in
            func rank(_ index: Int) -> Int { kSections[index].id == "sessions" ? 1 : index == 0 ? 0 : index+1 }
            return rank(a)<rank(b)
        }
        var routed: [Int:SideItem] = [:]
        for index in order {
            let section = kSections[index]
            let row = SideItem(index: index,icon: section.icon,title: section.title)
            row.onTap = { [weak self] index in self?.select(index); self?.onSelect?(index) }
            routed[index] = row; orderedItems.append(row); document.addSubview(row)
        }
        items = kSections.indices.compactMap { routed[$0] }
        account.target = self; account.action = #selector(accountTap)
        accountObserver = NotificationCenter.default.addObserver(forName: .hbSyncChanged,object: nil,queue: .main) {
            [weak self] _ in self?.refreshAccount()
        }
        refreshAccount(); select(0)
    }
    required init?(coder: NSCoder) { nil }
    deinit { if let accountObserver { NotificationCenter.default.removeObserver(accountObserver) } }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); needsLayout = true }
    override func layout() {
        super.layout()
        let width = max(0,bounds.width-21)
        edge.frame = NSRect(x: bounds.maxX-1,y: 0,width: 1,height: bounds.height)
        account.frame = NSRect(x: 10,y: 14,width: width,height: account.intrinsicContentSize.height)
        separator.frame = NSRect(x: 16,y: account.frame.maxY+10,width: max(0,bounds.width-33),height: 1)
        let bottom = separator.frame.maxY+10
        navigation.frame = NSRect(x: 10,y: bottom,width: width,height: max(0,bounds.height-14-bottom))
        let offset = navigation.contentView.bounds.origin.y
        let height = CGFloat(orderedItems.count)*SideItem.rowHeight+CGFloat(max(0,orderedItems.count-1))*2
        document.frame = NSRect(x: 0,y: 0,width: width,height: height)
        // macOS may reserve a legacy scrollbar gutter even when overlay
        // was requested. Fit rows to the actual clip view, especially at 62pt.
        navigation.tile()
        let navigationWidth = navigation.contentView.bounds.width
        document.frame.size.width = navigationWidth
        for (index,row) in orderedItems.enumerated() {
            row.frame = NSRect(x: 0,y: CGFloat(index)*(SideItem.rowHeight+2),width: navigationWidth,height: SideItem.rowHeight)
        }
        navigation.contentView.scroll(to: NSPoint(x: 0,y: min(offset,max(0,height-navigation.contentSize.height))))
        navigation.reflectScrolledClipView(navigation.contentView)
        account.layoutSubtreeIfNeeded()
    }
    @objc private func accountTap() {
        if let index = kSections.firstIndex(where: { $0.id == "account" }) { select(index); onSelect?(index) }
    }
    private func refreshAccount() {
        let service = SyncService.shared
        account.apply(SidebarAccountPresentation(state: service.state,email: service.email,status: service.statusText))
        needsLayout = true
    }
    func select(_ index: Int) {
        guard items.indices.contains(index) else { return }
        for (i,item) in items.enumerated() { item.isOn = i == index }
        _ = items[index].scrollToVisible(items[index].bounds)
    }
}

final class SideItem: FocusVisibleView {
    var onTap: ((Int) -> Void)?
    var isOn = false { didSet { if oldValue != isOn { restyle(animated:true) } } }
    var compact = false { didSet { needsDisplay = true } }
    let index: Int
    let iconName, title: String
    private(set) var hovered = false
    private var tracking: NSTrackingArea?
    private var colorTimer: Timer?
    private var motionObserver: NSObjectProtocol?, closeObserver: NSObjectProtocol?
    private var colorStart: TimeInterval = 0
    private var fromBackground = NSColor.clear, fromIcon = NSColor.clear
    private var toBackground = NSColor.clear, toIcon = NSColor.clear
    private var initialized = false
    private var spaceArmed = false
    private var keyboardFocused = false
    private var resignObserver: NSObjectProtocol?
    static let font = NSFont.systemFont(ofSize: 13.5)
    static let lineHeight = ceil(NSLayoutManager().defaultLineHeight(for: font))
    static var rowHeight: CGFloat { max(20,lineHeight)+18 }
    static let iconSize: CGFloat = 17, iconStroke: CGFloat = 1.85
    static let transitionDuration: TimeInterval = 0.16
    static let iconTransitionDuration: TimeInterval = 0.14
    var backgroundColor: NSColor? { isOn ? Theme.sidebarAct.color : hovered ? Theme.hover.color : nil }
    var iconColor: NSColor { isOn ? Theme.blue.color : hovered ? Theme.text.color : Theme.text2.color }
    var iconSlot: NSRect { NSRect(x: compact ? bounds.midX-10 : 12,y: bounds.midY-10,width: 20,height: 20) }
    var iconRect: NSRect { NSRect(x:iconSlot.midX-8.5,y:iconSlot.midY-8.5,width:17,height:17) }
    var titleRect: NSRect { NSRect(x: 42,y: (bounds.height-Self.lineHeight)/2,width: max(0,bounds.width-54),height: Self.lineHeight) }
    init(index: Int,icon: String,title: String) {
        self.index = index; self.iconName = icon; self.title = title
        super.init(frame: .zero)
        wantsLayer = true
        focusRingType = .exterior
        layer?.hbBgResolver = { [weak self] in self?.restyle(animated:false); return NSColor.clear.cgColor }
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil,queue:.main) { [weak self] _ in
            if ViewEntrance.reduceMotion { self?.restyle(animated:false) }
        }
        toolTip = title; setAccessibilityIdentifier("sidebar-section-\(index)")
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { nil }
    deinit {
        colorTimer?.invalidate()
        if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) }
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver); self.closeObserver = nil }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver); self.resignObserver = nil }
        if let window {
            closeObserver = NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:.main) { [weak self] _ in self?.spaceArmed = false; self?.restyle(animated:false) }
            resignObserver = NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:window,queue:.main) { [weak self] _ in self?.spaceArmed = false }
        } else { hovered = false; spaceArmed = false; keyboardFocused = false }
        restyle(animated:false)
    }
    override func viewDidHide() { super.viewDidHide(); hovered = false; spaceArmed = false; keyboardFocused = false; restyle(animated:false) }
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            keyboardFocused = true
            _ = scrollToVisible(bounds)
            noteFocusRingMaskChanged()
        }
        return accepted
    }
    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { spaceArmed = false; keyboardFocused = false; noteFocusRingMaskChanged() }
        return accepted
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        guard keyboardFocused, KeyboardFocusVisibility.isVisible(in: window), window?.firstResponder === self else { return }
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
    }
    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty,
              [36,76,49].contains(event.keyCode) else { super.keyDown(with:event); return }
        guard !event.isARepeat, window?.firstResponder === self, !isHiddenOrHasHiddenAncestor else { return }
        if event.keyCode == 49 { spaceArmed = true }
        else { onTap?(index) }
    }
    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            let activate = spaceArmed && window?.firstResponder === self && !isHiddenOrHasHiddenAncestor
                && event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty
            spaceArmed = false
            if activate { onTap?(index) }
        } else if ![36,76].contains(event.keyCode) { super.keyUp(with:event) }
    }
    /// Restart from the current rendered colors, so quick pointer/selection
    /// changes never jump through an obsolete endpoint. The timer owns no state
    /// transitions or navigation, only a brief vector redraw at display cadence.
    private func restyle(animated:Bool) {
        let current = displayedColors
        colorTimer?.invalidate(); colorTimer = nil
        fromBackground = current.background; fromIcon = current.icon
        toBackground = backgroundColor ?? .clear; toIcon = iconColor
        let visible = window?.isVisible == true && !isHiddenOrHasHiddenAncestor
        if initialized, animated, visible, !ViewEntrance.reduceMotion,
           fromBackground != toBackground || fromIcon != toIcon {
            colorStart = ProcessInfo.processInfo.systemUptime
            let timer = Timer(timeInterval:1.0/60,repeats:true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                if ViewEntrance.reduceMotion || self.window?.isVisible != true || self.isHiddenOrHasHiddenAncestor || ProcessInfo.processInfo.systemUptime-self.colorStart >= Self.transitionDuration {
                    self.restyle(animated:false)
                } else { self.needsDisplay = true }
            }
            colorTimer = timer; RunLoop.main.add(timer,forMode:.common)
        }
        initialized = true; needsDisplay = true
    }
    var displayedColors: (background:NSColor,icon:NSColor) {
        guard initialized else { return (backgroundColor ?? .clear,iconColor) }
        guard colorTimer != nil, !ViewEntrance.reduceMotion else { return (toBackground,toIcon) }
        return transitionColors(at: ProcessInfo.processInfo.systemUptime-colorStart)
    }
    /// Both properties retarget together, but the icon has its own CSS duration.
    func transitionColors(at elapsed: TimeInterval) -> (background:NSColor,icon:NSColor) {
        // CSS ease: solve x(t) for cubic-bezier(.25,.1,.25,1).
        func cubic(_ t:Double,_ a:Double,_ b:Double) -> Double { 3*(1-t)*(1-t)*t*a+3*(1-t)*t*t*b+t*t*t }
        func fraction(_ duration: TimeInterval) -> CGFloat {
            guard elapsed > 0 else { return 0 }
            guard elapsed < duration else { return 1 }
            let progress = elapsed/duration
            var low = 0.0, high = 1.0
            for _ in 0..<16 { let t = (low+high)/2; if cubic(t,0.25,0.25)<progress { low = t } else { high = t } }
            return CGFloat(cubic((low+high)/2,0.1,1))
        }
        // CSS interpolates transparent backgrounds with premultiplied alpha.
        // Keep the endpoint's RGB when fading clear, rather than flashing gray
        // through an intermediate transparent black.
        let start = fromBackground.alphaComponent == 0 ? toBackground.withAlphaComponent(0) : fromBackground
        let end = toBackground.alphaComponent == 0 ? fromBackground.withAlphaComponent(0) : toBackground
        return (start.blended(withFraction:fraction(Self.transitionDuration),of:end) ?? toBackground,
                fromIcon.blended(withFraction:fraction(Self.iconTransitionDuration),of:toIcon) ?? toIcon)
    }
    override func isAccessibilitySelected() -> Bool { isOn }
    override func accessibilityPerformPress() -> Bool { spaceArmed = false; onTap?(index); return true }
    override var isFlipped: Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
            options: [.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner: self,userInfo: nil)
        addTrackingArea(area); tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; restyle(animated:true) }
    override func mouseExited(with event: NSEvent) { hovered = false; restyle(animated:true) }
    override func mouseDown(with event: NSEvent) {
        spaceArmed = false
        window?.makeFirstResponder(self)
        keyboardFocused = false; noteFocusRingMaskChanged()
        onTap?(index)
    }
    override func draw(_ dirty: NSRect) {
        let colors = displayedColors
        if colors.background.alphaComponent > 0 {
            colors.background.setFill()
            NSBezierPath(roundedRect: bounds,xRadius: 8,yRadius: 8).fill()
        }
        hbIcon(iconName,size:Self.iconSize,tint:colors.icon,strokeWidth:Self.iconStroke).draw(in:iconRect)
        guard !compact else { return }
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        (title as NSString).draw(in: titleRect,withAttributes: [
            .font:NSFont.systemFont(ofSize: 13.5,weight: isOn ? .semibold : .regular),
            .foregroundColor:Theme.text.color,.paragraphStyle:paragraph])
    }
}
