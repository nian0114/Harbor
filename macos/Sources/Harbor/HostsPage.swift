import AppKit
import CoreText
import CHarbor
import HarborKit
import ObjectiveC

/// 主机库：vault "host" 对象 ↔ HostRec。
final class HostStore {
    private let vault: OpaquePointer?
    init(vault: OpaquePointer? = Vault.shared.vault) { self.vault = vault }
    var hosts: [HostRec] = []
    var objs: [String: OpaquePointer] = [:]   // id → live obj（编辑后 put）
    func reload() {
        objs.values.forEach { hb_obj_free($0) }
        objs.removeAll(); hosts.removeAll()
        guard let vault else { return }
        var objects: UnsafeMutablePointer<OpaquePointer?>?
        var count = 0
        guard hb_vault_list(vault, "host", &objects, &count) == HB_OK else { return }
        defer { free(objects) }
        for index in 0..<count {
            guard let o = objects?[index] else { continue }
            let id = hb_obj_id(o).str
            var h = HostRec(id: id)
            h.name = hb_obj_get_str(o, "name").str
            h.proto = hb_obj_get_str(o, "proto").str
            h.address = hb_obj_get_str(o, "address").str
            h.port = Int(hb_obj_get_int(o, "port", 22))
            h.user = hb_obj_get_str(o, "user").str
            h.domain = hb_obj_get_str(o, "domain").str
            h.tunnel = hb_obj_get_str(o, "tunnel").str
            h.via = hb_obj_get_str(o, "via").str
            h.group = hb_obj_get_str(o, "group").str
            h.color = hb_obj_get_str(o, "color").str
            h.os = hb_obj_get_str(o, "os").str
            h.osPretty = hb_obj_get_str(o, "os_pretty").str
            h.auth = hb_obj_get_str(o, "auth").str
            h.keyId = hb_obj_get_str(o, "key_id").str
            h.credentialId = hb_obj_get_str(o,"cred_id").str
            h.certificateFile = hb_obj_get_str(o,"certificate_file").str
            h.identityFile = hb_obj_get_str(o, "identity_file").str
            h.sessionMode = hb_obj_get_str(o,"session_mode").str == "persistent" ? "persistent" : "ssh"
            h.keepalive = Int(hb_obj_get_int(o, "keepalive", -1))
            h.snippetId = StartupSnippet.reference(in: o, vault: vault)
            h.lastConnected = hb_obj_get_int(o, "last_connected", 0)
            h.remote = RemoteDesktopSettings.read(o)
            var sv: UnsafeMutablePointer<UnsafePointer<CChar>?>?
            let nt = hb_obj_get_strv(o, "tags", &sv)
            for i in 0..<nt { if let t = sv?[i] { h.tags.append(t.str) } }
            free(sv)
            let nj = hb_obj_get_strv(o, "jump", &sv)
            for i in 0..<nj { if let j = sv?[i] { h.jumps.append(j.str) } }
            free(sv)
            hosts.append(h); objs[id] = o
        }
    }
    /// 把 HostRec 写回其对象（编辑或新建）。
    func apply(_ h: HostRec) -> OpaquePointer? {
        guard let vault else { return nil }
        var candidate: OpaquePointer?
        if h.id.isEmpty { candidate = hb_obj_new("host") }
        else {
            guard hb_vault_get(vault, h.id, &candidate) == HB_OK else { return nil }
        }
        guard let o = candidate else { return nil }
        guard !hb_obj_tombstone(o), hb_obj_type(o).str == "host" else { hb_obj_free(o); return nil }
        hb_obj_set_str(o, "name", h.name)
        hb_obj_set_str(o, "proto", h.proto.isEmpty ? "ssh" : h.proto)
        hb_obj_set_str(o, "address", h.address)
        hb_obj_set_int(o, "port", Int64(h.port))
        hb_obj_set_str(o, "user", h.user)
        hb_obj_set_str(o, "domain", h.domain)
        hb_obj_set_str(o, "tunnel", h.tunnel)
        hb_obj_set_str(o, "via", h.via)
        hb_obj_set_str(o, "group", h.group)
        hb_obj_set_str(o, "color", h.color)
        hb_obj_set_str(o, "os", h.os)
        hb_obj_set_str(o, "os_pretty", h.osPretty)
        hb_obj_set_str(o, "auth", h.auth)
        hb_obj_set_str(o, "key_id", h.keyId)
        hb_obj_set_str(o,"cred_id",h.credentialId.isEmpty ? nil : h.credentialId)
        hb_obj_set_str(o, "identity_file", h.identityFile)
        hb_obj_set_str(o,"certificate_file",h.certificateFile)
        hb_obj_set_str(o,"session_mode",(h.proto.isEmpty || h.proto == "ssh") && h.sessionMode == "persistent" ? "persistent" : "ssh")
        hb_obj_set_int(o, "keepalive", Int64(h.keepalive))
        hb_obj_set_str(o, "startup_snippet", h.snippetId)
        hb_obj_set_str(o, "snippet", nil)
        if ["rdp","vnc"].contains(h.proto) { h.remote.write(o) }
        let tags = h.tags.map { strdup($0) }
        defer { tags.forEach { free($0) } }
        hb_obj_set_strv(o, "tags", tags.map { UnsafePointer($0) },
                            tags.count)
        let jumps = h.jumps.map { strdup($0) }
        defer { jumps.forEach { free($0) } }
        hb_obj_set_strv(o, "jump", jumps.map { UnsafePointer($0) },
                            jumps.count)
        guard hb_vault_put(vault, o) == HB_OK else { hb_obj_free(o); return nil }
        if let previous = objs.updateValue(o, forKey: hb_obj_id(o).str) { hb_obj_free(previous) }
        return o
    }
    deinit { objs.values.forEach { hb_obj_free($0) } }
}

/// OS → 卡片图标/底色（prototype os-ico 五类）。
func osTile(_ os: String) -> (icon: String, bg: Theme.RGBA) {
    switch os.lowercased() {
    case "ubuntu": return ("ubuntu", Theme.RGBA(0xe95420))
    case "debian": return ("debian", Theme.RGBA(0xa80030))
    case "fedora": return ("fedora", Theme.RGBA(0x294172))
    case "rhel", "redhat": return ("redhat", Theme.RGBA(0xcc0000))
    case "centos": return ("centos", Theme.RGBA(0x932279))
    case "rocky": return ("rocky", Theme.RGBA(0x10b981))
    case "almalinux": return ("linux", Theme.RGBA(0x194d77))
    case "arch", "archlinux": return ("arch", Theme.RGBA(0x1793d1))
    case "alpine": return ("alpine", Theme.RGBA(0x0d597f))
    case "opensuse", "opensuse-leap", "opensuse-tumbleweed", "sles", "suse": return ("suse", Theme.RGBA(0x73ba25))
    case "linuxmint": return ("mint", Theme.RGBA(0x649a2a))
    case "linux", "kali": return ("linux", Theme.RGBA(0x3b4559))
    case "local": return ("local", Theme.RGBA(0x3b4559))
    case "vnc": return ("monitor", Theme.RGBA(0x3f8cff))
    case "windows", "win", "win32", "win64", "rdp": return ("win", Theme.RGBA(0x0f6cbd))
    case "", "auto", "generic": return ("asterisk", Theme.amber)
    default: return ("linux", Theme.RGBA(0x3b4559))
    }
}

// MARK: - 通用小件（prototype .btn / .tag）

/// prototype .btn：gray/primary/ghost/danger + sm，hover 换底。
class HBtn: FocusVisibleButton {
    enum Style { case gray, primary, ghost, danger }
    var style: Style = .gray { didSet { restyle() } }
    var sm = false { didSet { restyle() } }
    var icon: String? { didSet { restyle() } }
    var iconTintToken: String? { didSet { needsDisplay=true } }
    var iconSizeOverride: CGFloat? { didSet { restyle() } }
    var titleText = "" { didSet { restyle() } }
    private var hovered = false
    private var dangerMotion: ControlColorMotion?
    var usesMeasuredContent=true { didSet { needsDisplay=true;(cell as? NSButtonCell)?.highlightsBy=[] } }
    var contentFontOverride: NSFont? { didSet { restyle() } }
    /// Scoped to explicitly measured web-font text, leaving native cells alone.
    var usesGrayscaleText = true { didSet { needsDisplay = true } }
    var contentFont: NSFont { contentFontOverride ?? (sm ? HTMLButtonTypography.smallFont : HTMLButtonTypography.normalFont) }
    /// Measure the same shaped fallback runs that the button paints.
    var measuredTextSize: NSSize {
        HTMLButtonTypography.size(of: titleText, font: contentFont)
    }
    private var contentWidth: NSLayoutConstraint?
    private var contentHeight: NSLayoutConstraint?
    private var minimumWidth: CGFloat = 0
    func constrainToContent(minimumWidth: CGFloat = 0) {
        self.minimumWidth = minimumWidth
        translatesAutoresizingMaskIntoConstraints = false
        if contentWidth == nil {
            contentWidth = widthAnchor.constraint(equalToConstant: 0)
            contentHeight = heightAnchor.constraint(equalToConstant: 0)
            NSLayoutConstraint.activate([contentWidth!, contentHeight!])
        }
        updateContentSize()
    }
    private func updateContentSize() {
        guard let contentWidth, let contentHeight else { return }
        let size = paddedContentSize
        let width = max(minimumWidth, size.width)
        if contentWidth.constant != width { contentWidth.constant = width }
        if contentHeight.constant != size.height { contentHeight.constant = size.height }
    }
    /// Opt in when a page requires a taller CSS line box than native glyphs.
    var minimumContentHeight: CGFloat = 0 {
        didSet { invalidateIntrinsicContentSize(); updateContentSize() }
    }
    // Borderless NSButton cells measure the title without our CSS padding.
    override var intrinsicContentSize: NSSize {
        usesMeasuredContent ? paddedContentSize : super.intrinsicContentSize
    }
    var contentIconSize: CGFloat { iconSizeOverride ?? (sm ? IconMetrics.small : IconMetrics.regular) }
    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1 : 0.45;if !isEnabled { hovered=false };restyle() }
    }

    convenience init(_ title: String, style: Style = .gray,
                     sm: Bool = false, icon: String? = nil) {
        self.init(frame: .zero)
        self.style = style; self.sm = sm
        self.icon = icon; titleText = title
        configureChrome()
    }
    func configureChrome() {
        bezelStyle = .shadowlessSquare
        isBordered = false
        focusRingType = .exterior
        (cell as? NSButtonCell)?.highlightsBy = []
        wantsLayer = true
        layer?.cornerRadius = 8
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited,
                                   .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
        layer?.hbBgResolver = { [weak self] in self?.restyle();return self?.layer?.backgroundColor }
    }
    override func mouseEntered(with e: NSEvent) { guard isEnabled else { return };hovered = true; restyle(animated: true) }
    override func mouseExited(with e: NSEvent) { hovered = false; restyle(animated: true) }
    override func viewDidHide() { super.viewDidHide();hovered=false;restyle() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { hovered=false;restyle() }
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
    }
    override func draw(_ dirtyRect: NSRect) {
        guard usesMeasuredContent else { super.draw(dirtyRect);return }
        let color: NSColor
        switch style {
        case .primary:color = .white
        case .danger:color=dangerMotion?.colors.last ?? Theme.pillErrFg.color
        default:color=Theme.dyn("text")
        }
        let text=measuredTextSize
        let iconWidth=icon == nil ? 0 : contentIconSize
        let gap=iconWidth>0 && !titleText.isEmpty ? CGFloat(6) : 0
        let textWidth = text.width
        var x=(bounds.width-textWidth-iconWidth-gap)/2
        if let icon {
            hbIcon(icon,size: iconWidth,tint: iconTintToken.map { Theme.dyn($0) } ?? color).draw(in: NSRect(x: x,y: (bounds.height-iconWidth)/2,width: iconWidth,height: iconWidth))
            x+=iconWidth+gap
        }
        if !titleText.isEmpty {
            if let context = NSGraphicsContext.current?.cgContext {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: titleText,
                    attributes: [.font: contentFont, .foregroundColor: color, .kern: 0]))
                var descent: CGFloat = 0
                CTLineGetTypographicBounds(line, nil, &descent, nil)
                context.saveGState()
                if usesGrayscaleText { context.setShouldSmoothFonts(false) }
                if isFlipped { context.translateBy(x: 0, y: bounds.height); context.scaleBy(x: 1, y: -1) }
                context.textMatrix = .identity
                context.textPosition = CGPoint(x: x, y: (bounds.height-text.height)/2+descent.rounded())
                CTLineDraw(line, context)
                context.restoreGState()
            }
        }
    }
    private func restyle(animated: Bool = false) {
        if style == .danger {
            if dangerMotion == nil {
                let motion=ControlColorMotion(in:self,duration:0.14)
                motion.onUpdate={ [weak self] in self?.applyDangerColors() }
                dangerMotion=motion
            }
            let factor:CGFloat=hovered && isEnabled ? 0.96 : 1
            let colors=[Theme.dangerBg.color,Theme.pillErrFg.color].map { source -> NSColor in
                guard let c=source.usingColorSpace(.sRGB) else { return source }
                return NSColor(srgbRed:c.redComponent*factor,green:c.greenComponent*factor,
                    blue:c.blueComponent*factor,alpha:c.alphaComponent)
            }
            dangerMotion?.set(colors,animated:animated)
            applyDangerColors()
            return
        }
        dangerMotion?.set([],animated:false)
        let fg: NSColor
        switch style {
        case .primary: fg = .white
        case .danger: fg = Theme.dyn("pillErrFg")
        default: fg = Theme.dyn("text")
        }
        let background: NSColor
        switch style {
            case .primary:
                background = (hovered ? Theme.primaryHover : Theme.blue).color
            case .danger: background = Theme.dangerBg.color
            case .ghost:
                background = (hovered ? Theme.btn : Theme.RGBA(0, 0)).color
            case .gray:
                background = (hovered ? Theme.btnHover : Theme.btn).color
        }
        layer?.backgroundColor=background.cgColor
        updateTitle(foreground:fg)
    }
    private func applyDangerColors() {
        guard style == .danger,let colors=dangerMotion?.colors,colors.count == 2 else { return }
        CATransaction.begin();CATransaction.setDisableActions(true)
        layer?.backgroundColor=colors[0].cgColor
        updateTitle(foreground:colors[1]);needsDisplay=true
        CATransaction.commit()
    }
    private func updateTitle(foreground fg: NSColor) {
        let font = contentFont
        let s = NSMutableAttributedString()
        if let icon {
            let att = NSTextAttachment()
            let iconSize = iconSizeOverride ?? (sm ? IconMetrics.small : IconMetrics.regular)
            att.image = hbIcon(icon, size: iconSize, tint: fg)
            att.bounds = NSRect(x: 0, y: 0, width: iconSize, height: iconSize)
            let m = NSMutableAttributedString(attachment: att)
            m.addAttribute(.baselineOffset, value: sm ? -2 : -3,
                           range: NSRange(location: 0, length: m.length))
            s.append(m)
            if !titleText.isEmpty {
                let spacer=NSTextAttachment()
                spacer.image=NSImage(size: NSSize(width: 6,height: 1))
                spacer.bounds=NSRect(x: 0,y: 0,width: 6,height: 1)
                s.append(NSAttributedString(attachment: spacer))
            }
        }
        s.append(NSAttributedString(string: titleText))
        s.addAttributes([.font: font, .foregroundColor: fg],
                        range: NSRange(location: 0, length: s.length))
        s.addAttribute(.kern, value: 0, range: NSRange(location: 0, length: s.length))
        attributedTitle = s
        invalidateIntrinsicContentSize()
        updateContentSize()
    }
}

