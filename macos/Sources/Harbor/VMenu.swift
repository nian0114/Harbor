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
        guard currentEditor() == nil else { return }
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
enum VMenuStyle {
    case standard, titlebar, host, remote
    var themed: Bool { self == .titlebar || self == .remote }
    var padding: CGFloat { self == .host ? 6 : 7 }
    var radius: CGFloat { self == .host ? 12 : 10 }
    var minimumWidth: CGFloat { self == .titlebar ? 216 : self == .remote ? 206 : self == .host ? 204 : 210 }
}

enum VMenu {
    private static var panel: VMenuPanel?
    private static var didClose: (() -> Void)?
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
        let callback = didClose; didClose = nil; callback?()
    }
    static func show(anchor: NSView, entries: [VMenuEntry], style: VMenuStyle = .standard,
                     point: NSPoint? = nil, above: Bool = false, toggleWithAnchor: Bool = false, onClose: (() -> Void)? = nil) {
        close()
        guard let window = anchor.window, let root = window.contentView else { return }
        VMenuSurface.dismissExisting(in: window)
        let menu = VMenuPanel(entries: entries, style: style)
        menu.dismissMenu = { [weak menu] in
            guard let menu, panel === menu else { return }
            close()
        }
        WindowOverlay.attach(menu, to: root, order: .menu); panel = menu; didClose = onClose
        menu.fit(anchor: anchor, in: root, point: point, above: above)
        ViewEntrance.show(menu,duration:0.15,offset:-5,scale:0.97,origin:CGPoint(x:0,y:1),key:"harbor-menu-entry")
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification,
            object: window, queue: .main) { [weak anchor, weak root, weak menu] _ in
                guard let anchor, let root, let menu, anchor.window === window else { close(); return }
                menu.fit(anchor: anchor, in: root, point: point, above: above)
            })
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
            object: window, queue: .main) { _ in close() })
        let clicks = MenuClickDismissal()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown,.leftMouseUp,.keyDown]) { [weak menu] event in
            guard let menu, let panel, panel === menu, event.window === panel.window else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53,
                   event.modifierFlags.intersection([.command,.option,.control]).isEmpty {
                    close()
                    return nil
                }
                if event.modifierFlags.intersection([.command,.control,.option]).isEmpty,
                   !(panel.window?.firstResponder is NSTextView),
                   let entry = entries.first(where: { !$0.header && $0.enabled && $0.shortcut != nil &&
                       ($0.shortcut?.lowercased() == event.charactersIgnoringModifiers?.lowercased() ||
                        ($0.shortcut == "↵" && [36,76].contains(event.keyCode))) }) {
                    close(); if entry.validate?() != false { entry.fire?() }; return nil
                }
                return event
            }
            if clicks.shouldDismiss(event, in: panel, toggleAnchor:toggleWithAnchor ? anchor as? NSButton : nil) { close() }
            return event
        }
    }
}

private final class VMenuDocument: NSView { override var isFlipped: Bool { true } }

