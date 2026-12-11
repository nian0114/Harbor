import AppKit
import QuartzCore
import CHarbor
import HarborKit

/// 命令面板（FR-20，对齐 linux/src/hb-palette.c）：
///   窗口顶部浮层 scrim + 搜索框 + 结果列表（≤9），
///   fuzzy 搜索 hosts / Vault sections / snippets / commands，
///   ↑↓ 选择、Enter 执行、Esc 关、点 scrim 空白关。
final class Palette: NSView, NSTextFieldDelegate {
    /// Programmatic open is idempotent; user entry points use toggle.
    private static weak var current: Palette?
    static func open(in w: MainWindow) {
        guard w.attachedSheet == nil else { return }
        if let p = current, p.window === w, p.superview != nil {
            w.makeFirstResponder(p.field)
            return
        }
        current?.close()
        let p = Palette(frame: w.contentView!.bounds)
        p.previousFocus = FocusBookmark(window: w)
        p.autoresizingMask = [.width, .height]
        WindowOverlay.attach(p, to: w.contentView!, order: .modal)
        current = p
        p.rebuild()
        w.makeFirstResponder(p.field)
        p.animateEntry()
    }
    static func toggle(in window: MainWindow) {
        if isOpen(in: window) { close(in: window) }
        else { open(in: window) }
    }
    static var isOpen: Bool { current?.superview != nil }
    static func isOpen(in window: NSWindow) -> Bool { current?.window === window }
    @discardableResult
    static func focus(in window: NSWindow) -> Bool {
        guard let p = current, p.window === window else { return false }
        return window.makeFirstResponder(p.field)
    }
    static func close(in window: NSWindow, restoreFocus: Bool = true) {
        guard let p = current, p.window === window else { return }
        p.close(restoreFocus: restoreFocus)
    }
    static func closeCurrent() { current?.close() }
    // ---- dev hooks（DEBUG 命令走这里） ----
    static func devType(_ s: String) {
        guard let p = current else { return }
        p.field.stringValue = s
        p.sel = 0
        p.rebuild()
    }
    static var devItems: [(kind: String, title: String, id: String)] {
        (current?.items ?? []).map {
            ("\($0.kind)", $0.title, $0.id)
        }
    }
    static func devExec(_ i: Int) { current?.exec(i) }
    static var devSel: Int { current?.sel ?? -1 }

    private let field = NSTextField()
    private let panel = PalettePanel()
    private let surface = NSView()
    private let listScroll = NSScrollView()
    private let listHost = PaletteDocument()
    private var listHeight: NSLayoutConstraint!
    private var contentHeight: CGFloat = 0
    private var emptyContent: PaletteEmptyContent?
    private var emptyHeight: NSLayoutConstraint?
    private var rows: [PalRow] = []
    private var items: [PalItem] = []
    private var sel = 0
    private var previousFocus: FocusBookmark?
    private var viewportObserver: NSObjectProtocol?