/// prototype .tag：bluePill / greenPill 小标签。
func hbTagLabel(_ t: String, green: Bool = false, inline: Bool = false) -> HostTagLabel {
    let l = HostTagLabel(labelWithString: t)
    l.font = HostTagLabel.contentFont
    l.isInline = inline
    l.hbText = green ? "greenPillFg" : "bluePillFg"
    l.alignment = .center
    l.wantsLayer = true
    l.layer?.cornerRadius = 6
    l.layer?.hbBg = green ? "greenPillBg" : "bluePillBg"
    l.frame.size = l.intrinsicContentSize
    return l
}

private var kHbTapKey: UInt8 = 0
extension NSButton {
    /// 闭包点击（表格行内按钮用）。
    var onTap: (() -> Void)? {
        get { objc_getAssociatedObject(self, &kHbTapKey) as? () -> Void }
        set {
            objc_setAssociatedObject(self, &kHbTapKey, newValue,
                                     .OBJC_ASSOCIATION_RETAIN)
            if newValue != nil {
                target = self; action = #selector(hbTapFire)
            }
        }
    }
    @objc fileprivate func hbTapFire() { onTap?() }
}

/// prototype .sortsel：白底描边下拉。
final class SortSel: NSView, FormKeyboardControl {
    var items: [String] = [] { didSet { refresh() } }
    var selected = 0 { didSet { refresh() } }
    var onPick: ((Int) -> Void)?
    private let label = NSTextField(labelWithString: "")
    private var hovered = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.hbBorder = "line"
        layer?.hbBgResolver = { [weak self] in
            (self?.hovered == true ? Theme.subtle : Theme.card)
                .color.cgColor
        }
        label.font = .systemFont(ofSize: 12.5)
        label.hbText = "text2"
        label.frame = NSRect(x: 10, y: 7, width: frame.width - 32,
                             height: 16)
        label.autoresizingMask = [.width]
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        let cv = NSImageView(frame: NSRect(x: frame.width - 22, y: 9,
                                           width: 12, height: 12))
        cv.autoresizingMask = [.minXMargin]
        cv.image = hbIcon("chevron-d", size: 12, tint: Theme.dyn("text3"))
        addSubview(cv)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited,
                                   .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    private func refresh() {
        label.stringValue = items.indices.contains(selected)
            ? items[selected] : ""
    }
    override func mouseEntered(with e: NSEvent) { hovered = true }
    override func mouseExited(with e: NSEvent) { hovered = false }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let m = NSMenu()
        for (i, t) in items.enumerated() {
            let it = m.addItem(withTitle: t, action: #selector(pick(_:)),
                               keyEquivalent: "")
            it.target = self; it.tag = i
            it.state = i == selected ? .on : .off
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: self)
        window?.makeFirstResponder(self)
    }
    override func keyDown(with event: NSEvent) {
        if [36,49,125,126].contains(event.keyCode) { mouseDown(with: event) }
        else { super.keyDown(with: event) }
    }
    @objc private func pick(_ s: NSMenuItem) {
        selected = s.tag; onPick?(s.tag)
    }
}

/// prototype .table th：tableHead 底 + 12 semibold text2。
final class TableHeadCell: NSTableHeaderCell {
    var sortHovered = false
    var trailingIcon: String?
    var textSize: NSSize { TableHeaderTypography.size(stringValue) }
    func textLayout(in rect: NSRect) -> TableHeaderTypography.Layout {
        TableHeaderTypography.layout(stringValue, width: max(1, rect.width-28),
            color: Theme.dyn(sortHovered ? "blue" : "text2"))
    }
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        Theme.dyn("tableHead").setFill()
        cellFrame.fill()
        Theme.dyn("line").setFill()
        NSRect(x: cellFrame.minX, y: cellFrame.maxY - 1,
               width: cellFrame.width, height: 1).fill()
        let layout = textLayout(in: cellFrame), sz = layout.size
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: cellFrame).addClip()
        if let context = NSGraphicsContext.current?.cgContext {
            context.setShouldSmoothFonts(false)
            var top: CGFloat = 0
            for line in layout.lines {
                context.saveGState(); context.textMatrix = .identity
                let baseline = controlView.isFlipped ? cellFrame.midY-sz.height/2+top+line.ascent
                    : cellFrame.midY+sz.height/2-top-line.ascent
                context.translateBy(x: cellFrame.minX+14, y: baseline)
                if controlView.isFlipped { context.scaleBy(x: 1, y: -1) }
                CTLineDraw(line.text, context); context.restoreGState()
                top += line.size.height
            }
        }
        if let trailingIcon {
            hbIcon(trailingIcon, size: 13, tint: Theme.dyn("text2")).draw(
                in: NSRect(x: cellFrame.minX+14+sz.width+4, y: cellFrame.midY-6.5, width: 13, height: 13),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

class TableHeaderView: NSTableHeaderView {
    override func draw(_ dirtyRect: NSRect) {
        Theme.dyn("tableHead").setFill()
        bounds.fill()
        guard let tv = tableView else { return }
        for (i, c) in tv.tableColumns.enumerated() {
            c.headerCell.draw(withFrame: headerRect(ofColumn: i), in: self)
        }
    }
}

/// prototype .rowlink：hover #f6f9fc，行底细线，无系统选中高亮。
final class HostRowView: NSTableRowView {
    var contextActive = false { didSet { needsDisplay = true } }
    var multiSelected = false { didSet { needsDisplay = true } }
    var hasBottomSeparator=true
    var hostDragging = false { didSet { needsDisplay = true } }
    private var hovered = false { didSet { needsDisplay = true } }
    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited,
                                   .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with e: NSEvent) { hovered = true }
    override func mouseExited(with e: NSEvent) { hovered = false }
    override func drawBackground(in dirtyRect: NSRect) {
        if contextActive || multiSelected || hostDragging || hovered {
            (contextActive || multiSelected || hostDragging ? Theme.bluePillBg.color : Theme.dyn("rowHover")).setFill()
            dirtyRect.fill()
        }
        if multiSelected { Theme.blue.color.setFill(); NSRect(x:0,y:0,width:3,height:bounds.height).fill() }
    }
    override func drawSeparator(in dirtyRect: NSRect) {
        guard hasBottomSeparator else { return }
        Theme.dyn("rowLine").setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width,
               height: 1).fill()
    }
    override func drawSelection(in dirtyRect: NSRect) {}
}

// MARK: - 主机页

/// Capture the row before AppKit's nested menu loop resets clickedRow. Blank
/// table space must not inherit actions for an unrelated selected host.
final class HostContextTable: NSTableView {
    var contextMenuForRow: ((Int) -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let window, event.window === window, !isHiddenOrHasHiddenAncestor else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        guard visibleRect.contains(point) else { return nil }
        let row = self.row(at: point)
        guard row >= 0, row < numberOfRows else { return nil }
        return contextMenuForRow?(row)
    }
}

