import AppKit
import HarborKit

/// Menus follow their actual trigger and use measured content, not an estimated
/// item count. Tall/translated menus scroll inside the same eight-point bounds.
enum VMenu {
    private static var panel: VMenuPanel?
    private static var monitor: Any?
    private static var observers: [NSObjectProtocol] = []
    static func isOpen(in window: NSWindow) -> Bool { panel?.window === window }
    static func close() {
        if let panel { ViewEntrance.cancel(in:panel) }
        panel?.removeFromSuperview(); panel = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }
    static func show(anchor: NSView, entries: [VMenuEntry]) {
        close()
        guard let window = anchor.window, let root = window.contentView else { return }
        let menu = VMenuPanel(entries: entries)
        root.addSubview(menu); panel = menu
        menu.fit(anchor: anchor, in: root)
        ViewEntrance.show(menu,duration:0.15,offset:-5,scale:0.97,origin:CGPoint(x:0,y:1),key:"harbor-menu-entry")
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification,
            object: window, queue: .main) { [weak anchor, weak root, weak menu] _ in
                guard let anchor, let root, let menu, anchor.window === window else { close(); return }
                menu.fit(anchor: anchor, in: root)
            })
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
            object: window, queue: .main) { _ in close() })
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown,.rightMouseDown,.keyDown]) { event in
            guard let panel, event.window === panel.window else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53,
                   event.modifierFlags.intersection([.command,.option,.control]).isEmpty {
                    if let window = panel.window as? MainWindow { _ = window.dismissTopOverlay() }
                    else { close() }
                    return nil
                }
                return event
            }
            if !panel.bounds.contains(panel.convert(event.locationInWindow, from: nil)) { close() }
            return event
        }
    }
}

private final class VMenuDocument: NSView { override var isFlipped: Bool { true } }

final class VMenuPanel: NSView {
    private let scroll = NSScrollView()
    private let document = VMenuDocument()
    private var rows: [NSView] = []
    init(entries: [VMenuEntry]) {
        super.init(frame: .zero)
        setAccessibilityIdentifier("vmenu-panel")
        wantsLayer = true
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false; layer?.cornerRadius = 10; layer?.hbBg = "card"
        layer?.borderWidth = 1; layer?.hbBorder = "overlayBorder"
        vApplyPopupShadow(self, radius: 10)
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.setAccessibilityIdentifier("vmenu-scroll")
        scroll.documentView = document
        addSubview(scroll)
        for (index, entry) in entries.enumerated() {
            let row: NSView
            if entry.sep {
                let wrap = NSView(); wrap.setAccessibilityIdentifier("vmenu-separator-\(index)")
                let line = NSView(); line.wantsLayer = true; line.layer?.hbBg = "line"
                line.setAccessibilityIdentifier("vmenu-separator-line-\(index)")
                wrap.addSubview(line); row = wrap
            } else {
                let item = VMenuItem(entry.title, red: entry.red, enabled: entry.enabled)
                item.fire = { VMenu.close(); entry.fire?() }
                item.setAccessibilityIdentifier("vmenu-item-\(index)"); row = item
            }
            rows.append(row); document.addSubview(row)
        }
    }
    required init?(coder: NSCoder) { nil }
    func fit(anchor: NSView, in root: NSView) {
        let previous = scroll.contentView.bounds.origin
        let available = root.bounds.insetBy(dx: 8, dy: 8)
        let naturalWidth = max(210, rows.compactMap { $0 as? VMenuItem }.map { $0.naturalWidth+14 }.max() ?? 0)
        let width = max(1, min(naturalWidth, available.width))
        let rowWidth = max(1, width-14)
        var y: CGFloat = 0
        for row in rows {
            let height = (row as? VMenuItem)?.height(for: rowWidth) ?? 11
            row.frame = NSRect(x: 0, y: y, width: rowWidth, height: height)
            if !(row is VMenuItem) { row.subviews.first?.frame = NSRect(x: 8, y: 5, width: max(0,rowWidth-16), height: 1) }
            y += height
        }
        let height = max(1,min(y+14,available.height))
        let trigger = anchor.convert(anchor.bounds, to: root)
        let x = max(available.minX,min(trigger.minX,available.maxX-width))
        let below = root.isFlipped ? trigger.maxY-root.bounds.minY : root.bounds.maxY-trigger.minY
        let top = max(8,min(below+4,root.bounds.height-height-8))
        frame = NSRect(x: x, y: root.isFlipped ? root.bounds.minY+top : root.bounds.maxY-top-height,
                       width: width, height: height)
        scroll.frame = bounds.insetBy(dx: 7, dy: 7)
        document.frame = NSRect(x: 0, y: 0, width: rowWidth, height: y)
        for row in rows { row.layoutSubtreeIfNeeded() }
        scroll.contentView.scroll(to: NSPoint(x: 0,y: min(previous.y,max(0,y-scroll.contentView.bounds.height))))
        scroll.reflectScrolledClipView(scroll.contentView)
        needsLayout = true; layoutSubtreeIfNeeded()
    }
    override func layout() {
        super.layout()
        vUpdatePopupShadow(self, radius: 10)
    }
}

final class VMenuItem: NSButton {
    var fire: (() -> Void)?
    let label: VWrappingLabel
    let isDestructive: Bool
    private var hovered = false
    private var activated = false
    private static let textFont = NSFont.systemFont(ofSize: 13)
    private static let lineHeight = ceil(NSLayoutManager().defaultLineHeight(for: textFont))
    init(_ title: String, red: Bool, enabled: Bool) {
        isDestructive = red
        label = vWrappedLabel(title, font: Self.textFont, token: red ? "pillErrFg" : enabled ? "text" : "text3",
                              lineHeight: Self.lineHeight)
        super.init(frame: .zero)
        self.title = ""; isBordered = false; isEnabled = enabled
        target = self; action = #selector(pressEntry)
        sendAction(on:.leftMouseUp)
        wantsLayer = true; layer?.cornerRadius = 7
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title)
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited,.activeAlways,.inVisibleRect], owner: self, userInfo: nil))
        restyle()
    }
    required init?(coder: NSCoder) { nil }
    var naturalWidth: CGFloat { ceil((label.stringValue as NSString).size(withAttributes: [.font:Self.textFont]).width)+24 }
    func height(for width: CGFloat) -> CGFloat {
        let size = NSSize(width: max(1,width-24),height: .greatestFiniteMagnitude)
        let text = label.attributedStringValue.boundingRect(with: size, options: [.usesLineFragmentOrigin,.usesFontLeading])
        return max(Self.lineHeight,ceil(text.height))+16
    }
    override func isAccessibilityEnabled() -> Bool { isEnabled }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, !activated, window != nil else { return false }
        activate(); return true
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; restyle() }
    override func mouseExited(with event: NSEvent) { hovered = false; restyle() }
    override func hitTest(_ point:NSPoint)->NSView? {
        // Wrapping text is decorative; the whole item tracks one button press.
        guard super.hitTest(point) != nil else { return nil }
        return self
    }
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with:event)
        // Like the prototype's document click, a canceled release dismisses
        // the menu, while the native button only sends its action on success.
        if isEnabled, !activated, window != nil { VMenu.close() }
    }
    @objc private func pressEntry() { activate() }
    private func activate() {
        guard isEnabled, !activated, window != nil else { return }
        activated = true; fire?()
    }
    private func restyle() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.hbBgResolver = { [weak self] in
            guard let self, self.hovered, self.isEnabled else { return nil }
            return Theme.c(self.isDestructive ? "dangerBg" : "menuHover").color.cgColor
        }
        CATransaction.commit()
    }
}