    override init(frame f: NSRect) {
        super.init(frame: f)
        wantsLayer = true
        // The reference fixes this overlay across all six application skins.
        layer?.backgroundColor = Theme.RGBA(0x0a0f1c,0.42).color.cgColor
        // 顶部面板：宽 560，上缘 ~90（对齐 .pal-box）
        panel.wantsLayer = true
        panel.layer?.hbBg = "card"
        panel.layer?.cornerRadius = 14
        panel.layer?.borderWidth = 1; panel.layer?.hbBorder = "overlayBorder"
        if #available(macOS 14, *) { panel.clipsToBounds = false }
        panel.layer?.masksToBounds = false
        vApplyPopupShadow(panel, radius: 14)
        panel.setAccessibilityIdentifier("palette-panel")
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 13
        surface.layer?.masksToBounds = true
        surface.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(surface)
        // 输入行（prototype .pal-input：通栏 + 底部分割线 + .kbd esc）
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let rowLine = NSView()
        rowLine.wantsLayer = true
        rowLine.layer?.hbBg = "line"
        rowLine.translatesAutoresizingMaskIntoConstraints = false
        let ic = NSImageView(image: hbIcon("search", size: 16,
                                           tint: Theme.dyn("text3")))
        ic.translatesAutoresizingMaskIntoConstraints = false
        field.placeholderString =
            L("搜索主机、页面、代码片段或命令…")
        let inputFont = NSFont.systemFont(ofSize: 14.5)
        field.font = NSFont(descriptor: inputFont.fontDescriptor.addingAttributes([
            .cascadeList: [NSFontDescriptor(name: "PingFangSC-Regular", size: 14.5)]]), size: 14.5) ?? inputFont
        field.hbText = "text"
        field.placeholderAttributedString = NSAttributedString(
            string: L("搜索主机、页面、代码片段或命令…"),
            attributes: [.font: field.font!, .foregroundColor: Theme.dyn("text3")])
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        field.setAccessibilityIdentifier("pal-field")
        let escWrap = KeycapHint("esc")
        escWrap.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(ic); row.addSubview(field); row.addSubview(escWrap); row.addSubview(rowLine)
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        listScroll.drawsBackground = false
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.scrollerStyle = .overlay
        listHost.orientation = .vertical
        listHost.alignment = .leading
        listHost.spacing = 0
        listHost.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        listHost.translatesAutoresizingMaskIntoConstraints = false
        listScroll.documentView = listHost
        listHost.widthAnchor.constraint(equalTo: listScroll.contentView.widthAnchor).isActive = true
        listScroll.setAccessibilityIdentifier("palette-list")
        listHeight = listScroll.heightAnchor.constraint(equalToConstant: 340)
        // The list's preferred height must yield to AppKit's window-size stay
        // priority (500); opening the overlay must not enlarge a short window.
        listHeight.priority = NSLayoutConstraint.Priority(rawValue: 499)
        surface.addSubview(row); surface.addSubview(listScroll)
        NSLayoutConstraint.activate([
            surface.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 1),
            surface.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -1),
            surface.topAnchor.constraint(equalTo: panel.topAnchor, constant: 1),
            surface.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -1),
            panel.centerXAnchor.constraint(equalTo: centerXAnchor),
            panel.topAnchor.constraint(equalTo: topAnchor, constant: 90),
            panel.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            panel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.92),
            panel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor,
                                          constant: -40),
            row.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            row.topAnchor.constraint(equalTo: surface.topAnchor),
            row.heightAnchor.constraint(equalToConstant: 47),
            rowLine.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            rowLine.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            rowLine.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            rowLine.heightAnchor.constraint(equalToConstant: 1),
            ic.leadingAnchor.constraint(equalTo: row.leadingAnchor,
                                        constant: 16),
            ic.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            field.leadingAnchor.constraint(equalTo: ic.trailingAnchor,
                                           constant: 10),
            field.trailingAnchor.constraint(equalTo: escWrap.leadingAnchor,
                                            constant: -10),
            field.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            escWrap.trailingAnchor.constraint(equalTo: row.trailingAnchor,
                                              constant: -16),
            escWrap.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            listScroll.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            listScroll.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            listScroll.topAnchor.constraint(equalTo: row.bottomAnchor),
            listScroll.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            listScroll.heightAnchor.constraint(lessThanOrEqualToConstant: 340),
            listHeight,
        ])
        let preferredWidth = panel.widthAnchor.constraint(equalToConstant: 560)
        preferredWidth.priority = .defaultHigh
        preferredWidth.isActive = true
        listScroll.contentView.postsFrameChangedNotifications = true
        viewportObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification,
            object: listScroll.contentView, queue: .main) { [weak self] _ in
                self?.fitEmptyContent()
                self?.revealSelectedRow()
            }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let viewportObserver { NotificationCenter.default.removeObserver(viewportObserver) } }

    // ---- 收集条目（每次 rebuild 重取，数据量小） ----
    private func collect() -> [PalItem] {
        var out: [PalItem] = []
        var ord = 0
        let v = Vault.shared
        // 1. hosts
        for h in v.list("host") {
            defer { hb_obj_free(h) }
            let id = hb_obj_id(h).str
            let name = hb_obj_get_str(h, "name").str
            let addr = hb_obj_get_str(h, "address").str
            let user = hb_obj_get_str(h, "user").str
            let proto = hb_obj_get_str(h, "proto").str
            let group = hb_obj_get_str(h, "group").str
            let tags = hb_obj_get_str(h, "tags").str
            let pup = (proto.isEmpty ? "ssh" : proto).uppercased()
            var av = "generic"
            if ["local", "rdp", "vnc"].contains(proto) { av = proto }
            else {
                let os = hb_obj_get_str(h, "os").str
                if !os.isEmpty && os != "auto" { av = os }
            }
            out.append(PalItem(kind: .host, avatar: av,
                title: name.isEmpty ? (addr.isEmpty ? "host" : addr) : name,
                sub: String(format: L("连接 · %@%@"), pup, user.isEmpty ? "" : " \(user)"),
                kw: "\(name) \(addr) \(user) \(group) \(tags)",
                id: id, ord: ord))
            ord += 1
        }
        // 2. sections（与 VaultTab.kSections 顺序一致）
        for (i, sec) in kSections.enumerated() {
            let label = sec.title
            out.append(PalItem(kind: .section, icon: sec.icon,
                title: label, sub: L("保险库页面"),
                kw: "\(label) \(sec.id)", id: "\(i)", ord: ord))
            ord += 1
        }
        // 3. snippets（scope 匹配焦点 host）
        var fhost: String?, fgroup: String?
        if let w = window as? MainWindow {
            fhost = w.focusedHostId
            fgroup = w.focusedHostGroup
        }
        for s in v.list("snippet") {
            defer { hb_obj_free(s) }
            let scope = hb_obj_get_str(s, "scope").str
            guard PaletteRank.snippetScopeMatch(scope, hostId: fhost,
                                                group: fgroup)
            else { continue }
            let title = hb_obj_get_str(s, "title").str
            let body = hb_obj_get_str(s, "body").str
            out.append(PalItem(kind: .snippet, icon: "braces",
                title: title.isEmpty ? "snippet" : title,
                sub: L("发送代码片段"), kw: "\(title) \(body)",
                id: hb_obj_id(s).str, ord: ord))
            ord += 1
        }
        // 4. commands（对齐 linux PAL_CMD 组 + workspace 子命令）
        let cmds: [(String, String, String, String, String)] = [
            ("terminal", L("本地终端"), L("命令"),
             L("本地终端 local terminal"), "local"),
            ("cols", L("工作区分屏…"), L("命令"),
             L("工作区分屏 workspace split panes"), "workspace"),
            ("refresh", L("重新打开关闭的标签页"), L("命令"),
             L("重新打开关闭的标签页")+" reopen closed tab restore", "reopen-tab"),
            ("clock", L("导出连接日志 CSV"), L("命令"),
             L("导出连接日志 CSV export logs csv"), "export-logs"),
            ("palette", L("外观与终端"), L("命令"),
             L("外观与终端 appearance settings theme"), "appearance"),
            ("broadcast", L("切换输入广播"), L("命令"),
             L("切换输入广播 broadcast input 广播"), "broadcast"),
        ]
        for c in cmds {
            out.append(PalItem(kind: .cmd, icon: c.0, title: c.1,
                               sub: c.2, kw: c.3, id: c.4, ord: ord))
            ord += 1
        }
        return out
    }

    // ---- 过滤 + 渲染 ----
    private func rebuild() {
        items = PaletteRank.filter(collect(), query: field.stringValue)
        if sel >= items.count { sel = max(0, items.count - 1) }
        emptyContent = nil; emptyHeight = nil
        for child in listHost.arrangedSubviews {
            listHost.removeArrangedSubview(child)
            child.removeFromSuperview()
        }
        rows = []
        for (index, item) in items.enumerated() {
            let row = PalRow(item: item, on: index == sel)
            row.setAccessibilityIdentifier("pal-row-\(index)")
            row.isCurrent = { [weak self, weak row] in
                guard let self, let row else { return false }
                return Self.current === self && self.rows.indices.contains(index)
                    && self.rows[index] === row && row.superview === self.listHost
            }
            row.onClick = { [weak self] in self?.exec(index) }
            row.onHover = { [weak self] in self?.select(index, reveal: false) }
            row.translatesAutoresizingMaskIntoConstraints = false
            listHost.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listHost.widthAnchor, constant: -12).isActive = true
            row.heightAnchor.constraint(equalToConstant: 44).isActive = true
            rows.append(row)
        }
        contentHeight = CGFloat(rows.count) * 44 + 12
        if items.isEmpty {
            let box = PaletteEmptyContent()
            box.translatesAutoresizingMaskIntoConstraints = false
            emptyContent = box
            listHost.addArrangedSubview(box)
            let height = box.height(for: max(1, listScroll.contentView.bounds.width-12))
            let measuredHeight = box.heightAnchor.constraint(equalToConstant: height)
            emptyHeight = measuredHeight
            NSLayoutConstraint.activate([
                box.widthAnchor.constraint(equalTo: listHost.widthAnchor, constant: -12),
                measuredHeight,
            ])
            contentHeight = height + 12
        }
        listHeight.constant = min(340, contentHeight)
        needsLayout = true
        layoutSubtreeIfNeeded()
        listScroll.contentView.scroll(to: .zero)
        listScroll.reflectScrolledClipView(listScroll.contentView)
    }
    private func fitEmptyContent() {
        guard let emptyContent, let emptyHeight else { return }
        let height = emptyContent.height(for: max(1, listScroll.contentView.bounds.width-12))
        guard emptyHeight.constant != height else { return }
        emptyHeight.constant = height
        contentHeight = height + 12
        listHeight.constant = min(340, contentHeight)
    }
    private func select(_ index: Int, reveal: Bool = true) {
        guard items.indices.contains(index) else { return }
        sel = index
        for (i, row) in rows.enumerated() { row.selected = i == sel }
        if reveal { rows[index].scrollToVisible(rows[index].bounds) }
    }
    private func revealSelectedRow() {
        guard rows.indices.contains(sel), !rows[sel].visibleRect.contains(rows[sel].bounds) else { return }
        rows[sel].scrollToVisible(rows[sel].bounds)
    }
    private func animateEntry() {
        ViewEntrance.show(panel,duration:0.18,offset:-10,scale:0.98,key:"harbor-palette-entry")
    }

    func close(restoreFocus: Bool = true) {
        let owner = window
        ViewEntrance.cancel(in:self)
        removeFromSuperview()
        if Self.current === self { Self.current = nil }
        if restoreFocus, let owner, previousFocus?.restore(in: owner) != true {
            (owner as? MainWindow)?.restoreFocusToTab()
        }
        previousFocus = nil
    }

    // ---- 执行 ----
    private func exec(_ i: Int) {
        guard i >= 0 && i < items.count,
              let w = window as? MainWindow else { return }
        let it = items[i]
        close()
        w.paletteExec(it)
    }

    // ---- 输入 ----
    func controlTextDidChange(_ n: Notification) {
        sel = 0
        rebuild()
    }
    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy sel_: Selector) -> Bool {
        switch sel_ {
        case #selector(NSResponder.moveDown(_:)):
            if !items.isEmpty { select((sel + 1) % items.count) }
            return true
        case #selector(NSResponder.moveUp(_:)):
            if !items.isEmpty { select((sel + items.count - 1) % items.count) }
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if !items.isEmpty { exec(sel) }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        default:
            return false
        }
    }
    /// OS/proto key → 彩色圆角砖（对齐 osTile + 卡片样式）。
    static func osTileView(_ os: String, size: CGFloat) -> NSView {
        let t = osTile(os)
        let v = NSView()
        v.wantsLayer = true
        v.layer?.cornerRadius = size * 0.24
        v.layer?.backgroundColor = t.bg.color.cgColor
        let iv = NSImageView(image: hbIcon(t.icon, size: IconMetrics.large,
                                           tint: .white))
        iv.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(iv)
        NSLayoutConstraint.activate([
            v.widthAnchor.constraint(equalToConstant: size),
            v.heightAnchor.constraint(equalToConstant: size),
            iv.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
        ])
        return v
    }

    /// 点击 scrim 空白 → 关（panel 内点击不外传）。
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        // 落在任何子控件之外 = scrim
        var hit = false
        for s in subviews {
            if s.frame.contains(p) { hit = true; break }
        }
        if !hit { close() }
    }
    // 面板点击不关闭（事件被子视图消化）
}