/// 主机页（对齐 prototype hostsView）：
/// quickbar(搜索+⌘K+Connect)；toolbar(New host▾/Serial/排序/视图)；
/// 分组 chips；Hosts·N + 卡片网格/表格；400px 详情抽屉。
final class HostsPage: NSView, NSTableViewDataSource, NSTableViewDelegate,
                       NSCollectionViewDataSource,
                       NSCollectionViewDelegateFlowLayout,
                       NSTextFieldDelegate, NSMenuItemValidation {
    let store = HostStore()
    private var filtered: [HostRec] = []
    private var query = ""
    private(set) var selectedHostIDs: [String] = []
    private var contextActiveID: String?
    private var marqueeBounds = NSRect.zero
    private var marqueeOrigin: NSPoint?, marqueeStarted = false, marqueeUnion = false
    private var marqueeBase: [String] = []
    private var marqueeView: PassView?
    private var batchBar: NSView?
    private var batchGroupModal: HModal?

    private enum GroupFilter: Equatable { case all, tunnel, group(String) }
    private var chipFilter: GroupFilter = .all
    private var chipIds: [GroupFilter] = []
    private var cardMode = true
    private var sortKey = Vault.shared.setting("hosts_sort") ?? "name" // manual|name|last|proto

    var onConnect: ((HostRec) -> Void)?
    var onQuick: ((String) -> Void)?
    var onDesktopQuick: ((DesktopQuickTarget) -> Void)?
    var onSftp: ((String) -> Void)?

    private let quickBar = ModalFieldBox()
    private let toolbar = NSView()
    private let listSurface = HostListSurface()
    private let search = NSTextField()
    private let chipsRow = HostGroupChips()
    private let countL = InheritingTextField(labelWithString: "")
    private let interactionHint = NSTextField(labelWithString:L("单击看详情 · 双击连接 · 长按拖动排序或移入/移出分组"))
    private let table = HostContextTable()
    private var listScroll: NSScrollView { listSurface.scroll }
    private var grid: NSCollectionView!
    private let gridScroll = NSScrollView()
    private var sortSel: SortSel!
    private var modeBtns: [HostModeButton] = []
    private var gridSizeObservers: [NSObjectProtocol] = []
    private var sizingGrid = false
    private var gridClipWidth: CGFloat = -1
    private var emptyView: NSView!
    private var scrim: NSView?
    private var drawer: HostDrawer?
    private var drawerFocus: FocusBookmark?
    var isDrawerOpen: Bool { drawer != nil }
    private var drawerHost: HostRec?

    private(set) lazy var hostGesture:HostBrowserGesture = {
        let gesture = HostBrowserGesture()
        gesture.intercept = { [weak self] in self?.interceptHostEvent($0) ?? false }
        gesture.onPress = { [weak self] id, flags in
            guard let self else { return false }
            if !flags.intersection([.command,.control,.shift]).isEmpty {
                self.toggleHostSelection(id); return true
            }
            self.setHostSelection([]); return false
        }
        gesture.hit = { [weak self] in self?.hostAtMouseDown($0) }
        gesture.onSingle = { [weak self] id in
            guard let self,!self.isHiddenOrHasHiddenAncestor,let host = self.filtered.first(where: { $0.id == id }) else { return }
            self.showDrawer(host)
        }
        gesture.onDouble = { [weak self] id in
            guard let self,let host = self.filtered.first(where: { $0.id == id }) else { return }
            self.connectBrowserHost(host)
        }
        gesture.onBegin = { [weak self] id,point in self?.beginHostDrag(id,at:point) }
        gesture.onMove = { [weak self] point in self?.moveHostDrag(to:point) }
        gesture.onEnd = { [weak self] commit,point in self?.finishHostDrag(commit:commit,at:point) }
        return gesture
    }()
    private var dragID:String?, dragOriginal:[HostRec] = []
    private var dragGhost:HostDragGhost?
    private var dragGroup:String?, lastHostFlip:TimeInterval = 0
    private var dragPointer = NSPoint.zero,dragScrollTimer:Timer?
    var previewHostIDs:[String] { filtered.map(\.id) }
    var hostSortMode:String { sortKey }
    private lazy var modelRefresh = VisiblePageRefresh(owner: self) { [weak self] in self?.reload() }
    func cancelHostInteraction() { hostGesture.cancel(); cancelMarquee() }
    override func viewDidUnhide() { super.viewDidUnhide(); modelRefresh.resume() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); hostGesture.attach(to:window); modelRefresh.resume()
        if window == nil { cancelMarquee() }
    }
    override func viewDidHide() { super.viewDidHide(); modelRefresh.suspend(); closeDrawer(); cancelMarquee(); if let window, VMenu.isOpen(in:window) { VMenu.close() } }
    private func connectBrowserHost(_ host:HostRec) {
        closeDrawer(); onConnect?(host)
    }
    private func hostAtMouseDown(_ event:NSEvent) -> String? {
        guard !isHiddenOrHasHiddenAncestor,!isDrawerOpen else { return nil }
        let point = convert(event.locationInWindow,from:nil)
        guard bounds.contains(point) else { return nil }
        var hit = browserHit(at:event.locationInWindow)
        guard let initial = hit,initial === self || initial.isDescendant(of:self) else { return nil }
        while let view = hit,view !== self {
            if view is NSButton || view is NSPopUpButton || (view as? NSTextField)?.isEditable == true { return nil }
            if let card = view as? HostCard,card.isQuickConnect(event.locationInWindow) { return nil }
            hit = view.superview
        }
        return browserIndex(at:event.locationInWindow).map { filtered[$0].id }
    }
    private func browserHit(at point:NSPoint) -> NSView? {
        guard let window,window.attachedSheet == nil,
              let hit=WindowOverlay.hit(in:window,at:point),
              hit === self || hit.isDescendant(of:self) else { return nil }
        return hit
    }
    private func browserIndex(at point:NSPoint) -> Int? {
        if cardMode {
            guard gridScroll.contentView.bounds.contains(gridScroll.contentView.convert(point,from:nil)),
                  let index = grid.indexPathForItem(at:grid.convert(point,from:nil))?.item,filtered.indices.contains(index) else { return nil }
            return index
        }
        let row = table.row(at:table.convert(point,from:nil))
        return filtered.indices.contains(row) && listScroll.contentView.bounds.contains(listScroll.contentView.convert(point,from:nil)) ? row : nil
    }
    private func browserViews() -> [(String,NSView)] {
        if cardMode { return grid.visibleItems().compactMap { item in
            guard let card = item.view as? HostCard,let id = card.host?.id else { return nil }; return (id,card)
        } }
        return filtered.indices.compactMap { index in table.rowView(atRow:index,makeIfNecessary:false).map { (filtered[index].id,$0) } }
    }
    private func beginHostDrag(_ id:String,at point:NSPoint) {
        guard let host = filtered.first(where: { $0.id == id }),let root=window?.contentView else { hostGesture.cancel(); return }
        dragID = id; dragOriginal = filtered; lastHostFlip = 0
        let ghost = HostDragGhost(host:host);dragGhost = ghost
        ghost.setHint(L("拖到主机排序 · 拖到分组归类"))
        WindowOverlay.attach(ghost,to:root,order:.hostGhost)
        NSCursor.closedHand.push();updateDragSlot();moveHostDrag(to:point)
        dragScrollTimer = Timer.scheduledTimer(withTimeInterval:0.05,repeats:true) { [weak self] _ in self?.scrollHostDrag() }
    }
    private func scrollHostDrag() {
        guard dragID != nil,browserHit(at:dragPointer) != nil else { return }
        let scroll = cardMode ? gridScroll : listScroll,clip = (cardMode ? gridScroll : listScroll).contentView
        guard let document = scroll.documentView else { return }
        let point = clip.convert(dragPointer,from:nil),visible = clip.bounds
        guard point.x >= visible.minX,point.x <= visible.maxX,point.y >= visible.minY,point.y <= visible.maxY else { return }
        let step:CGFloat = point.y < visible.minY+22 ? -14 : point.y > visible.maxY-22 ? 14 : 0
        let next = min(max(0,document.bounds.height-visible.height),max(0,visible.minY+step))
        guard step != 0,abs(next-visible.minY)>0.5 else { return }
        clip.scroll(to:NSPoint(x:visible.minX,y:next));scroll.reflectScrolledClipView(clip)
        updateDragSlot();moveHostDrag(to:dragPointer)
    }
    private func updateDragSlot() {
        guard let id = dragID else { return }
        for (host,view) in browserViews() {
            let dragging = host == id
            if let card = view as? HostCard { card.setHostDragging(dragging) }
            else if let row = view as? HostRowView { row.hostDragging = dragging; row.alphaValue = dragging ? 0.55 : 1 }
        }
    }
    private func paintDragChips(hover:Int? = nil) {
        for (i,view) in chipsRow.subviews.enumerated() {
            guard let button = view as? HostGroupChip,chipIds.indices.contains(i) else { continue }
            button.setHostDrop(valid:chipIds[i] != .tunnel,dragging:dragID != nil,hot:i == hover,selected:chipFilter == chipIds[i])
        }
    }
    private func moveHostDrag(to point:NSPoint) {
        guard let id = dragID,let ghost = dragGhost,let source = filtered.firstIndex(where: { $0.id == id }) else { return }
        dragPointer = point
        let local = convert(point,from:nil)
        // The fixed ghost belongs to the window root, not the scrolled page.
        // Keep page coordinates for drop targets and root coordinates for it.
        let ghostHost=ghost.superview ?? self,anchor=ghostHost.convert(point,from:nil),limit=ghostHost.bounds
        let top=ghostHost.isFlipped ? anchor.y-18 : anchor.y+18-ghost.frame.height
        ghost.frame.origin = NSPoint(x:min(max(limit.minX+8,anchor.x+12),max(limit.minX+8,limit.maxX-ghost.frame.width-8)),
                                    y:min(max(limit.minY+8,top),max(limit.minY+8,limit.maxY-ghost.frame.height-8)))
        dragGroup = nil
        guard browserHit(at:point) != nil else {
            paintDragChips()
            ghost.setHint(previewHostIDs == dragOriginal.map(\.id) ? L("拖到主机排序 · 拖到分组归类") : L("松开确认当前位置"))
            return
        }
        for (i,chip) in chipsRow.subviews.enumerated() where chipIds.indices.contains(i) {
            if chip.convert(chip.bounds,to:self).contains(local),chipIds[i] != .tunnel {
                if case .group(let group) = chipIds[i] {
                    dragGroup = group
                    ghost.setHint(String(format:filtered[source].group == group ? L("已在分组「%@」") : L("移入分组「%@」"),group))
                } else {
                    dragGroup = "";let group = filtered[source].group
                    ghost.setHint(group.isEmpty ? L("当前未分组") : String(format:L("移出分组「%@」（解除分组）"),group))
                }
                paintDragChips(hover:i);return
            }
        }
        paintDragChips()
        guard let target = browserIndex(at:point),target != source else {
            ghost.setHint(previewHostIDs == dragOriginal.map(\.id) ? L("拖到主机排序 · 拖到分组归类") : L("松开确认当前位置"))
            return
        }
        guard CACurrentMediaTime()-lastHostFlip >= 0.16 else { return }
        let targetFrame:NSRect
        if cardMode,let attributes = grid.collectionViewLayout?.layoutAttributesForItem(at:IndexPath(item:target,section:0)) {
            targetFrame = grid.convert(attributes.frame,to:self)
        } else { targetFrame = table.convert(table.rect(ofRow:target),to:self) }
        let after = cardMode ? local.x > targetFrame.midX : local.y < targetFrame.midY
        let insertion = target + (after ? 1 : 0)
        let destination = insertion-(source < insertion ? 1 : 0)
        guard destination != source else { return }
        let before = Dictionary(uniqueKeysWithValues:browserViews().map { ($0.0,$0.1.convert($0.1.bounds,to:self)) })
        let host = filtered.remove(at:source);filtered.insert(host,at:destination)
        table.reloadData();grid.reloadData();grid.layoutSubtreeIfNeeded();table.layoutSubtreeIfNeeded()
        for (id,view) in browserViews() {
            view.layer?.removeAnimation(forKey:"host-reorder")
            guard id != dragID,!ViewEntrance.reduceMotion,let old = before[id],let parent = view.superview else { continue }
            let start = parent.convert(old,from:self),end = view.frame
            guard abs(start.minX-end.minX) >= 1 || abs(start.minY-end.minY) >= 1 else { continue }
            let x = CABasicAnimation(keyPath:"transform.translation.x");x.fromValue = start.minX-end.minX;x.toValue = 0
            let y = CABasicAnimation(keyPath:"transform.translation.y");y.fromValue = start.minY-end.minY;y.toValue = 0
            let animation = CAAnimationGroup();animation.animations=[x,y];animation.duration=0.2
            animation.timingFunction=CAMediaTimingFunction(controlPoints:0.22,1,0.36,1);view.layer?.add(animation,forKey:"host-reorder")
        }
        lastHostFlip = CACurrentMediaTime();ghost.setHint(L("已实时预览新位置 · 松开确认"));updateDragSlot()
    }
    private func finishHostDrag(commit:Bool,at point:NSPoint) {
        guard let id = dragID else { return }
        // Release confirms the existing preview; it is not another move that
        // may discover a formerly obscured target. Keep the outside guard.
        let commit = commit && bounds.contains(convert(point,from:nil))
        let oldHost = dragOriginal.first { $0.id == id }
        let order = previewHostIDs,changed = order != dragOriginal.map(\.id),group = dragGroup
        dragScrollTimer?.invalidate();dragScrollTimer = nil
        dragID = nil;dragGroup = nil;dragGhost?.removeFromSuperview();dragGhost = nil
        NSCursor.pop()
        for (_,view) in browserViews() {
            (view as? HostCard)?.setHostDragging(false); (view as? HostRowView)?.hostDragging = false
            view.alphaValue = 1; view.layer?.removeAnimation(forKey:"host-reorder")
        }
        if commit,let group {
            if !setHostGroup(id:id,group:group) { OperationFeedback.info(L("移动主机失败，请重试"),in:self,kind:.err) }
            else if oldHost?.group != group { OperationFeedback.info(group.isEmpty ? L("已解除主机分组") : String(format:L("已移入分组「%@」"),group),in:self) }
        } else if commit,changed,let vault = Vault.shared.vault {
            let strings = order.map { strdup($0) };defer { strings.forEach { free($0) } }
            if hb_vault_reorder_hosts(vault,strings.map { UnsafePointer($0) },strings.count) == HB_OK {
                sortKey = "manual";sortSel.selected = 0
                OperationFeedback.info(L("主机顺序已保存"),in:self)
            } else { OperationFeedback.info(L("保存主机顺序失败，请重试"),in:self,kind:.err) }
        }
        store.reload();refilter();dragOriginal = []
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        build()
        reload()
        NotificationCenter.default.addObserver(self, selector: #selector(groupRecordsChanged(_:)),
            name: .hbVaultChanged, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }
    deinit { gridSizeObservers.forEach(NotificationCenter.default.removeObserver) }
    override func layout() {
        super.layout()
        layoutGroupSection(); sizeGrid(); sizeColumns()
        layoutBatchBar()
    }

    private func build() {
        wantsLayer = true
        layer?.hbBg = "content"
        let W = frame.width, H = frame.height

        // ── quickbar：搜索 + ⌘K + Connect ──
        quickBar.frame = NSRect(x: 18, y: H - 54, width: W - 36, height: 40)
        quickBar.autoresizingMask = [.width, .minYMargin]
        quickBar.wantsLayer = true
        quickBar.focusCornerRadius = 10
        quickBar.setAccessibilityIdentifier("hosts-quickbar")
        quickBar.layer?.borderWidth = 1
        quickBar.layer?.hbBorder = "line"
        quickBar.layer?.hbBg = "subtle"
        addSubview(quickBar)
        let qw = quickBar.frame.width
        let si = NSImageView(frame: NSRect(x: 14, y: 12, width: 16,
                                           height: 16))
        si.image = hbIcon("search", size: 16, tint: Theme.dyn("text3"))
        quickBar.addSubview(si)
        search.autoresizingMask = [.width]
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.font = .systemFont(ofSize: 13.5)
        search.hbText = "text"
        search.placeholderAttributedString = NSAttributedString(string: L("搜索主机，或输入 user@host[:port] / ssh user@host -p 端口 / rdp:// / vnc://"),attributes: [.foregroundColor:Theme.dyn("text3"),.font:NSFont.systemFont(ofSize: 13.5)])
        layoutSingleLineField(search, in: NSRect(x: 38, y: 0, width: qw - 38 - 142, height: quickBar.bounds.height))
        search.delegate = self
        search.cell?.sendsActionOnEndEditing = false
        search.target = self; search.action = #selector(connectSel)
        search.setAccessibilityIdentifier("hosts-search")
        quickBar.addSubview(search)
        let kk = KeycapHint("⌘K", background: "subtle") { [weak self] in self?.openPalette() }
        kk.setAccessibilityIdentifier("hosts-palette")
        kk.toolTip = L("全局命令面板");kk.setAccessibilityLabel(L("全局命令面板"))
        kk.frame = NSRect(x: qw - 134, y: 9, width: 36, height: 22)
        kk.autoresizingMask = [.minXMargin]
        quickBar.addSubview(kk)
        let cb = HBtn(L("连接"), sm: true)
        cb.usesMeasuredContent=true
        cb.target = self; cb.action = #selector(connectSel)
        cb.frame = NSRect(x: qw - 90, y: 6, width: 82, height: 28)
        cb.autoresizingMask = [.minXMargin]
        cb.setAccessibilityIdentifier("hosts-connect")
        quickBar.addSubview(cb)

        // ── toolbar：New host▾ · Serial ··· 排序 + 视图 ──
        let bar2 = toolbar
        bar2.frame = NSRect(x: 18,y: H-98,width: W-36,height: 32)
        bar2.setAccessibilityIdentifier("hosts-toolbar")
        bar2.autoresizingMask = [.width, .minYMargin]
        addSubview(bar2)
        let tw = bar2.frame.width
        let nb = HBtn(L("新建主机"), style: .gray, icon: "plus")
        SplitButtonMetrics.configure(nb)
        nb.target = self; nb.action = #selector(newHost)
        nb.frame = NSRect(x: 0, y: 1, width: 110, height: 30)
        nb.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        nb.setAccessibilityIdentifier("hosts-new")
        bar2.addSubview(nb)
        let imp = HBtn("▾", style: .gray)
        SplitButtonMetrics.configure(imp)
        imp.target = self; imp.action = #selector(importMenu(_:))
        imp.frame = NSRect(x: 110, y: 1, width: 30, height: 30)
        imp.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        imp.setAccessibilityIdentifier("hosts-import")
        bar2.addSubview(imp)
        let divider = NSView(frame: NSRect(x: 110, y: 1, width: 1,
                                           height: 30))
        divider.setAccessibilityIdentifier("hosts-split-divider")
        divider.wantsLayer = true
        divider.layer?.hbBg = "lineStrong"
        bar2.addSubview(divider)
        let serial = HBtn(L("串口"), style: .ghost, icon: "plug")
        serial.usesMeasuredContent=true
        serial.target = self; serial.action = #selector(serialInfo)
        serial.setAccessibilityIdentifier("hosts-serial")
        serial.frame = NSRect(x: 148, y: 1, width: 88, height: 30)
        bar2.addSubview(serial)
        sortSel = SortSel(frame: NSRect(x: tw - 184, y: 1,
                                        width: 112, height: 30))
        sortSel.autoresizingMask = [.minXMargin]
        sortSel.items = [L("自定义顺序"),L("按名称"), L("按最近连接"), L("按协议")]
        sortSel.selected = ["manual","name","last","proto"].firstIndex(of:sortKey) ?? 1
        sortSel.onPick = { [weak self] i in
            self?.cancelHostInteraction()
            self?.sortKey = ["manual","name", "last", "proto"][i]
            if let key = self?.sortKey { Vault.shared.setSetting("hosts_sort",key) }
            self?.refilter()
        }
        sortSel.setAccessibilityIdentifier("hosts-sort")
        bar2.addSubview(sortSel)
        for i in 0..<2 {
            let b = HostModeButton(icon: i == 0 ? "grid" : "list",title: i == 0 ? L("卡片视图") : L("列表视图"))
            b.target = self;b.action = #selector(modeHit(_:))
            b.tag = i
            b.isBordered = false
            b.wantsLayer = true
            b.layer?.cornerRadius = 7
            b.frame = NSRect(x: tw - 66 + CGFloat(i) * 34, y: 1,
                             width: 32, height: 30)
            b.autoresizingMask = [.minXMargin]
            b.setAccessibilityIdentifier(i == 0 ? "hosts-mode"
                                                : "hosts-mode-list")
            bar2.addSubview(b)
            modeBtns.append(b)
        }
        refreshModeBtns()

        // ── 分组 chips ──
        chipsRow.frame = NSRect(x: 18, y: H - 132, width: W - 36, height: 29)
        chipsRow.autoresizingMask = [.width, .minYMargin]
        addSubview(chipsRow)

        // ── Hosts · N ──
        countL.font = .boldSystemFont(ofSize: 13)
        countL.hbText = "inherit"
        countL.frame = NSRect(x: 20, y: H - 160, width: 300, height: 18)
        countL.autoresizingMask = [.minYMargin]
        addSubview(countL)
        interactionHint.font = .systemFont(ofSize:11.5);interactionHint.hbText="text3"
        interactionHint.lineBreakMode = .byTruncatingTail;interactionHint.toolTip=interactionHint.stringValue
        interactionHint.alignment = .right;addSubview(interactionHint)

        // ── 卡片网格 ──
        let cy = H - 168
        let lay = HostGridFlowLayout()
        lay.minimumInteritemSpacing = 12
        lay.minimumLineSpacing = 12
        lay.sectionInset = NSEdgeInsets(top: 4, left: 18,
                                        bottom: 20, right: 18)
        grid = NSCollectionView(frame: NSRect(x: 0, y: 0, width: W,
                                              height: cy))
        grid.collectionViewLayout = lay
        grid.isSelectable = true
        grid.backgroundColors = [.clear]
        grid.register(HostCardItem.self,
                      forItemWithIdentifier: .init("card"))
        grid.dataSource = self; grid.delegate = self
        gridScroll.documentView = grid
        gridScroll.hasVerticalScroller = true
        gridScroll.autohidesScrollers = true
        gridScroll.drawsBackground = false
        gridScroll.frame = NSRect(x: 0, y: 0, width: W, height: cy)
        gridScroll.autoresizingMask = [.width, .height]
        addSubview(gridScroll)
        sizeGrid()

        // ── 表格 ──
        listScroll.frame = NSRect(x: 18, y: 8, width: W - 36,
                                  height: H - 184)
        listScroll.autoresizingMask = []
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.scrollerStyle = .overlay
        listScroll.drawsBackground = false
        listScroll.wantsLayer = true
        listScroll.layer?.cornerRadius = 10
        listScroll.layer?.masksToBounds = true
        listScroll.layer?.hbBg = "card"
        listSurface.frame=listScroll.frame;listSurface.autoresizingMask=[]
        listSurface.setAccessibilityIdentifier("hosts-list-surface")
        addSubview(listSurface)
        listScroll.frame=listSurface.bounds
        listSurface.onLayout = { [weak self] in self?.sizeColumns() }
        for (cid, title) in [("name", L("名称")), ("user", L("用户")),
                             ("port", L("端口")), ("proto", L("协议")),
                             ("group", L("分组")), ("go", "")] {
            let c = NSTableColumn(identifier: .init(cid))
            c.title = title
            c.headerCell = TableHeadCell(textCell: title)
            c.resizingMask = [];c.minWidth = 0
            table.addTableColumn(c)
        }
        table.frame = listScroll.bounds
        table.autoresizingMask = [.width]
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.dataSource = self; table.delegate = self
        table.rowHeight = max(27,HBtn(L("连接"),sm: true).paddedContentSize.height)+23
        table.intercellSpacing = .zero
        table.headerView = TableHeaderView(frame: NSRect(x: 0, y: 0,
                                                         width: W - 36,
                                                         height: TableHeaderTypography.height(for: table, border: 1)))
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.gridStyleMask = []
        table.style = .plain
        table.action = #selector(rowClick)
        table.doubleAction = #selector(doubleClick)
        table.target = self
        table.contextMenuForRow = { [weak self] row in
            guard let self, self.filtered.indices.contains(row) else { return nil }
            return self.ctxMenu(for: self.filtered[row].id)
        }
        table.setAccessibilityIdentifier("hosts-table")
        listScroll.documentView = table
        listSurface.isHidden = true
        gridScroll.setAccessibilityIdentifier("hosts-grid-scroll")
        listScroll.setAccessibilityIdentifier("hosts-list-scroll")
        gridScroll.contentView.postsBoundsChangedNotifications = true
        gridScroll.contentView.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            gridSizeObservers.append(NotificationCenter.default.addObserver(forName: name,object: gridScroll.contentView,queue: .main) { [weak self] _ in self?.sizeGrid() })
        }
        sizeColumns()

        buildEmpty()
        layoutGroupSection()
    }

    private func layoutGroupSection() {
        let width=max(0,bounds.width-36)
        func button(_ id: String) -> HBtn? { toolbar.subviews.compactMap { $0 as? HBtn }.first { $0.accessibilityIdentifier()==id } }
        let main=button("hosts-new"), drop=button("hosts-import"),serial=button("hosts-serial")
        let height=max(30,main?.paddedContentSize.height ?? 32)
        toolbar.frame=NSRect(x: 18,y: bounds.height-54-12-height,width: width,height: height)
        let mainWidth=main?.paddedContentSize.width ?? 104
        main?.frame=NSRect(x: 0,y: 0,width: mainWidth,height: height)
        let dropWidth=drop.map(SplitButtonMetrics.dropdownWidth) ?? 25.3125
        drop?.frame=NSRect(x: mainWidth+1,y: 0,width: dropWidth-1,height: height)
        toolbar.subviews.first { $0.accessibilityIdentifier()=="hosts-split-divider" }?.frame=NSRect(x: mainWidth,y: 0,width: 1,height: height)
        serial?.frame=NSRect(x: mainWidth+dropWidth+8,y: 0,width: serial?.paddedContentSize.width ?? 83,height: height)
        sortSel?.frame=NSRect(x: max(0,width-184),y: (height-30)/2,width: 112,height: 30)
        for (index,button) in modeBtns.enumerated() { button.frame=NSRect(x: width-66+CGFloat(index)*34,y: (height-30)/2,width: 32,height: 30) }
        if let connect=quickBar.subviews.compactMap({$0 as? HBtn}).first {
            let size=connect.paddedContentSize
            connect.frame=NSRect(x: quickBar.bounds.width-7-size.width,y: (40-size.height)/2,width: size.width,height: size.height)
            if let key=quickBar.subviews.first(where: {$0.accessibilityIdentifier()=="hosts-palette"}) {
                key.frame.origin.x=connect.frame.minX-8-key.frame.width
                layoutSingleLineField(search, in: NSRect(x: 38, y: 0, width: key.frame.minX-8-38, height: quickBar.bounds.height))
            }
        }
        let chipHeight=chipsRow.height(for: width)
        chipsRow.frame=NSRect(x: 18,y: toolbar.frame.minY-12-chipHeight,width: width,height: chipHeight)
        chipsRow.needsLayout=true
        countL.frame.origin.y=chipsRow.frame.minY-4-14-countL.frame.height
        interactionHint.isHidden = bounds.width < 700
        interactionHint.frame = NSRect(x:180,y:countL.frame.minY,width:max(0,bounds.width-200),height:18)
        let top=countL.frame.minY-10
        gridScroll.frame=NSRect(x: 0,y: 0,width: bounds.width,height: max(0,top+4))
        let tableHeight=(table.headerView?.frame.height ?? 40)+CGFloat(filtered.count)*table.rowHeight+1
        let available=max(0,top-20)
        let shown=min(available,tableHeight)
        listSurface.frame=NSRect(x: 18,y: top-shown,width: width,height: shown)
        listSurface.needsLayout=true
        emptyView?.frame=NSRect(x: 0,y: 0,width: bounds.width,height: max(0,top+4))
    }

    private func buildEmpty() {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: frame.width,
                                                height: max(0, frame.height - 168)))
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let actions = NSStackView()
        actions.spacing = 8
        let clear = HBtn(L("清除筛选"), sm: true)
        clear.target = self; clear.action = #selector(clearFilters)
        clear.setAccessibilityIdentifier("hosts-empty-clear")
        let create = HBtn(L("新建主机"), style: .primary, sm: true)
        create.target = self; create.action = #selector(newHost)
        create.setAccessibilityIdentifier("hosts-empty-new")
        for button in [clear, create] {
            actions.addArrangedSubview(button)
            button.constrainToContent()
        }
        let empty = vEmptyState(icon: "search", title: L("没有匹配的主机"),
            sub: L("换个关键词或分组试试，也可以直接新建一台。"),
            padding: NSEdgeInsets(top: 36, left: 18, bottom: 36, right: 18), actions: actions)
        empty.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = empty
        empty.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        addSubview(scroll)
        emptyView = scroll
        scroll.isHidden = true
    }

    private func sizeGrid() {
        guard !sizingGrid, let grid,let layout=grid.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
        sizingGrid = true; defer { sizingGrid = false }
        gridScroll.tile()
        let clipWidth=gridScroll.contentView.bounds.width
        if grid.frame.width != clipWidth { grid.setFrameSize(NSSize(width: clipWidth,height: grid.frame.height)) }
        let usable=max(0,clipWidth-36)
        let columns=max(1,Int((usable+12)/312))
        let scale=window?.backingScaleFactor ?? 2
        let width=floor(max(0,(usable-CGFloat(columns-1)*12)/CGFloat(columns))*scale)/scale
        let size=NSSize(width: width,height: 66)
        let viewportChanged = gridClipWidth != clipWidth
        gridClipWidth = clipWidth
        if layout.itemSize != size { layout.itemSize=size }
        else if viewportChanged { layout.invalidateLayout() }
    }
    private func sizeColumns() {
        guard table.tableColumns.count==6 else { return }
        listScroll.tile()
        let width=max(0,listScroll.contentView.bounds.width)
        let name=width*0.34,action=min(160,width-name)
        let middle=max(0,(width-name-action)/4)
        for (column,size) in zip(table.tableColumns,[name,middle,middle,middle,middle,action]) where abs(column.width-size)>0.01 { column.width=size }
        let headerHeight = TableHeaderTypography.height(for: table, border: 1)
        if table.headerView?.frame.height != headerHeight {
            table.headerView?.frame.size.height = headerHeight
            needsLayout = true
        }
        // AppKit may round columns up or retain an obsolete document extent
        // while tiling after resize. Fit the same clip width and keep every row
        // inside the scrollable document, including the last row after reflow.
        let rowsHeight=table.numberOfRows>0 ? table.rect(ofRow:table.numberOfRows-1).maxY : 0
        let size=NSSize(width:width,height:max(rowsHeight,listScroll.contentView.bounds.height))
        if table.frame.size != size { table.setFrameSize(size) }
    }

    func reload() {
        store.reload()
        refilter()
    }
    @objc private func groupRecordsChanged(_ notification: Notification) {
        let type = notification.userInfo?["type"] as? String ?? ""
        if ["host", "group", "reset"].contains(type) || (type == "log" && sortKey == "last") {
            modelRefresh.invalidate()
        }
    }
    /// dev hook：设置查询并触发过滤（用于测延迟）
    func devSearch(_ q: String) {
        search.stringValue = q
        query = q
        refilter()
    }
    /// dev hook：选中某主机并滚动到它
    func devSelect(id: String) -> Bool {
        if cardMode {
            guard let i = filtered.firstIndex(where: { $0.id == id })
            else { return false }
            grid.selectionIndexes = [i]
            grid.scrollToItems(at: [IndexPath(item: i, section: 0)],
                               scrollPosition: .centeredVertically)
            showDrawer(filtered[i])
            return true
        }
        guard let ri = filtered.firstIndex(where: { $0.id == id })
        else { return false }
        table.selectRowIndexes(IndexSet(integer: ri),
                               byExtendingSelection: false)
        table.scrollRowToVisible(ri)
        showDrawer(filtered[ri])
        return true
    }
    /// Debug and native chip drops share the same fresh-object write path.
    func devSetGroup(id: String, group: String) -> Bool {
        setHostGroup(id:id,group:group)
    }
    private func setHostGroup(id: String, group: String) -> Bool {
        guard let h = store.hosts.first(where: { $0.id == id })
        else { return false }
        guard let object = Vault.shared.get(h.id) else { return false }
        defer { hb_obj_free(object) }
        guard hb_obj_type(object).str == "host",!hb_obj_tombstone(object) else { return false }
        hb_obj_set_str(object,"group",group)
        guard hb_vault_put(Vault.shared.vault,object) == HB_OK else { return false }
        reload()
        return true
    }
    /// dev hook：选中并请求删除（仍需前置确认）。
    func devDelete(id: String) -> Bool {
        guard devSelect(id: id) else { return false }
        ctxDel()
        return true
    }
    #if DEBUG
    func devHostScroll() -> NSScrollView? {
        layoutSubtreeIfNeeded()
        let cv: NSView = cardMode ? grid : table
        guard let scroll = cv.enclosingScrollView, scroll.window != nil,
              !scroll.isHiddenOrHasHiddenAncestor else { return nil }
        scroll.layoutSubtreeIfNeeded()
        cv.layoutSubtreeIfNeeded()
        return scroll
    }

    func devScrollTest(steps: Int = 40) -> Double? {
        guard let scroll = devHostScroll(), let cv = scroll.documentView, steps > 0 else { return nil }
        let clip = scroll.contentView
        let maxY = cv.bounds.height - clip.bounds.height
        guard clip.bounds.height > 0, maxY >= CGFloat(steps) else { return nil }
        clip.scroll(to: .zero)
        let t0 = CACurrentMediaTime()
        for i in 1...steps {
            let before = clip.bounds.minY
            clip.scroll(to: NSPoint(x: 0, y: maxY * CGFloat(i) / CGFloat(steps)))
            scroll.reflectScrolledClipView(clip)
            cv.layoutSubtreeIfNeeded()
            scroll.displayIfNeeded()
            guard clip.bounds.minY > before else { return nil }
        }
        return (CACurrentMediaTime() - t0) * 1000 / Double(steps)
    }
    #endif

    private func refilter() {
        cancelHostInteraction()
        var hs = store.hosts.filter { h in
            guard h.match(query) else { return false }
            switch chipFilter {
            case .all: return true
            case .tunnel: return !h.via.isEmpty || h.tunnel == "ssh"
            case .group(let name): return h.group == name
            }
        }
        switch sortKey {
        case "manual": break // Vault already orders by the persistent order field.
        case "last":
            let recent=Vault.shared.vault.map { ConnectionLog.latestByHost(in: $0) } ?? [:]
            hs.sort {
                let left=recent[$0.id]?.timestamp ?? 0,right=recent[$1.id]?.timestamp ?? 0
                return left==right ? ($0.label,$0.id)<($1.label,$1.id) : left>right
            }
        case "proto": hs.sort {
            ($0.proto, $0.label) < ($1.proto, $1.label) }
        default: hs.sort {
            $0.label.localizedCompare($1.label) == .orderedAscending }
        }
        filtered = hs
        selectedHostIDs.removeAll { id in !hs.contains(where: { $0.id == id }) }
        countL.stringValue = String(format: L("主机 · %d"), hs.count)
        rebuildChips()
        table.reloadData()
        grid.reloadData()
        let empty = hs.isEmpty
        emptyView.isHidden = !empty
        gridScroll.isHidden = !cardMode || empty
        listSurface.isHidden = cardMode || empty
        refreshHostSelection()
        needsLayout=true
    }

    // MARK: chips（全部 + 分组 + SSH 隧道）
    private func rebuildChips() {
        let focus=window?.firstResponder as? NSView
        let focusedID=focus?.isDescendant(of: chipsRow) == true ? focus?.accessibilityIdentifier() : nil
        chipsRow.subviews.forEach { $0.removeFromSuperview() }
        let groups = Vault.shared.vault.flatMap { HostGroups.names(in: $0) } ?? []
        chipIds = [.all] + groups.map { .group($0) } + [.tunnel]
        let titles = [L("全部")] + groups + [L("SSH 隧道")]
        for (i, t) in titles.enumerated() {
            mkChip(t, idx: i, on: chipFilter == chipIds[i])
        }
        layoutGroupSection()
        if let focusedID,let replacement=chipsRow.subviews.first(where: {$0.accessibilityIdentifier()==focusedID}) { window?.makeFirstResponder(replacement) }
    }
    private func mkChip(_ t: String, idx: Int, on: Bool) {
        let b = HostGroupChip(title: t, target: self,
                         action: #selector(chipHit(_:)))
        b.tag = idx
        b.setHostDrop(valid: chipIds[idx] != .tunnel, dragging: false, hot: false, selected: on)
        b.setAccessibilityIdentifier("chip-\(t)")
        b.lineBreakMode = .byTruncatingTail
        b.toolTip = t
        chipsRow.addSubview(b)
    }
    @objc private func chipHit(_ s: NSButton) {
        guard chipIds.indices.contains(s.tag) else { return }
        chipFilter = chipIds[s.tag]
        refilter()
    }
    @objc private func clearFilters() {
        query = ""; search.stringValue = ""
        chipFilter = .all
        refilter()
    }

    // MARK: actions
    func controlTextDidChange(_ n: Notification) {
        query = search.stringValue; refilter()
    }
    @objc private func openPalette() {
        (window as? MainWindow)?.openPalette()
    }
    @objc private func connectSel() {
        // Return and Connect share one resolver; a nonempty query must never
        // fall back to a stale drawer/row selection.
        guard let intent = HostConnectIntent.resolve(search.stringValue,
                    hosts: store.hosts, visible: filtered, selectedID: selHost()?.id) else {
            OperationFeedback.info(L("格式：user@host[:port]、ssh user@host -p 端口、rdp://host 或 vnc://host"), in: self)
            return
        }
        switch intent {
        case .saved(let id):
            guard let host = store.hosts.first(where: { $0.id == id }), let onConnect else { return }
            query = ""; search.stringValue = ""; refilter()
            onConnect(host)
        case .quick(let target):
            guard let onQuick else { return }
            query = ""; search.stringValue = ""; refilter()
            onQuick(target)
        case .desktop(let target):
            guard let onDesktopQuick else { return }
            query = ""; search.stringValue = ""; refilter()
            onDesktopQuick(target)
        }
    }
    @objc private func serialInfo() {
        (window as? MainWindow)?.showSerialForm()
    }
    @objc private func modeHit(_ s: NSButton) { devMode(list: s.tag == 1) }
    func devMode(list: Bool) {
        cancelHostInteraction()
        cardMode = !list
        refreshModeBtns()
        gridScroll.isHidden = !cardMode || filtered.isEmpty
        listSurface.isHidden = cardMode || filtered.isEmpty
        needsLayout=true
        if !list { sizeGrid() } else { sizeColumns() }
        refreshHostSelection()
    }
    private func refreshModeBtns() {
        for (index,button) in modeBtns.enumerated() { button.selected=(index==0)==cardMode }
    }
    @objc private func rowClick() {
        let row=table.clickedRow
        guard filtered.indices.contains(row),drawerHost?.id != filtered[row].id else { return }
        hostGesture.click(filtered[row].id,count:1)
    }
    func tableViewSelectionDidChange(_ n: Notification) {
        let r = table.selectedRow
        if r >= 0, r < filtered.count,NSApp.currentEvent?.type == .keyDown { hostGesture.click(filtered[r].id,count:1) }
    }
    func collectionView(_ c: NSCollectionView,
                        didSelectItemsAt idx: Set<IndexPath>) {
        guard let i = idx.first, i.item < filtered.count else { return }
        hostGesture.click(filtered[i.item].id,count:1)
    }
    @objc private func doubleClick() {
        let r = table.clickedRow
        guard r >= 0, r < filtered.count else { return }
        connectBrowserHost(filtered[r])
    }
    @objc private func gridDbl(_ g: NSClickGestureRecognizer) {
        let p = g.location(in: grid)
        guard let ip = grid.indexPathForItem(at: p),
              ip.item < filtered.count else { return }
        onConnect?(filtered[ip.item])
    }
    @objc private func newHost() { editHost(nil) }

    // MARK: 上下文菜单
    private func ctxMenu(for hostID: String) -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: L("连接"), action: #selector(ctxConnect), keyEquivalent: "")
        m.addItem(withTitle: "SFTP", action: #selector(ctxSftp),
                  keyEquivalent: "")
        m.addItem(withTitle: L("编辑"), action: #selector(ctxEdit), keyEquivalent: "")
        m.addItem(withTitle: L("复制"), action: #selector(ctxDup), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: L("删除"), action: #selector(ctxDeleteMenu), keyEquivalent: "")
        m.addItem(withTitle: L("详情"), action: #selector(ctxInfo), keyEquivalent: "")
        m.items.forEach { $0.target = self; $0.representedObject = hostID }
        return m
    }
    private func contextHost(_ item: NSMenuItem) -> HostRec? {
        guard window != nil, !table.isHiddenOrHasHiddenAncestor,
              let id = item.representedObject as? String else { return nil }
        return filtered.first { $0.id == id }
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(ctxConnect), #selector(ctxSftp), #selector(ctxEdit),
             #selector(ctxInfo), #selector(ctxDup), #selector(ctxDeleteMenu):
            return contextHost(item) != nil
        default: return true
        }
    }
    private func selHost() -> HostRec? {
        if let h = drawerHost { return h }
        if cardMode {
            guard let i = grid.selectionIndexes.first,
                  i < filtered.count else { return nil }
            return filtered[i]
        }
        let r = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard r >= 0, r < filtered.count else { return nil }
        return filtered[r]
    }
    @objc private func ctxConnect(_ item: NSMenuItem) { contextHost(item).map { onConnect?($0) } }
    @objc private func ctxSftp(_ item: NSMenuItem) { contextHost(item).map { onSftp?($0.id) } }
    @objc private func ctxEdit(_ item: NSMenuItem) { contextHost(item).map { editHost($0) } }
    @objc private func ctxInfo(_ item: NSMenuItem) { contextHost(item).map { showDrawer($0) } }
    @objc private func ctxDup(_ item: NSMenuItem) {
        guard let h = contextHost(item) else { return }
        duplicateHost(h)
    }
    private func duplicateHost(_ host: HostRec) {
        var copy = host
        copy.id = ""; copy.name = String(format: L("%@ (副本)"), host.label)
        guard store.apply(copy) != nil else {
            OperationFeedback.info(L("复制主机失败"), in: self, kind: .err); return
        }
        closeDrawer()
        reload()
        OperationFeedback.info(String(format: L("已复制为「%@」，可继续编辑"), copy.name), in: self)
    }
    @objc private func ctxDel() {
        guard let h = selHost() else { return }
        deleteHost(h)
    }
    @objc private func ctxDeleteMenu(_ item: NSMenuItem) {
        guard let h = contextHost(item) else { return }
        deleteHost(h)
    }
    private func closeSessions(forHost id: String) {
        let windows = (NSApp.delegate as? App)?.mainWindows
            ?? [window as? MainWindow].compactMap { $0 }
        for main in windows { main.closeSessions(forHost: id) }
    }
    private func deleteHost(_ h: HostRec) {
        let a = NSAlert()
        a.messageText = L("删除主机")
        a.informativeText = String(format: L("确定删除 %@？启用主机同步时，删除会同步到其他设备。关联会话将关闭；9 秒内可撤销数据，已关闭的会话不会重新打开。"), h.label)
        a.alertStyle = .warning
        a.addButton(withTitle: L("删除")); a.addButton(withTitle: L("取消"))
        if #available(macOS 11.0, *) { a.buttons[0].hasDestructiveAction = true }
        DialogRegistry.shared.present(alert: a, kind: "host-del", in: window,
                                      waitForDismissal: true) { [weak self] ok in
            guard ok, let self else { return }
            DeletionFeedback.delete(id: h.id, type: "host", title: h.label, from: self,
                onDeleted: {
                    self.closeDrawer()
                    self.closeSessions(forHost: h.id)
                }, didChange: { [weak self] in self?.reload() })
        }
    }

    // MARK: 导入导出
    @objc private func importMenu(_ s: NSButton) {
        let m = NSMenu()
        m.addItem(withTitle: L("从 ~/.ssh/config 导入…"),
                  action: #selector(importSSHMenu), keyEquivalent: "")
        m.addItem(withTitle: L("新建分组…"),
                  action: #selector(newGroup), keyEquivalent: "")
        m.addItem(withTitle: L("导入 JSON…"),
                  action: #selector(importJSONMenu), keyEquivalent: "")
        m.addItem(withTitle: L("导出 JSON…"),
                  action: #selector(exportJSONMenu), keyEquivalent: "")
        m.items.forEach { $0.target = self }
        m.popUp(positioning: nil,
                at: NSPoint(x: 0, y: s.bounds.height + 4), in: s)
    }
    @objc private func importSSHMenu() { importSSHConfig() }
    @objc private func importJSONMenu() { importJSON() }
    @objc private func exportJSONMenu() { exportJSON() }
    @objc private func newGroup() {
        let modal = HModal(title: L("新建分组"), width: 420)
        let group = VFlippedStack()
        group.orientation = .vertical; group.alignment = .leading; group.spacing = 5
        let label = makeFormLabel(L("分组名称"))
        let input = NSTextField()
        input.setAccessibilityIdentifier("group-name")
        input.setAccessibilityLabel(L("分组名称"))
        let field = formField(input)
        for view in [label, field] {
            view.translatesAutoresizingMaskIntoConstraints = false
            group.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
        }
        modal.addBody(group)
        modal.addFootBtn(L("取消"), accept: false, id: "group-cancel")
        let save = modal.addFootBtn(L("确定"), style: .primary, accept: true, id: "group-save")
        input.cell?.sendsActionOnEndEditing = false
        input.target = save
        input.action = #selector(NSButton.performClick(_:))
        modal.present(kind: "host-group", in: window) { [weak self] accepted in
            guard accepted, let self, let vault = Vault.shared.vault else { return }
            switch HostGroups.create(input.stringValue, in: vault) {
            case .created(let name), .existing(let name):
                self.reload()
                self.groupToast(String(format: L("分组「%@」可在主机编辑中选用"), name))
            case .empty: break
            case .failed: self.errAlert(L("创建分组失败"))
            }
        }
    }
    private func groupToast(_ text: String) {
        OperationFeedback.info(text, in: self)
    }

    func importSSHConfig(path: String? = nil) {
        VaultFileActions.importFile(.sshConfig, from: self, path: path) { [weak self] in self?.reload() }
    }
    func importJSON(path: String? = nil) {
        VaultFileActions.importFile(.hosts, from: self, path: path) { [weak self] in self?.reload() }
    }
    func exportJSON(path: String? = nil) {
        VaultFileActions.export(.hosts, from: self, path: path)
    }
    private func errAlert(_ t: String) {
        let a = NSAlert(); a.messageText = t
        a.addButton(withTitle: L("确定"))
        if let w = window { a.beginSheetModal(for: w) { _ in } }
    }

    // MARK: table（列表模式）
    func numberOfRows(in t: NSTableView) -> Int { filtered.count }
    func tableView(_ t: NSTableView,rowViewForRow row: Int) -> NSTableRowView? {
        let view=HostRowView();view.hasBottomSeparator=row<filtered.count-1
        view.multiSelected = selectedHostIDs.contains(filtered[row].id)
        view.setAccessibilityIdentifier("host-row-"+filtered[row].id)
        return view
    }
    func tableView(_ t: NSTableView,viewFor column: NSTableColumn?,row: Int) -> NSView? {
        guard filtered.indices.contains(row),let column else { return nil }
        let host=filtered[row]
        let reused = t.makeView(withIdentifier: column.identifier, owner: self)
        lazy var cell = reused as? HostListCell ?? HostListCell(column: column.identifier)
        switch column.identifier.rawValue {
        case "name": cell.configure(host.label, host: host)
        case "user": cell.configure(host.user.isEmpty ? "—" : host.user, dim: host.user.isEmpty)
        case "port": cell.configure(host.port > 0 ? String(host.port) : "—")
        case "proto": cell.configure(host.proto.uppercased())
        case "group":
            let text = ([host.group].filter { !$0.isEmpty } + host.tags).joined(separator:" · ")
            cell.configure(text.isEmpty ? "—" : text, dim: text.isEmpty)
        default:
            let actions = reused as? HostListActions ?? HostListActions(rowHeight: t.rowHeight)
            actions.identifier = column.identifier
            actions.connect.onTap = { [weak self] in self?.connectBrowserHost(host) }
            actions.edit.onTap = { [weak self] in self?.editHost(host) }
            actions.trash.onTap = { [weak self] in self?.deleteHost(host) }
            actions.edit.setAccessibilityIdentifier("host-edit-"+host.id)
            actions.trash.setAccessibilityIdentifier("host-trash-"+host.id)
            return actions
        }
        return cell
    }

    // MARK: collection（卡片网格）
    func collectionView(_ c: NSCollectionView,
                        numberOfItemsInSection s: Int) -> Int {
        filtered.count
    }
    func collectionView(_ c: NSCollectionView, itemForRepresentedObjectAt
                        p: IndexPath) -> NSCollectionViewItem {
        let it = c.makeItem(withIdentifier: .init("card"), for: p)
        if let ci = it as? HostCardItem {
            ci.host = filtered[p.item]
            (ci.view as? HostCard)?.selected = selectedHostIDs.contains(filtered[p.item].id)
            ci.onGo = { [weak self] h in self?.connectBrowserHost(h) }
            (ci.view as? HostCard)?.onOpen = { [weak self] host in
                guard let self else { return }
                self.hostGesture.click(host.id,count:1)
            }
        }
        return it
    }

    func collectionView(_ collectionView:NSCollectionView,willDisplay item:NSCollectionViewItem,forRepresentedObjectAt indexPath:IndexPath) {
        guard filtered.indices.contains(indexPath.item), let card = item.view as? HostCard else { return }
        card.selected = selectedHostIDs.contains(filtered[indexPath.item].id)
        card.contextActive = contextActiveID == filtered[indexPath.item].id
    }

    // MARK: 详情抽屉（400px / max92%，顶栏下方内容区）
    private func showDrawer(_ h: HostRec) {
        closeDrawer()
        guard let cv = window?.contentView else { return }
        if let window { drawerFocus = FocusBookmark(window: window) }
        drawerHost = h
        let d = HostDrawer(host: h, store: store,
                           frame: NSRect(x: 0, y: 0, width: 400, height: cv.bounds.height))
        let container = (window as? MainWindow)?.content ?? cv
        // Modal80 must cover root menus/notifications while leaving the
        // titlebar exposed. A page-content child cannot outrank root overlays.
        let overlay = HostDrawerOverlay(drawer: d, frame: cv.convert(container.bounds,from:container))
        overlay.onClose = { [weak self] in self?.closeDrawer() }
        d.onClose = { [weak self] in self?.closeDrawer() }
        d.onConnect = { [weak self] hh in
            self?.closeDrawer(); self?.onConnect?(hh)
        }
        d.onEdit = { [weak self] hh in self?.closeDrawer(); self?.editHost(hh) }
        d.onDup = { [weak self] hh in
            guard let self else { return }
            self.duplicateHost(hh)
        }
        d.onSftp = { [weak self] hh in self?.closeDrawer();self?.onSftp?(hh.id) }
        d.onDel = { [weak self] hh in
            guard let self else { return }
            self.drawerHost = hh
            self.ctxDel()
        }
        WindowOverlay.attach(overlay,to:cv,order:.modal)
        scrim = overlay
        drawer = d
        overlay.startEntrance()
    }
    @objc func closeDrawer() {
        cancelHostInteraction()
        let owner = drawer?.window
        drawer?.stopEntrance()
        scrim?.removeFromSuperview(); scrim = nil
        drawer?.removeFromSuperview(); drawer = nil
        drawerHost = nil
        if let owner { _ = drawerFocus?.restore(in: owner, within: self) }
        drawerFocus = nil
    }
    override func removeFromSuperview() {
        closeDrawer()
        super.removeFromSuperview()
    }

    // MARK: 新建/编辑表单
    func editHost(_ h: HostRec?) {
        guard let root = window else { return }
        let w = DialogRegistry.sheetParent(for: root)
        let sheet = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: ModalLayout.width, height: 640),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        sheet.isOpaque = false
        sheet.backgroundColor = .clear
        sheet.hasShadow = true
        sheet.isReleasedWhenClosed = false
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: ModalLayout.width, height: 640),
                            title: h == nil ? L("新建主机") : L("编辑主机"))
        if let h { form.fill(h) }
        form.onSave = { [weak self, weak form] rec, pw in
            guard let self else { return }
            let persistence = QuickSSHHostStore()
            if case .failure(let reason) = persistence.save(rec,password:pw) {
                if let id = persistence.savedID { var saved = rec; saved.id = id; form?.fill(saved); self.reload() }
                form?.restorePasswordForRetry(pw)
                let message = reason == .host ? L("保存主机失败，请重试") : rec.auth == "ask" ? L("主机字段已保存，但旧密码未能清除，请重试") : L("主机字段已保存，但密码未保存，请重新输入后重试")
                OperationFeedback.info(message,in:self,kind:.err); return
            }
            self.reload()
            w.endSheet(sheet)
            OperationFeedback.info(rec.id.isEmpty ? L("主机已创建") : L("主机已更新"), in: self)
        }
        form.onCancel = { w.endSheet(sheet) }
        sheet.contentView = form
        sheet.initialFirstResponder = form.initialField
        form.onContentResize = { [weak sheet] in
            DispatchQueue.main.async { [weak sheet] in sheet?.refit() }
        }
        sheet.fitToParent(w) { [weak form] width in form?.preferredHeight(width: width) ?? 640 }
        sheet.present(in:w)
    }
}

// MARK: - 主机卡片

/// 命中穿透的装饰视图：点击落到父卡片上。
final class PassView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 主机卡片（NSCollectionViewItem，复用）。
final class HostCardItem: NSCollectionViewItem {
    var host: HostRec? {
        didSet { (view as? HostCard)?.host = host }
    }
    var onGo: ((HostRec) -> Void)? {
        didSet { (view as? HostCard)?.onGo = onGo }
    }
    override func loadView() { view = HostCard() }
    override var isSelected: Bool {
        didSet { (view as? HostCard)?.selected = isSelected }
    }
}

/// prototype .host-card：38px os-ico + 名称(内联 tag) + 副行 + card-go。
final class HostCard: ScopedToolTipView {
    var selected = false { didSet {
        guard selected != oldValue else { return }
        selectionBadge.isHidden = false
        let layer = selectionBadge.layer, start = layer?.presentation()?.opacity ?? (oldValue ? 1 : 0)
        selectionBadge.alphaValue = selected ? 1 : 0
        if window?.isVisible == true, !ViewEntrance.reduceMotion, let layer {
            let fade = CABasicAnimation(keyPath:"opacity"); fade.fromValue = start; fade.toValue = selected ? 1 : 0; fade.duration = 0.14
            let scale = CABasicAnimation(keyPath:"transform.scale"); scale.fromValue = oldValue ? 1 : 0.6; scale.toValue = selected ? 1 : 0.6; scale.duration = 0.18
            scale.timingFunction = CAMediaTimingFunction(controlPoints:0.34,1.5,0.64,1)
            ViewEntrance.add(fade,to:layer,key:"host-selection-opacity",owner:selectionBadge)
            ViewEntrance.add(scale,to:layer,key:"host-selection-scale",owner:selectionBadge)
        }
        updateStyle()
    } }
    var contextActive = false { didSet { updateStyle() } }
    private let selectionBadge = HostSelectionBadge()
    var host: HostRec? { didSet { fill() } }
    var onGo: ((HostRec) -> Void)?
    var onOpen: ((HostRec) -> Void)?
    private let tile = PassView()
    private let tileImg = NSImageView()
    private let colorDot = HostColorDot()
    private let nameL = InheritingTextField(labelWithString: "")
    private let subL = NSTextField(labelWithString: "")
    private var tags: [NSTextField] = []
    private let go = ScopedToolTipButton()
    private var hovered = false
    private var goHover = false
    private(set) var hostDragging = false
    private let dragOutline = CAShapeLayer()
    private let selectionRing = CAShapeLayer()

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.hbBg = "card"
        selectionBadge.setAccessibilityElement(false); selectionBadge.wantsLayer = true; selectionBadge.layer?.hbBg = "blue"
        selectionBadge.layer?.cornerRadius = 9.5; selectionBadge.layer?.borderWidth = 2; selectionBadge.layer?.hbBorder = "content"
        selectionBadge.isHidden = true; addSubview(selectionBadge)
        dragOutline.fillColor = nil; dragOutline.lineWidth = 1.5
        dragOutline.name = "host-drag-outline"
        dragOutline.lineDashPattern = [5,3]; dragOutline.isHidden = true
        layer?.addSublayer(dragOutline)
        selectionRing.fillColor = nil; selectionRing.isHidden = true; layer?.addSublayer(selectionRing)
        layer?.shadowColor = Theme.RGBA(0x19233c).color.cgColor
        updateStyle()
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 10
        tileImg.frame = NSRect(x: 9, y: 9, width: 20, height: 20)
        tile.addSubview(tileImg)
        colorDot.frame = NSRect(x:30,y:30,width:8,height:8); tile.addSubview(colorDot)
        addSubview(tile)
        nameL.font = .systemFont(ofSize: 13.5, weight: .semibold)
        nameL.hbText = "inherit"
        nameL.lineBreakMode = .byTruncatingTail
        addSubview(nameL)
        subL.font = .systemFont(ofSize: 12)
        subL.hbText = "text3"
        subL.lineBreakMode = .byTruncatingTail
        addSubview(subL)
        go.wantsLayer = true
        go.layer?.cornerRadius = 8
        go.bezelStyle = .shadowlessSquare
        go.isBordered = false
        go.imagePosition = .imageOnly
        go.target = self
        go.action = #selector(connectHost)
        go.setAccessibilityElement(true)
        go.setAccessibilityRole(.button)
        go.toolTip = L("连接")
        go.setAccessibilityLabel(L("连接"))
        go.isEnabled = false
        addSubview(go)
        // Retained collection items must resolve both the layer and template
        // image again when the skin changes, even without another mouse event.
        go.layer?.hbBgResolver = { [weak self] in
            self?.updateGo()
            return self?.go.layer?.backgroundColor
        }
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved,
                                   .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
        layoutCard()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutCard()
    }
    private func layoutCard() {
        let w = bounds.width
        selectionBadge.frame = NSRect(x:w-13,y:-6,width:19,height:19)
        // CSS padding is inside the 1pt border: 15 + 1 horizontally,
        // 13 + 1 vertically in the standard 66pt card.
        tile.frame = NSRect(x: 16, y: bounds.midY - 19, width: 38, height: 38)
        go.frame = NSRect(x: w - 46, y: bounds.midY - 15, width: 30, height: 30)
        let textX = tile.frame.maxX + 12
        let textW = max(0, go.frame.minX - 12 - textX)
        nameL.frame = NSRect(x: textX, y: bounds.midY - 18, width: textW, height: 18)
        subL.frame = NSRect(x: textX, y: bounds.midY + 2, width: textW, height: 16)
        layoutTags()
        vUpdateSurfaceShadow(self,radius: 10)
    }
    private func layoutTags() {
        var total: CGFloat = 0
        for tag in tags {
            let remaining = subL.frame.width*0.55-total-7
            tag.isHidden = remaining < 24
            if !tag.isHidden {
                tag.frame.size.width = min(tag.intrinsicContentSize.width,remaining)
                total += tag.frame.width+7
            }
        }
        nameL.frame.size.width=max(0,subL.frame.width-total)
        let measured=(nameL.stringValue as NSString).size(withAttributes: [.font:nameL.font!]).width
        var x=nameL.frame.minX+min(ceil(measured),nameL.frame.width)+7
        for tag in tags where !tag.isHidden {
            tag.frame.origin=NSPoint(x: x,y: nameL.frame.midY-tag.frame.height/2)
            x+=tag.frame.width+7
        }
    }
    override func mouseEntered(with e: NSEvent) {
        hovered = true; updateStyle()
        mouseMoved(with: e)
    }
    override func mouseExited(with e: NSEvent) {
        hovered = false; updateStyle()
        if goHover { goHover = false; updateGo() }
    }
    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let g = go.isEnabled && go.frame.contains(p)
        if g != goHover { goHover = g; updateGo() }
    }
    override func viewDidHide() {
        super.viewDidHide()
        clearHover()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { clearHover() }
    }
    private func clearHover() {
        hovered = false; goHover = false
        updateStyle(); updateGo()
    }
    func isQuickConnect(_ point:NSPoint) -> Bool { go.frame.contains(convert(point,from:nil)) }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if go.frame.contains(p), let h = host {
            onGo?(h); return
        }
        guard let host else { return }
        if e.clickCount>1 { onGo?(host) } else { onOpen?(host) }
    }
    private func updateStyle() {
        let hot=hovered
        layer?.hbBgResolver = { [weak self] in
            self?.dragOutline.strokeColor = Theme.c("accent-border").color.cgColor
            if self?.selected == true {
                let a = Theme.blue, b = Theme.c("card")
                return Theme.RGBA(r:a.r*0.06+b.r*0.94,g:a.g*0.06+b.g*0.94,b:a.b*0.06+b.b*0.94).color.cgColor
            }
            return Theme.c(self?.hostDragging == true ? "accentSoft" : "card").color.cgColor
        }
        layer?.hbBorderResolver={ [weak self] in (self?.selected == true || self?.contextActive == true ? Theme.blue : self?.hostDragging == true ? Theme.RGBA(0,0) : self?.hovered == true ? Theme.cardHover : Theme.c("cardBorder")).color.cgColor }
        vApplySurfaceShadow(self, hovered: hot || contextActive)
        selectionRing.isHidden = !selected && !contextActive
        selectionRing.strokeColor = Theme.c("accent-ring").color.cgColor
        selectionRing.lineWidth = contextActive ? 2.5 : 2
        selectionRing.frame = bounds
        selectionRing.path = CGPath(roundedRect:bounds.insetBy(dx:-1,dy:-1),cornerWidth:11,cornerHeight:11,transform:nil)
        if #available(macOS 14,*) { clipsToBounds=false }
        layer?.masksToBounds=false
        vUpdateSurfaceShadow(self,radius: 10)
    }
    func setHostDragging(_ value:Bool) {
        guard hostDragging != value else { return }
        hostDragging = value; alphaValue = 1
        subviews.forEach { $0.alphaValue = value ? 0.28 : 1 }
        selectionBadge.isHidden = !selected
        dragOutline.isHidden = !value
        dragOutline.frame = bounds
        dragOutline.path = CGPath(roundedRect:bounds.insetBy(dx:0.75,dy:0.75),cornerWidth:9.25,cornerHeight:9.25,transform:nil)
        updateStyle()
        // The browser's monitor consumes the original mouse event before the
        // global tactile observer. Keep the source's :active feedback explicit.
        TactileFeedback.forView(self)?.update(hovered:hovered,pressed:value)
    }
    override func layout() {
        super.layout()
        layer?.masksToBounds=false
        vUpdateSurfaceShadow(self,radius: 10)
    }
    private func updateGo() {
        let hot = goHover && go.isEnabled
        go.layer?.backgroundColor =
            (hot ? Theme.blue : Theme.chip).color.cgColor
        go.image = hbIcon("plug", size: 13,
                          tint: Theme.dyn(hot ? "onAccent" : "text3"))
    }
    @objc private func connectHost() {
        if let host { onGo?(host) }
    }
    private func fill() {
        go.isEnabled = host != nil
        if host == nil { goHover = false }
        updateGo()
        guard let h = host else { toolTip = nil;return }
        setAccessibilityIdentifier("host-card-\(h.id)")
        go.setAccessibilityIdentifier("host-connect-\(h.id)")
        go.setAccessibilityLabel(String(format: L("连接到 %@"), h.label))
        let t = osTile(h.os)
        tile.layer?.backgroundColor = t.bg.color.cgColor
        colorDot.apply(h.color)
        tileImg.image = hbIcon(t.icon, size: 20, tint: .white)
        toolTip=L("单击查看详情 · 双击连接")
        nameL.stringValue = h.label
        var viaName: String?
        if h.tunnel == "ssh", !h.via.isEmpty, let gateway = Vault.shared.get(h.via) {
            if !hb_obj_tombstone(gateway) {
                let name = hb_obj_get_str(gateway, "name").str
                viaName = name.isEmpty ? hb_obj_get_str(gateway, "address").str : name
            }
            hb_obj_free(gateway)
        }
        subL.stringValue = HostPresentation.subtitle(h, viaName: viaName)
        subL.setAccessibilityIdentifier("host-subtitle-" + h.id)
        tags.forEach { $0.removeFromSuperview() }
        tags = []
        for text in ([h.group].filter { !$0.isEmpty } + h.tags) {
            let tag = hbTagLabel(text); addSubview(tag); tags.append(tag)
        }
        if !h.via.isEmpty || h.tunnel == "ssh" {
            let tg = hbTagLabel(L("SSH 隧道"), green: true)
            addSubview(tg); tags.append(tg)
        }
        if h.proto == "local" {
            let tg = hbTagLabel(L("本地"))
            addSubview(tg); tags.append(tg)
        }
        toolTip = ([L("单击查看详情 · 双击连接")] + tags.map(\.stringValue)).joined(separator:" · ")
        layoutCard()
    }
}

