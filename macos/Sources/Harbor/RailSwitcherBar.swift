import AppKit
import HarborKit

/// Keep one set of controls in the desktop tab. While a native RAIL window
/// has the keyboard, move just the strip into a nonactivating floating panel.
final class RailSwitcherBar: NSView {
    struct Item: Equatable {
        let id: UInt32, generation: UInt64, title: String, icon: NSImage?
        let minimized: Bool, active: Bool
    }
    let viewButton = TBtn(L("视图"),icon:"extWin",sm:true)
    let configureButton = TBtn(L("配置"),icon:"sliders",sm:true)
    let exitButton = TBtn(L("退出融合"),icon:"shrink",sm:true)
    private let strip = NSView(), scroll = NSScrollView(), row = NSView()
    private let badgeBox = NSView(), badge = NSTextField(labelWithString:""), mark = NSImageView()
    private let leadingRule = NSView(), trailingRule = NSView()
    private var chips: [RailAppButton] = []
    private weak var windows: RemoteAppWindows?
    private var panel: NSPanel?
    private var observers: [NSObjectProtocol] = []
    private var naturalWidth: CGFloat = 0
    private var items: [Item] = []
    var showingPanel: Bool { panel?.contentView === strip }
    override init(frame:NSRect) {
        super.init(frame:frame)
        setAccessibilityIdentifier("rail-switcher-bar")
        strip.wantsLayer = true; strip.layer?.cornerRadius = 12; strip.layer?.borderWidth = 1
        strip.layer?.borderColor = Theme.RGBA(0x78ace8,0.26).color.cgColor
        let shadow = NSShadow(); shadow.shadowColor = Theme.RGBA(0x040a16,0.52).color
        shadow.shadowBlurRadius = 17; shadow.shadowOffset = NSSize(width:0,height:-12); strip.shadow = shadow
        let material = NSVisualEffectView(), tint = NSView()
        material.material = .hudWindow; material.blendingMode = .withinWindow; material.state = .active
        for view in [material,tint,scroll] {
            view.wantsLayer = true; view.layer?.cornerRadius = 12; view.layer?.masksToBounds = true
            view.autoresizingMask = [.width,.height]; strip.addSubview(view)
        }
        tint.layer?.backgroundColor = Theme.RGBA(0x0d1426,0.9).color.cgColor
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.documentView = row
        badgeBox.wantsLayer = true; badgeBox.layer?.cornerRadius = 10; badgeBox.layer?.borderWidth = 1
        badgeBox.layer?.backgroundColor = Theme.RGBA(0x38bdf8,0.15).color.cgColor
        badgeBox.layer?.borderColor = Theme.RGBA(0x38bdf8,0.35).color.cgColor
        badge.font = .systemFont(ofSize:10.5,weight:.semibold); badge.textColor = Theme.RGBA(0x93dcff).color
        badge.lineBreakMode = .byTruncatingTail; badge.setAccessibilityIdentifier("rail-host")
        mark.image = hbIcon("win",size:13,tint:Theme.RGBA(0x93dcff).color)
        for rule in [leadingRule,trailingRule] {
            rule.wantsLayer = true; rule.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
        }
        viewButton.dropdownOpen = false; exitButton.mode = .fullscreenExit
        for (button,id) in [(viewButton,"rail-view"),(configureButton,"rail-configure"),(exitButton,"rail-exit")] {
            button.setAccessibilityIdentifier(id); button.translatesAutoresizingMaskIntoConstraints = true
        }
        [badgeBox,badge,mark,leadingRule,trailingRule,viewButton,configureButton,exitButton].forEach { row.addSubview($0) }
        addSubview(strip)
        for event in [NSWindow.didBecomeKeyNotification,NSWindow.didResignKeyNotification,NSWindow.didChangeScreenNotification] {
            observers.append(NotificationCenter.default.addObserver(forName:event,object:nil,queue:.main) { [weak self] note in
                guard note.object is RemoteAppWindow else { return }
                DispatchQueue.main.async { [weak self] in self?.syncPanel() }
            })
        }
    }
    required init?(coder:NSCoder) { nil }
    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        panel?.orderOut(nil)
    }
    func update(host:String,windows:RemoteAppWindows?,viewOnly:Bool) {
        configureButton.isEnabled = !viewOnly
        let title = String(format:L("RAIL · %@"),host)
        let next = windows?.switcherItems() ?? []
        guard self.windows !== windows || items != next || badge.stringValue != title else { return }
        if self.windows !== windows {
            chips.forEach { $0.removeFromSuperview() }; chips.removeAll()
        }
        self.windows = windows; items = next
        badge.toolTip = title; badge.stringValue = title
        badge.setAccessibilityLabel(title)
        var previous = Dictionary(uniqueKeysWithValues:chips.map { ($0.item.id,$0) })
        chips = next.map { item in
            let button: RailAppButton
            if let existing = previous[item.id],existing.item == item {
                previous.removeValue(forKey:item.id); button = existing
            } else {
                button = RailAppButton(item:item); row.addSubview(button)
            }
            button.onSelect = { [weak windows] in windows?.selectFromSwitcher(item) }
            return button
        }
        previous.values.forEach { $0.removeFromSuperview() }
        layoutRow(); syncPanel(); needsLayout = true
    }
    private func layoutRow() {
        var x:CGFloat = 11
        func add(_ view:NSView,_ width:CGFloat,_ height:CGFloat) {
            view.frame = NSRect(x:x,y:floor((38-height)/2),width:width,height:height); x += width+6
        }
        add(badgeBox,min(210,ceil(badge.intrinsicContentSize.width)+34),20)
        badge.frame = NSRect(x:badgeBox.frame.minX+26,y:12,width:badgeBox.frame.width-34,height:15)
        mark.frame = NSRect(x:badgeBox.frame.minX+8,y:12,width:13,height:13)
        add(leadingRule,1,18)
        for chip in chips { add(chip,chip.intrinsicContentSize.width,24) }
        trailingRule.isHidden = chips.isEmpty
        if !chips.isEmpty { add(trailingRule,1,18) }
        for button in [viewButton,configureButton,exitButton] {
            let size = button.intrinsicContentSize; add(button,size.width,size.height)
        }
        naturalWidth = x+5; row.frame = NSRect(x:0,y:0,width:naturalWidth,height:38)
    }
    override func layout() {
        super.layout()
        guard !showingPanel else { return }
        let width = min(naturalWidth,max(0,bounds.width-24))
        strip.frame = NSRect(x:(bounds.width-width)/2,y:0,width:width,height:38)
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); syncPanel() }
    override func viewDidHide() { super.viewDidHide(); dock() }
    override func viewDidUnhide() {
        super.viewDidUnhide(); syncPanel()
        ViewEntrance.show(strip,duration:0.22,offset:-12,key:"harbor-rail-bar")
    }
    private func syncPanel() {
        guard window?.isVisible == true,!isHiddenOrHasHiddenAncestor,let screen = windows?.keyWindow?.screen else { dock(); return }
        let frame = screen.visibleFrame, width = min(naturalWidth,max(0,frame.width-24))
        let rect = NSRect(x:frame.midX-width/2,y:frame.maxY-50,width:width,height:38)
        if panel == nil {
            let floating = NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            floating.isReleasedWhenClosed = false; floating.isOpaque = false; floating.backgroundColor = .clear
            floating.isFloatingPanel = true; floating.level = .floating; floating.hidesOnDeactivate = true
            floating.becomesKeyOnlyIfNeeded = true; floating.collectionBehavior = [.fullScreenAuxiliary,.transient]
            panel = floating
        }
        panel?.setFrame(rect,display:true)
        if !showingPanel {
            strip.removeFromSuperview(); panel?.contentView = strip; panel?.orderFront(nil)
            ViewEntrance.show(strip,duration:0.22,offset:-12,key:"harbor-rail-bar")
        }
    }
    // VMenu is confined to its host content view. The floating panel is only
    // one row high, so present the same actions in a native popup there.
    func showPanelMenu(_ entries:[VMenuEntry]) {
        let menu = NSMenu(); menu.autoenablesItems = false
        for entry in entries {
            if entry.sep { menu.addItem(.separator()); continue }
            let item = NSMenuItem(title:entry.title,action:#selector(chooseView(_:)),keyEquivalent:"")
            item.target = self; item.representedObject = entry
            item.isEnabled = entry.enabled && !entry.header && (entry.validate?() ?? true)
            item.state = entry.checked ? .on : .off
            menu.addItem(item)
        }
        viewButton.dropdownOpen = true
        defer { viewButton.dropdownOpen = false }
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:viewButton.isFlipped ? viewButton.bounds.maxY+6 : -6),in:viewButton)
    }
    @objc private func chooseView(_ sender:NSMenuItem) {
        guard let entry = sender.representedObject as? VMenuEntry,entry.validate?() ?? true else { return }
        entry.fire?()
    }
    private func dock() {
        guard showingPanel else { return }
        panel?.orderOut(nil); panel?.contentView = nil; addSubview(strip); needsLayout = true
    }
}