final class VMenuPanel: VMenuSurface {
    private let scroll = NSScrollView()
    private let document = VMenuDocument()
    private var rows: [NSView] = []
    private let style: VMenuStyle
    init(entries: [VMenuEntry], style: VMenuStyle = .standard) {
        self.style = style
        super.init(frame: .zero)
        setAccessibilityIdentifier("vmenu-panel")
        wantsLayer = true
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false; layer?.cornerRadius = style.radius; layer?.hbBg = style.themed ? "tab-menu-bg" : "card"
        layer?.borderWidth = 1; layer?.hbBorder = style.themed ? "tab-menu-border" : "overlayBorder"
        vApplyPopupShadow(self, radius: style.radius, titlebar:style.themed)
        if style.themed {
            let blur = NSVisualEffectView(frame: bounds)
            blur.blendingMode = .withinWindow; blur.material = .popover; blur.state = .active
            blur.wantsLayer = true; blur.layer?.cornerRadius = style.radius; blur.layer?.masksToBounds = true
            blur.autoresizingMask = [.width,.height]; addSubview(blur)
            let tint = PassView(frame:bounds); tint.wantsLayer = true; tint.layer?.cornerRadius = style.radius
            tint.layer?.hbBg = "tab-menu-bg"; tint.autoresizingMask = [.width,.height]
            tint.setAccessibilityElement(false); tint.setAccessibilityIdentifier("vmenu-tint"); addSubview(tint)
        }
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
                let line = NSView(); line.wantsLayer = true; line.layer?.hbBg = style.themed ? "tab-menu-sep" : "line"
                line.setAccessibilityIdentifier("vmenu-separator-line-\(index)")
                wrap.addSubview(line); row = wrap
            } else {
                let item = VMenuItem(entry.title, red: entry.red, enabled: entry.enabled && !entry.header, entry: entry, style: style)
                item.fire = { VMenu.close(); if entry.validate?() != false { entry.fire?() } }
                item.setAccessibilityIdentifier("vmenu-item-\(index)"); row = item
            }
            rows.append(row); document.addSubview(row)
        }
    }
    required init?(coder: NSCoder) { nil }
    func fit(anchor: NSView, in root: NSView, point: NSPoint? = nil, above: Bool = false) {
        let previous = scroll.contentView.bounds.origin
        let available = root.bounds.insetBy(dx: 8, dy: 8)
        let padding = style.padding
        let naturalWidth = max(style.minimumWidth, rows.compactMap { $0 as? VMenuItem }.map { $0.naturalWidth+padding*2 }.max() ?? 0)
        let width = max(1, min(naturalWidth, available.width))
        let rowWidth = max(1, width-padding*2)
        var y: CGFloat = 0
        for row in rows {
            let height = (row as? VMenuItem)?.height(for: rowWidth) ?? 11
            row.frame = NSRect(x: 0, y: y, width: rowWidth, height: height)
            if !(row is VMenuItem) { row.subviews.first?.frame = NSRect(x: 8, y: 5, width: max(0,rowWidth-16), height: 1) }
            y += height
        }
        let height = max(1,min(y+padding*2,available.height))
        let trigger = anchor.convert(anchor.bounds, to: root)
        let location = point.map { anchor.convert($0, to: root) }
        let x = max(available.minX,min(location?.x ?? trigger.minX,available.maxX-width))
        let below = root.isFlipped ? (location?.y ?? trigger.maxY)-root.bounds.minY : root.bounds.maxY-(location?.y ?? trigger.minY)
        let top = max(8,min(above ? below-height-anchor.bounds.height-6 : below+(style == .standard ? 4 : style == .host ? 0 : style == .remote ? 6 : 5),root.bounds.height-height-8))
        frame = NSRect(x: x, y: root.isFlipped ? root.bounds.minY+top : root.bounds.maxY-top-height,
                       width: width, height: height)
        scroll.frame = bounds.insetBy(dx: padding, dy: padding)
        document.frame = NSRect(x: 0, y: 0, width: rowWidth, height: y)
        for row in rows { row.layoutSubtreeIfNeeded() }
        scroll.contentView.scroll(to: NSPoint(x: 0,y: max(0,min(previous.y,max(0,y-scroll.contentView.bounds.height)))))
        scroll.reflectScrolledClipView(scroll.contentView)
        needsLayout = true; layoutSubtreeIfNeeded()
    }
    override func layout() {
        super.layout()
        vUpdatePopupShadow(self, radius: style.radius)
    }
}