// MARK: - Stable host selections and batch actions
extension HostsPage {
    @discardableResult func clearHostSelection() -> Bool {
        guard !selectedHostIDs.isEmpty else { return false }
        setHostSelection([]); return true
    }
    @discardableResult func selectAllHosts() -> Bool {
        guard !isHiddenOrHasHiddenAncestor, window != nil, !isDrawerOpen,
              !(window?.firstResponder is NSTextView), window?.attachedSheet == nil else { return false }
        hostGesture.cancel(); setHostSelection(filtered.map(\.id)); return true
    }
    func setHostSelection(_ ids: [String]) {
        var seen = Set<String>()
        selectedHostIDs = ids.filter { id in filtered.contains { $0.id == id } && seen.insert(id).inserted }
        refreshHostSelection()
    }
    private func toggleHostSelection(_ id: String) {
        var ids = selectedHostIDs
        if let index = ids.firstIndex(of:id) { ids.remove(at:index) } else { ids.append(id) }
        setHostSelection(ids)
    }
    private func refreshHostSelection() {
        for (id,view) in browserViews() {
            if let card = view as? HostCard { card.selected = selectedHostIDs.contains(id); card.contextActive = contextActiveID == id }
            if let row = view as? HostRowView { row.multiSelected = selectedHostIDs.contains(id); row.contextActive = contextActiveID == id }
        }
        refreshBatchBar()
    }
    private var browserViewport: NSRect {
        let clip = (cardMode ? gridScroll : listScroll).contentView
        return convert(clip.bounds,from:clip)
    }
    private func cancelMarquee() {
        if marqueeStarted { NSCursor.pop() }
        marqueeOrigin = nil; marqueeStarted = false; marqueeView?.removeFromSuperview(); marqueeView = nil
    }
    private func interceptHostEvent(_ event: NSEvent) -> Bool {
        guard !isHiddenOrHasHiddenAncestor, window != nil else { cancelMarquee(); return false }
        if event.type == .keyDown {
            guard !isDrawerOpen, window?.attachedSheet == nil, !(window?.firstResponder is NSTextView),
                  VMenu.isOpen(in:window!) == false else { return false }
            if event.keyCode == 0, [.command,.control].contains(event.modifierFlags.intersection([.command,.control,.option])) { return selectAllHosts() }
            if event.keyCode == 53 { cancelMarquee(); return clearHostSelection() }
            return false
        }
        let point = convert(event.locationInWindow,from:nil)
        if event.type == .rightMouseDown {
            hostGesture.cancel(); cancelMarquee()
            guard browserHit(at:event.locationInWindow) != nil, let index = browserIndex(at:event.locationInWindow), !isDrawerOpen else { return false }
            showHostContext(filtered[index].id,at:point); return true
        }
        if event.type == .leftMouseDown {
            guard !isDrawerOpen, browserViewport.contains(point), browserIndex(at:event.locationInWindow) == nil,
                  let hit = browserHit(at:event.locationInWindow), !(hit is NSControl), !(hit is NSScroller) else { return false }
            hostGesture.cancel(); marqueeBounds = browserViewport; marqueeOrigin = point; marqueeStarted = false
            marqueeUnion = !event.modifierFlags.intersection([.command,.control,.shift]).isEmpty
            marqueeBase = selectedHostIDs; return true
        }
        guard let origin = marqueeOrigin else { return false }
        if event.type == .leftMouseDragged {
            let viewport = marqueeBounds
            let end = NSPoint(x:max(viewport.minX,min(viewport.maxX,point.x)),y:max(viewport.minY,min(viewport.maxY,point.y)))
            guard marqueeStarted || hypot(end.x-origin.x,end.y-origin.y) >= 5 else { return true }
            if !marqueeStarted { VMenu.close(); NSCursor.crosshair.push() }
            marqueeStarted = true
            let rect = NSRect(x:min(origin.x,end.x),y:min(origin.y,end.y),width:abs(end.x-origin.x),height:abs(end.y-origin.y)).intersection(viewport)
            if marqueeView == nil {
                let box = PassView(); box.wantsLayer = true; box.layer?.cornerRadius = 6
                box.layer?.hbBg = "accentSoft"; box.layer?.hbBorder = "blue"; box.layer?.borderWidth = 1.5
                box.setAccessibilityIdentifier("hosts-marquee"); addSubview(box); marqueeView = box
            }
            marqueeView?.frame = rect
            let hits = browserViews().filter { _,view in
                let box = convert(view.bounds,from:view)
                return box.minX < rect.maxX && box.maxX > rect.minX && box.minY < rect.maxY && box.maxY > rect.minY && rect.width > 0 && rect.height > 0
            }.map(\.0)
            let ordered = filtered.map(\.id).filter { hits.contains($0) }
            setHostSelection((marqueeUnion ? marqueeBase : []) + ordered); return true
        }
        if event.type == .leftMouseUp {
            if !marqueeStarted && !marqueeUnion { setHostSelection([]) }
            cancelMarquee(); return true
        }
        return false
    }
    private func batchHosts(_ ids: [String]) -> [HostRec] { ids.compactMap { id in store.hosts.first { $0.id == id } } }
    func hostContextEntries(for id:String) -> [VMenuEntry] {
        guard filtered.contains(where: { $0.id == id }) else { return [] }
        let batch = selectedHostIDs.count > 1 && selectedHostIDs.contains(id)
        let ids = batch ? selectedHostIDs : [id]
        let valid = { [weak self] in
            guard let self, self.window != nil, !self.isHiddenOrHasHiddenAncestor else { return false }
            return ids.allSatisfy { id in self.filtered.contains { $0.id == id } }
        }
        if !batch {
            setHostSelection([])
            return [VMenuEntry(L("快速连接"),icon:"plug",shortcut:"↵",validate:valid) { [weak self] in self?.batchConnect(ids) },
                VMenuEntry(L("编辑主机"),icon:"edit",shortcut:"E",validate:valid) { [weak self] in guard let self,let host = self.batchHosts(ids).first else { return }; self.editHost(host) },
                VMenuEntry(L("复制主机"),icon:"copy",validate:valid) { [weak self] in self?.batchDuplicate(ids) },.separator,
                VMenuEntry(L("移除主机"),red:true,icon:"trash",validate:valid) { [weak self] in self?.batchRemove(ids) }]
        }
        let eligible = batchHosts(ids).filter { $0.proto == "local" || $0.proto.isEmpty || $0.proto == "ssh" }.count
        var entries = [VMenuEntry(String(format:L("已选择 %d 台主机"),ids.count),header:true),
            VMenuEntry(L("批量连接"),icon:"plug",shortcut:"↵",validate:valid) { [weak self] in self?.batchConnect(ids) },
            VMenuEntry(L("在分屏中打开"),icon:"cols",validate:valid) { [weak self] in self?.batchWorkspace(ids) },
            VMenuEntry(L("移动到分组"),icon:"folder",validate:valid) { [weak self] in self?.presentBatchGroup(ids) },
            VMenuEntry(L("复制主机"),icon:"copy",validate:valid) { [weak self] in self?.batchDuplicate(ids) },.separator,
            VMenuEntry(L("移除主机"),red:true,icon:"trash",validate:valid) { [weak self] in self?.batchRemove(ids) }]
        if eligible < 2 { entries.removeAll { $0.icon == "cols" } }
        return entries
    }
    private func showHostContext(_ id:String,at point:NSPoint) {
        let batch = selectedHostIDs.count > 1 && selectedHostIDs.contains(id)
        let entries = hostContextEntries(for:id)
        var location = point
        if cardMode, let card = browserViews().first(where: { $0.0 == id })?.1 {
            let rect = convert(card.bounds,from:card)
            location = NSPoint(x:max(rect.minX+14,min(point.x-24,rect.maxX-120)),y:rect.minY+5)
        }
        VMenu.close(); contextActiveID = batch ? nil : id; refreshHostSelection()
        VMenu.show(anchor:self,entries:entries,style:.host,point:location,onClose:{ [weak self] in
            self?.contextActiveID = nil; self?.refreshHostSelection()
        })
    }
    private func refreshBatchBar() {
        let inset:CGFloat = selectedHostIDs.isEmpty ? 0 : 84
        if gridScroll.contentInsets.bottom != inset { gridScroll.contentInsets.bottom = inset }
        if listScroll.contentInsets.bottom != inset { listScroll.contentInsets.bottom = inset }
        guard !selectedHostIDs.isEmpty else { batchBar?.removeFromSuperview(); batchBar = nil; return }
        if let batchBar {
            let stack = (batchBar.subviews.compactMap { $0 as? NSScrollView }.first)?.documentView as? NSStackView
            if let info = stack?.arrangedSubviews.first as? NSStackView, let count = info.arrangedSubviews.first as? NSTextField {
                count.stringValue = String(selectedHostIDs.count)
                count.constraints.first { $0.firstAttribute == .width }?.constant = max(20,count.intrinsicContentSize.width+12)
            }
            stack?.arrangedSubviews.compactMap { $0 as? HBtn }.first { $0.accessibilityIdentifier() == "hosts-batch-workspace" }?.isHidden = !(  batchHosts(selectedHostIDs).filter { ["local","ssh",""].contains($0.proto) }.count >= 2 )
            layoutBatchBar(); return
        }
        let bar = NSVisualEffectView(); bar.material = .popover; bar.blendingMode = .withinWindow; bar.state = .active
        bar.wantsLayer = true; bar.layer?.cornerRadius = 13; bar.layer?.borderWidth = 1; bar.layer?.hbBorder = "accent-border"
        bar.setAccessibilityIdentifier("hosts-batch-bar")
        let scroll = NSScrollView(); scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true
        let stack = NSStackView(); stack.orientation = .horizontal; stack.spacing = 6; stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top:7,left:12,bottom:7,right:10)
        let count = HostBatchCountLabel(selectedHostIDs.count)
        count.widthAnchor.constraint(equalToConstant:max(20,count.intrinsicContentSize.width+12)).isActive = true
        count.heightAnchor.constraint(equalToConstant:20).isActive = true
        let caption = NSTextField(labelWithString:L("已选主机")); caption.font = .systemFont(ofSize:12.5,weight:.semibold); caption.hbText = "text"
        let info = NSStackView(views:[count,caption]); info.spacing = 6; info.alignment = .centerY
        stack.addArrangedSubview(info)
        let separator = NSView(); separator.wantsLayer = true; separator.layer?.hbBg = "line"
        NSLayoutConstraint.activate([separator.widthAnchor.constraint(equalToConstant:1),separator.heightAnchor.constraint(equalToConstant:18)])
        stack.addArrangedSubview(separator)
        func button(_ title:String,_ icon:String,_ id:String,_ action:@escaping () -> Void) {
            let b = HBtn(title,style:id == "hosts-batch-connect" ? .primary : id == "hosts-batch-remove" ? .danger : .gray,sm:true,icon:icon); b.setAccessibilityIdentifier(id); b.onTap = action
            if id == "hosts-batch-clear" { b.setAccessibilityLabel(L("取消选择")); b.toolTip = L("取消选择")+" (Esc)"; b.style = .ghost }
            b.constrainToContent(); stack.addArrangedSubview(b)
        }
        button(L("连接"),"plug","hosts-batch-connect") { [weak self] in guard let self else { return }; self.batchConnect(self.selectedHostIDs) }
        let split = HBtn(L("分屏"),style:.ghost,sm:true,icon:"cols")
        split.isHidden = batchHosts(selectedHostIDs).filter { ["local","ssh",""].contains($0.proto) }.count < 2
        split.constrainToContent(); split.setAccessibilityIdentifier("hosts-batch-workspace"); split.onTap = { [weak self] in guard let self else { return }; self.batchWorkspace(self.selectedHostIDs) }; stack.addArrangedSubview(split)
        let group = HBtn(L("分组"),style:.ghost,sm:true,icon:"folder"); group.constrainToContent(); group.setAccessibilityIdentifier("hosts-batch-group")
        group.onTap = { [weak self,weak group] in guard let self,let group else { return }; self.showBatchGroups(anchor:group) }; stack.addArrangedSubview(group)
        button(L("复制"),"copy","hosts-batch-duplicate") { [weak self] in guard let self else { return }; self.batchDuplicate(self.selectedHostIDs) }
        button(L("移除"),"trash","hosts-batch-remove") { [weak self] in guard let self else { return }; self.batchRemove(self.selectedHostIDs) }
        button("","x","hosts-batch-clear") { [weak self] in _ = self?.clearHostSelection() }
        let size = stack.fittingSize
        stack.frame = NSRect(origin:.zero,size:size); scroll.documentView = stack
        let tint = PassView(); tint.wantsLayer = true; tint.layer?.cornerRadius = 13
        tint.layer?.hbBgResolver = { Theme.c("card").withAlpha(0.96).color.cgColor }
        tint.autoresizingMask = [.width,.height]; bar.addSubview(tint)
        bar.addSubview(scroll); batchBar = bar; addSubview(bar)
        bar.frame = NSRect(x:max(14,(bounds.width-min(size.width,bounds.width-28))/2),y:16,width:max(1,min(size.width,bounds.width-28)),height:size.height)
        tint.frame = bar.bounds
        scroll.frame = bar.bounds; scroll.autoresizingMask = [.width,.height]
        ViewEntrance.show(bar,duration:0.2,offset:8,scale:0.98,key:"hosts-batch-entry")
    }
    private func layoutBatchBar() {
        guard let bar = batchBar, let scroll = bar.subviews.compactMap({ $0 as? NSScrollView }).first,
              let stack = scroll.documentView as? NSStackView else { return }
        let size = stack.fittingSize, width = max(1,min(size.width,bounds.width-28))
        bar.frame = NSRect(x:max(14,(bounds.width-width)/2),y:16,width:width,height:size.height)
        stack.frame = NSRect(origin:.zero,size:size); scroll.frame = bar.bounds
    }
    private func batchConnect(_ ids:[String]) {
        store.reload()
        let hosts = batchHosts(ids); guard !hosts.isEmpty, let onConnect else { return }
        closeDrawer(); setHostSelection([])
        for host in hosts { onConnect(host) }
        OperationFeedback.info(String(format:L("已发起 %d 个连接请求"),hosts.count),in:self)
    }
    private func batchWorkspace(_ ids:[String]) {
        guard let window = window as? MainWindow else { return }
        store.reload()
        let hosts = Array(batchHosts(ids).filter { ["ssh","local",""].contains($0.proto) }.prefix(6))
        guard hosts.count >= 2 else { return }
        let leaves = hosts.map { host -> TermTab in
            if host.proto == "local" { let leaf = TermTab.local(rows:24,cols:80); leaf.originatingHostID = host.id; return leaf }
            return SSHTab(hostId:host.id,quickTarget:nil,window:window,title:host.label)
        }
        setHostSelection([]); window.openWorkspace(leaves:leaves,balanced:true)
    }
    private func batchDuplicate(_ ids:[String]) {
        store.reload()
        var copied: [String] = [], failures = 0
        for host in batchHosts(ids) {
            var copy = host; copy.id = ""; copy.name = String(format:L("%@ (副本)"),host.label)
            if let object = store.apply(copy) { copied.append(hb_obj_id(object).str) } else { failures += 1 }
        }
        reload(); setHostSelection(copied)
        OperationFeedback.info(String(format:L("已复制 %d 台主机，失败 %d 台"),copied.count,failures),in:self,kind:failures == 0 ? .ok : .err)
    }
    private func showBatchGroups(anchor:NSView) {
        let ids = selectedHostIDs
        let names = Vault.shared.vault.flatMap { HostGroups.names(in:$0) } ?? []
        let entries = [VMenuEntry(String(format:L("将 %d 台主机移入分组"),ids.count),header:true)] + names.map { name in VMenuEntry(name,icon:"folder") { [weak self] in self?.applyBatchGroup(ids,name:name) } }
        VMenu.show(anchor:anchor,entries:entries + [.separator,VMenuEntry(L("新建分组…"),icon:"plus") { [weak self] in self?.presentBatchNewGroup(ids) },VMenuEntry(L("移出分组"),icon:"folder") { [weak self] in self?.applyBatchGroup(ids,name:"") }],style:.host,above:true)
    }
    private func presentBatchGroup(_ ids:[String]) {
        guard batchGroupModal == nil else { return }
        let modal = HModal(title:String(format:L("移入分组（%d 台主机）"),ids.count),width:400)
        let input = NSComboBox(); input.isEditable = true; input.completes = true
        let names = Vault.shared.vault.flatMap { HostGroups.names(in:$0) } ?? []
        input.addItems(withObjectValues:names); input.stringValue = names.first ?? ""; input.placeholderString = L("留空表示移出分组"); input.setAccessibilityIdentifier("hosts-batch-group-name")
        modal.addBody(makeFormLabel(L("选择或输入分组名称")))
        modal.addBody(input); input.heightAnchor.constraint(equalToConstant:30).isActive = true
        let chips = BatchGroupChipList()
        for name in names { let chip = HBtn(name,style:.ghost,sm:true); chip.onTap = { [weak input] in input?.stringValue = name }; chips.chips.addSubview(chip) }
        chips.onResize = { [weak modal] in modal?.refitToContent() }; modal.addBody(chips)
        modal.addFootBtn(L("取消"),accept:false)
        modal.addFootBtn(L("确定"),style:.primary,onClick:{ [weak self,weak modal,weak input] in
            guard let self,let input else { return }
            if self.applyBatchGroup(ids,name:input.stringValue) { modal?.dismiss(true) }
        })
        batchGroupModal = modal
        modal.present(kind:"host-batch-group",in:window) { [weak self] _ in self?.batchGroupModal = nil }
        modal.window?.makeFirstResponder(input)
    }
    private func presentBatchNewGroup(_ ids:[String]) {
        guard batchGroupModal == nil else { return }
        let modal = HModal(title:L("新建分组"),width:420), input = NSTextField()
        input.setAccessibilityIdentifier("hosts-batch-new-group-name")
        modal.addBody(makeFormLabel(L("分组名称"))); modal.addBody(formField(input))
        modal.addFootBtn(L("取消"),accept:false)
        modal.addFootBtn(L("确定"),style:.primary,accept:true,onClick:{ [weak self,weak modal,weak input] in
            guard let self,let input else { return }
            let value = input.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
            if value.isEmpty { modal?.dismiss(false) }
            else if self.applyBatchGroup(ids,name:value) { modal?.dismiss(true) }
        })
        batchGroupModal = modal
        modal.present(kind:"host-batch-new-group",in:window) { [weak self] _ in self?.batchGroupModal = nil }
        input.selectText(nil)
    }
    @discardableResult private func applyBatchGroup(_ ids:[String],name:String) -> Bool {
        guard let vault = Vault.shared.vault else { return false }
        let name = name.trimmingCharacters(in:.whitespacesAndNewlines)
        if !name.isEmpty, HostGroups.create(name,in:vault) == .failed { OperationFeedback.info(L("创建分组失败"),in:(batchGroupModal as NSView?) ?? self,kind:.err); return false }
        store.reload()
        var failures = max(0,ids.count-batchHosts(ids).count)
        for host in batchHosts(ids) {
            guard let object = Vault.shared.get(host.id) else { failures += 1; continue }
            guard !hb_obj_tombstone(object), hb_obj_type(object).str == "host" else { failures += 1; hb_obj_free(object); continue }
            hb_obj_set_str(object,"group",name)
            if hb_vault_put(vault,object) != HB_OK { failures += 1 }
            hb_obj_free(object)
        }
        reload()
        if failures > 0 { OperationFeedback.info(String(format:L("%d 台主机分组保存失败，请重试"),failures),in:(batchGroupModal as NSView?) ?? self,kind:.err) }
        if failures == 0 { setHostSelection([]); OperationFeedback.info(String(format:L("已更新 %d 台主机的分组"),ids.count),in:self) }
        return failures == 0
    }
    private func batchRemove(_ ids:[String]) {
        let hosts = batchHosts(ids); guard !hosts.isEmpty else { return }
        let alert = NSAlert(); alert.messageText = L("移除主机")
        alert.informativeText = String(format:L("确定移除 %d 台主机？关联会话将关闭；9 秒内可撤销数据，已关闭的会话不会恢复。"),hosts.count)
        alert.addButton(withTitle:L("移除")); alert.addButton(withTitle:L("取消")); alert.buttons[0].hasDestructiveAction = true
        DialogRegistry.shared.present(alert:alert,kind:"host-batch-remove",in:window,waitForDismissal:true) { [weak self] ok in
            guard ok,let self,let vault = Vault.shared.vault,let window = self.window else { return }
            var transactions:[VaultDeletion] = [], removed:[String] = []
            for host in hosts {
                if let transaction = try? VaultDeletion(vault:vault,id:host.id,type:"host",deferUndoWindow:true) {
                    transactions.append(transaction); removed.append(host.id)
                    self.closeSessions(forHost: host.id)
                }
            }
            self.reload(); self.setHostSelection(self.selectedHostIDs.filter { !removed.contains($0) })
            guard !transactions.isEmpty else { OperationFeedback.info(L("删除失败，数据未更改"),in:self,kind:.err); return }
            let text = String(format:L("已移除 %d 台主机，失败 %d 台"),removed.count,hosts.count-removed.count)
            let toast = SftpToast(text:text,action:L("撤销"),ttl:9,onAction:{ [weak self,weak window] in
                var failures = 0
                for transaction in transactions { do { try transaction.undo() } catch { failures += 1 } }
                self?.reload()
                if failures > 0,let root = window?.contentView { OperationFeedback.info(String(format:L("%d 台主机撤销失败"),failures),in:root,kind:.err) }
            },onDismiss:{ transactions.forEach { $0.expire() } },onStart:{ deadline in transactions.forEach { $0.beginUndoWindow(endingAt:deadline) } })
            if let root = window.contentView { OperationFeedback.show(toast,from:root) }
        }
    }
}