private final class PalettePanel: NSView {
    override func layout() {
        super.layout()
        vUpdatePopupShadow(self, radius: 14)
    }
}

private final class PaletteDocument: NSStackView {
    override var isFlipped: Bool { true }
}

/// Stable row views prevent mouse tracking and focus from resetting on selection.
final class PalRow: FocusVisibleButton {
    var onClick: (() -> Void)?
    var onHover: (() -> Void)?
    var isCurrent: (() -> Bool)?
    var selected: Bool { didSet { if selected != oldValue { restyle() } } }
    private let iconBox = NSView()
    private let iconImage = NSImageView()
    private let iconText = NSTextField(labelWithString: "")
    private let returnHint = KeycapHint("⏎")
    private let item: PalItem
    private var subToHint: NSLayoutConstraint!
    private var subToEdge: NSLayoutConstraint!
    private lazy var backgroundMotion = ControlColorMotion(in:self)
    var displayedBackground: NSColor {
        backgroundMotion.colors.first ?? (selected ? Theme.bluePillBg : Theme.card).color
    }
    private func updateBackground(animated:Bool) {
        backgroundMotion.set([(selected ? Theme.bluePillBg : Theme.card).color],animated:animated)
        needsDisplay = true
    }

    init(item: PalItem, on: Bool) {
        self.item = item; self.selected = on
        super.init(frame: .zero)
        title = ""; isBordered = false; setButtonType(.momentaryChange)
        (cell as? NSButtonCell)?.highlightsBy = []
        target = self; action = #selector(activateResult)
        sendAction(on: .leftMouseUp)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.hbBgResolver = { [weak self] in self?.updateBackground(animated:false); return NSColor.clear.cgColor }
        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 7
        iconBox.translatesAutoresizingMaskIntoConstraints = false
        iconBox.setAccessibilityIdentifier("pal-row-icon")
        iconImage.translatesAutoresizingMaskIntoConstraints = false
        iconText.translatesAutoresizingMaskIntoConstraints = false
        iconText.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        iconBox.addSubview(iconImage); iconBox.addSubview(iconText)
        let title = NSTextField(labelWithString: item.title)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.hbText = "text"
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.translatesAutoresizingMaskIntoConstraints = false
        let sub = NSTextField(labelWithString: item.sub)
        sub.font = .systemFont(ofSize: 11.5)
        sub.hbText = "text3"
        sub.alignment = .right
        sub.lineBreakMode = .byTruncatingTail
        sub.translatesAutoresizingMaskIntoConstraints = false
        returnHint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconBox); addSubview(title); addSubview(sub); addSubview(returnHint)
        subToHint = sub.trailingAnchor.constraint(equalTo: returnHint.leadingAnchor, constant: -11)
        subToEdge = sub.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        NSLayoutConstraint.activate([
            iconBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconBox.widthAnchor.constraint(equalToConstant: 26),
            iconBox.heightAnchor.constraint(equalToConstant: 26),
            iconImage.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            iconImage.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),
            iconImage.widthAnchor.constraint(equalToConstant: 14),
            iconImage.heightAnchor.constraint(equalToConstant: 14),
            iconText.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            iconText.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: iconBox.trailingAnchor, constant: 11),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            sub.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 11),
            sub.centerYAnchor.constraint(equalTo: centerYAnchor),
            sub.widthAnchor.constraint(lessThanOrEqualToConstant: 220),
            returnHint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            returnHint.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(item.title + ", " + item.sub)
        restyle(animated:false)
    }
    required init?(coder: NSCoder) { nil }
    private func restyle(animated:Bool = true) {
        updateBackground(animated:animated)
        iconBox.layer?.hbBg = selected ? "card" : "chip"
        let color = Theme.dyn(selected ? "blue" : "text2")
        let text = item.kind == .host && item.avatar == "local" ? ">_" : ""
        iconText.stringValue = text
        iconText.textColor = color
        if !text.isEmpty {
            iconText.attributedStringValue = NSAttributedString(string: text, attributes: hbMonoIconAttributes(tint: color))
        }
        iconText.isHidden = text.isEmpty
        iconImage.isHidden = !text.isEmpty
        let icon = item.kind == .host ? osTile(item.avatar).icon : item.icon
        iconImage.image = hbIcon(icon.isEmpty ? "terminal" : icon, size: 14, tint: color)
        returnHint.isHidden = !selected
        NSLayoutConstraint.deactivate([subToHint, subToEdge])
        (selected ? subToHint : subToEdge)?.isActive = true
        setAccessibilitySelected(selected)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); updateBackground(animated:false)
        if window == nil { TactileFeedback.forView(self)?.finish() }
    }
    override func viewDidHide() {
        super.viewDidHide(); updateBackground(animated:false); TactileFeedback.forView(self)?.finish()
    }
    override func draw(_ dirtyRect:NSRect) {
        displayedBackground.setFill()
        NSBezierPath(roundedRect:bounds,xRadius:9,yRadius:9).fill()
    }
    // The search field owns palette keyboard navigation throughout a canceled
    // pointer press; the row only commits through a valid native release.
    override var acceptsFirstResponder: Bool { false }
    private var canDispatch: Bool {
        isEnabled && window?.isVisible == true && !isHiddenOrHasHiddenAncestor
            && onClick != nil && isCurrent?() != false
    }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseEntered(with event: NSEvent) { if canDispatch { onHover?() } }
    override func mouseMoved(with event: NSEvent) { if canDispatch { onHover?() } }
    override func mouseDown(with event: NSEvent) {
        guard event.type == .leftMouseDown, event.window === window, canDispatch else { return }
        super.mouseDown(with: event)
    }
    override func isAccessibilityEnabled() -> Bool { canDispatch }
    override func accessibilityPerformPress() -> Bool {
        guard canDispatch else { return false }
        activateResult(); return true
    }
    override func resetCursorRects() { addCursorRect(visibleRect, cursor: canDispatch ? .pointingHand : .arrow) }
    @objc private func activateResult() {
        // Filtering can detach or replace a row during native button tracking.
        // A late release must not execute the new result at its former index.
        guard canDispatch else { return }
        onClick?()
    }
}