final class VMenuItem: FocusVisibleButton {
    var fire: (() -> Void)?
    let label: VWrappingLabel
    let isDestructive: Bool
    private var hovered = false
    private var activated = false
    private let style: VMenuStyle
    private var extraWidth: CGFloat = 0
    init(_ title: String, red: Bool, enabled: Bool, entry: VMenuEntry? = nil, style: VMenuStyle = .standard) {
        self.style = style
        isDestructive = red
        label = VMenuTypography.label(title, token: style.themed ? (red ? "tab-menu-danger" : enabled ? "tab-menu-text" : "tab-menu-muted") : red ? "pillErrFg" : enabled ? "text" : "text3")
        super.init(frame: .zero)
        self.title = ""; isBordered = false; isEnabled = enabled
        target = self; action = #selector(pressEntry)
        sendAction(on:.leftMouseUp)
        wantsLayer = true; layer?.cornerRadius = 7
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        let leading: CGFloat = entry?.icon != nil || entry?.image != nil ? 36 : 12
        let checkedColor = style == .remote ? "tab-menu-text" : "blue"
        let trailing = [entry?.shortcut, entry?.badge, entry?.checked == true ? "✓" : nil].compactMap { $0 }.joined(separator: "  ")
        extraWidth = leading-12 + (trailing.isEmpty ? 0 : ceil((trailing as NSString).size(withAttributes: [.font:NSFont.systemFont(ofSize:11)]).width)+20)
        if leading > 12 {
            let icon = NSImageView()
            icon.image = entry?.image ?? entry?.icon.flatMap { hbIcon($0,size:16,tint:Theme.dyn(style.themed ? "tab-menu-muted" : "text2")) }
            icon.translatesAutoresizingMaskIntoConstraints = false; addSubview(icon)
            NSLayoutConstraint.activate([icon.leadingAnchor.constraint(equalTo:leadingAnchor,constant:10),icon.centerYAnchor.constraint(equalTo:centerYAnchor),icon.widthAnchor.constraint(equalToConstant:16),icon.heightAnchor.constraint(equalToConstant:16)])
        }
        if !trailing.isEmpty {
            let detail = NSTextField(labelWithString:trailing); detail.font = .monospacedSystemFont(ofSize:11,weight:.medium)
            detail.hbText = entry?.checked == true ? checkedColor : style.themed ? "tab-menu-muted" : "text2"; detail.translatesAutoresizingMaskIntoConstraints = false; addSubview(detail)
            if style == .host,entry?.shortcut != nil {
                detail.alignment = .center; detail.wantsLayer = true; detail.layer?.cornerRadius = 6
                detail.layer?.hbBg = "subtle"; detail.layer?.hbBorder = "line"; detail.layer?.borderWidth = 1
                NSLayoutConstraint.activate([detail.widthAnchor.constraint(equalToConstant:max(22,ceil(detail.intrinsicContentSize.width)+10)),detail.heightAnchor.constraint(equalToConstant:22)])
            }
            NSLayoutConstraint.activate([detail.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-12),detail.centerYAnchor.constraint(equalTo:centerYAnchor)])
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leading),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12-extraWidth+(leading-12)),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        if entry?.header == true { label.font = .systemFont(ofSize:11.5,weight:.semibold) }
        if entry?.checked == true { label.hbText = checkedColor; label.font = .systemFont(ofSize:13,weight:.semibold) }
        setAccessibilityElement(true); setAccessibilityRole(entry?.header == true ? .staticText : .button); setAccessibilityLabel(title)
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited,.activeAlways,.inVisibleRect], owner: self, userInfo: nil))
        restyle()
    }
    required init?(coder: NSCoder) { nil }
    var naturalWidth: CGFloat { ceil(label.attributedStringValue.size().width)+24+extraWidth }
    func height(for width: CGFloat) -> CGFloat {
        VMenuTypography.textHeight(label.attributedStringValue, width: width-24-extraWidth)+16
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
            return Theme.c(self.style.themed ? (self.isDestructive ? "tab-menu-danger-bg" : "tab-menu-hover") : self.isDestructive ? "dangerBg" : "menuHover").color.cgColor
        }
        CATransaction.commit()
    }
}
