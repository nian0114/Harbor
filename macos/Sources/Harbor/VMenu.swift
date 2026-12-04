import AppKit
import CoreText
import HarborKit

/// HTML menu buttons resolve to Arial, including shaped fallback runs. Keep
/// the line box independent of AppKit's cell height and extra font leading.
enum VMenuTypography {
    static let font = NSFont(name: "Arial", size: 13) ?? .systemFont(ofSize: 13)
    static func label(_ text: String, token: String) -> VWrappingLabel {
        let label = MenuTextLabel(wrappingLabelWithString: text)
        label.font = font
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.usesGrayscaleText = true
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.minimumLineHeight = lineHeight(for: text)
        paragraph.maximumLineHeight = paragraph.minimumLineHeight
        let value = NSMutableAttributedString(string: text, attributes: [.font: font, .paragraphStyle: paragraph])
        // Chrome's auto kerning is off for these 13px HTML buttons. Explicit
        // zero disables Core Text pair kerning without adding letter spacing.
        value.addAttribute(.kern, value: 0, range: NSRange(location: 0, length: value.length))
        label.attributedStringValue = value
        label.hbText = token
        return label
    }
    static func lineHeight(for text: String) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return ascent.rounded() + descent.rounded()
    }
    static func textHeight(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
        let rect = text.boundingRect(with: NSSize(width: max(1, width), height: .greatestFiniteMagnitude),
                                     options: [.usesLineFragmentOrigin])
        return max(lineHeight(for: text.string), ceil(rect.height))
    }
}

/// NSTextFieldCell places fallback CJK one point below its CSS line box.
/// Draw the same shaped runs at their rounded ascent, retaining native text AX.
private final class MenuTextLabel: VWrappingLabel {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        let value = NSMutableAttributedString(attributedString: attributedStringValue)
        guard value.length > 0 else { return }
        value.addAttribute(.foregroundColor, value: textColor ?? Theme.text.color, range: NSRange(location: 0, length: value.length))
        let paragraph = value.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        let typesetter = CTTypesetterCreateWithAttributedString(value)
        context.saveGState()
        if usesGrayscaleText { context.setShouldSmoothFonts(false) }
        if isFlipped { context.translateBy(x: 0, y: bounds.height); context.scaleBy(x: 1, y: -1) }
        context.textMatrix = .identity
        var offset = 0, top = bounds.maxY
        while offset < value.length {
            let suggested = CTTypesetterSuggestLineBreak(typesetter, offset, Double(bounds.width))
            let count = suggested > 0 ? suggested : (value.string as NSString).rangeOfComposedCharacterSequence(at: offset).length
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
            var ascent: CGFloat = 0, descent: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            let height = max(paragraph?.minimumLineHeight ?? 0, ascent.rounded()+descent.rounded())
            let leading = (height-ascent.rounded()-descent.rounded())/2
            context.textPosition = CGPoint(x: bounds.minX, y: top-leading-ascent.rounded())
            CTLineDraw(line, context)
            top -= height; offset += count
        }
        context.restoreGState()
    }
}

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
        VMenuSurface.dismissExisting(in: window)
        let menu = VMenuPanel(entries: entries)
        menu.dismissMenu = { [weak menu] in
            guard let menu, panel === menu else { return }
            close()
        }
        WindowOverlay.attach(menu, to: root, order: .menu); panel = menu
        menu.fit(anchor: anchor, in: root)
        ViewEntrance.show(menu,duration:0.15,offset:-5,scale:0.97,origin:CGPoint(x:0,y:1),key:"harbor-menu-entry")
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification,
            object: window, queue: .main) { [weak anchor, weak root, weak menu] _ in
                guard let anchor, let root, let menu, anchor.window === window else { close(); return }
                menu.fit(anchor: anchor, in: root)
            })
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
            object: window, queue: .main) { _ in close() })
        let clicks = MenuClickDismissal()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown,.leftMouseUp,.keyDown]) { [weak menu] event in
            guard let menu, let panel, panel === menu, event.window === panel.window else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53,
                   event.modifierFlags.intersection([.command,.option,.control]).isEmpty {
                    if let window = panel.window as? MainWindow { _ = window.dismissTopOverlay() }
                    else { close() }
                    return nil
                }
                return event
            }
            if clicks.shouldDismiss(event, in: panel) { close() }
            return event
        }
    }
}

private final class VMenuDocument: NSView { override var isFlipped: Bool { true } }

final class VMenuPanel: VMenuSurface {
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
        // This is an overlay, not window content beneath a toolbar. AppKit's
        // full-size titlebar inset otherwise adds 25pt above a tall menu's rows.
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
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
        scroll.contentView.scroll(to: NSPoint(x: 0,y: max(0,min(previous.y,max(0,y-scroll.contentView.bounds.height)))))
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
    init(_ title: String, red: Bool, enabled: Bool) {
        isDestructive = red
        label = VMenuTypography.label(title, token: red ? "pillErrFg" : enabled ? "text" : "text3")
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
    var naturalWidth: CGFloat { ceil(label.attributedStringValue.size().width)+24 }
    func height(for width: CGFloat) -> CGFloat {
        VMenuTypography.textHeight(label.attributedStringValue, width: width-24)+16
    }
    override func isAccessibilityEnabled() -> Bool { isEnabled }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, !activated, window != nil else { return false }
        activate(); return true
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; restyle() }
    override func mouseExited(with event: NSEvent) { hovered = false; restyle() }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: isEnabled ? .pointingHand : .arrow)
    }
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