private final class RailAppButton: FocusVisibleButton {
    let item: RailSwitcherBar.Item
    var onSelect: (() -> Void)?
    private let dot = CALayer()
    private let labelFont = NSFont.systemFont(ofSize:11,weight:.medium)
    private var hovered = false { didSet { restyle() } }
    init(item:RailSwitcherBar.Item) {
        self.item = item
        super.init(frame:.zero)
        isBordered = false; wantsLayer = true; layer?.cornerRadius = 7; layer?.borderWidth = 1
        font = labelFont; title = item.title; toolTip = item.title
        setAccessibilityIdentifier("rail-app-\(item.id)"); setAccessibilityLabel(item.title)
        setAccessibilityValue(item.minimized ? L("还原") : item.active ? L("最小化") : L("切换窗口"))
        target = self; action = #selector(selectWindow)
        dot.cornerRadius = 2.5; dot.backgroundColor = Theme.RGBA(0x38bdf8).color.cgColor
        dot.isHidden = item.minimized; layer?.addSublayer(dot)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.inVisibleRect,.mouseEnteredAndExited,.activeAlways],owner:self))
        restyle()
    }
    required init?(coder:NSCoder) { nil }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    @objc private func selectWindow() { onSelect?() }
    override func mouseEntered(with event:NSEvent) { hovered = true }
    override func mouseExited(with event:NSEvent) { hovered = false }
    private func restyle() {
        layer?.backgroundColor = (item.minimized ? NSColor.white.withAlphaComponent(hovered ? 0.13 : 0.06)
            : Theme.RGBA(0x38bdf8,hovered ? 0.32 : item.active ? 0.26 : 0.2).color).cgColor
        layer?.borderColor = (item.minimized ? NSColor.white.withAlphaComponent(0.14) : Theme.RGBA(0x60baff,0.52).color).cgColor
    }
    override var intrinsicContentSize:NSSize {
        NSSize(width:min(172,ceil((title as NSString).size(withAttributes:[.font:labelFont]).width)+48),height:24)
    }
    override func layout() {
        super.layout(); dot.frame = CGRect(x:bounds.width-14,y:bounds.midY-2.5,width:5,height:5)
    }
    override func draw(_ dirtyRect:NSRect) {
        let image = item.icon ?? hbIcon("win",size:13,tint:.white)
        image.draw(in:NSRect(x:9,y:5,width:13,height:13))
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        (title as NSString).draw(in:NSRect(x:27,y:4,width:max(0,bounds.width-46),height:16),
            withAttributes:[.font:labelFont,.foregroundColor:NSColor.white,.paragraphStyle:paragraph])
    }
}