private final class HostSelectionBadge: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect:NSRect) {
        Theme.c("onAccent").color.setStroke()
        let check = NSBezierPath(); check.lineWidth = 2.6; check.lineCapStyle = .round; check.lineJoinStyle = .round
        check.move(to:NSPoint(x:bounds.midX-4,y:bounds.midY))
        check.line(to:NSPoint(x:bounds.midX-1,y:bounds.midY+3))
        check.line(to:NSPoint(x:bounds.midX+4,y:bounds.midY-3)); check.stroke()
    }
}

private final class BatchGroupChipList: NSView {
    let chips = HostGroupChips()
    var onResize: (() -> Void)?
    override init(frame:NSRect) { super.init(frame:frame); addSubview(chips) }
    required init?(coder:NSCoder) { nil }
    override var intrinsicContentSize:NSSize { NSSize(width:NSView.noIntrinsicMetric,height:chips.height(for:bounds.width > 0 ? bounds.width : 356)) }
    override func setFrameSize(_ size:NSSize) {
        let changed = abs(size.width-frame.width) > 0.5
        super.setFrameSize(size)
        if changed { invalidateIntrinsicContentSize(); DispatchQueue.main.async { [weak self] in self?.onResize?() } }
    }
    override func layout() { super.layout(); chips.frame = bounds; chips.needsLayout = true }
}
