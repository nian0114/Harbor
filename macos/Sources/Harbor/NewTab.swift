import AppKit
import HarborKit

/// A real, empty Tab. A connection replaces this slot only after validating its
/// current target; cancelling a sheet leaves the page and its search untouched.
final class NewTab: TermTab {

    let page = NewTabPage()
    init() {
        super.init(title: "New Tab", view: page)
        iconName = "plus"
    }
}

final class NewTabPage: NSView, NSTextFieldDelegate {
    private lazy var modelRefresh = VisiblePageRefresh(owner: self) { [weak self] in self?.reload() }
    override func viewDidHide() { super.viewDidHide(); modelRefresh.suspend() }
    override func viewDidUnhide() { super.viewDidUnhide(); modelRefresh.resume() }

    let search = NSTextField()
    var onLocal: (() -> Void)?
    var onWorkspace: (() -> Void)?
    var onCollaboration: (() -> Void)?
    var onNewHost: (() -> Void)?
    var onConnect: ((HostConnectIntent) -> Void)?
    private let store: HostStore
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private let searchBox = ModalFieldBox()
    private let searchIcon = NSImageView()
    private let escape = NSView()
    private let escapeText = NSTextField(labelWithString: "esc")
    private let quickTitle = NSTextField(labelWithString: L("快速开始"))
    private let recentTitle = NSTextField(labelWithString: L("最近连接"))
    private let recents = NSView()
    private var quick: [NewTabCard] = []
    private var rows: [NewTabCard] = []
    private var empty: NewTabEmpty?
    private var observer: NSObjectProtocol?
    private(set) var visibleHosts: [HostRec] = []
    override var isFlipped: Bool { true }

    init(store: HostStore = HostStore()) {
        self.store = store
        super.init(frame: .zero)
        setAccessibilityIdentifier("new-tab-page")
        wantsLayer = true; layer?.hbBg = "content"
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.documentView = document; addSubview(scroll)
        searchBox.focusCornerRadius = 13
        searchBox.layer?.hbBg = "card"
        vApplySurfaceShadow(searchBox)
        searchBox.setAccessibilityIdentifier("new-tab-search-box")
        document.addSubview(searchBox)
        searchIcon.image = hbIcon("search", size: 20, tint: Theme.dyn("text3"))
        searchBox.addSubview(searchIcon)
        search.isBordered = false; search.drawsBackground = false; search.focusRingType = .none
        search.font = .systemFont(ofSize: 14); search.textColor = Theme.dyn("text")
        search.placeholderAttributedString = NSAttributedString(string: L("搜索主机，或输入 user@host[:port] / ssh user@host -p 端口 / rdp:// / vnc://"),
            attributes: [.font: search.font!, .foregroundColor: Theme.dyn("text3")])
        search.delegate = self; search.target = self; search.action = #selector(submit)
        search.setAccessibilityIdentifier("new-tab-search")
        searchBox.addSubview(search)
        escape.setAccessibilityIdentifier("new-tab-escape")
        escape.wantsLayer = true; escape.layer?.cornerRadius = 5
        escape.layer?.borderWidth = 1; escape.layer?.hbBorder = "line"; escape.layer?.hbBg = "subtle"
        escapeText.font = .systemFont(ofSize: 10); escapeText.textColor = Theme.dyn("text3")
        escapeText.alignment = .center; escape.addSubview(escapeText)
        searchBox.addSubview(escape)
        for label in [quickTitle, recentTitle] {
            label.font = .systemFont(ofSize: 12, weight: .bold); label.textColor = Theme.dyn("text2")
            document.addSubview(label)
        }
        let shell = URL(fileURLWithPath:ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh").lastPathComponent
        let specs = [(L("Local 终端"), String(format:L("在本机打开 %@"),shell), "terminal", "new-tab-local"),
                     ("Workspace", L("并排连接多台主机"), "cols", "new-tab-workspace"),
                     (L("多 Agent 协作"), L("自由组队原生 CLI · 泳道与替补"), "nodes", "new-tab-collaboration"),
                     (L("新建主机"), L("添加 SSH、VNC 或 RDP"), "plus", "new-tab-host")]
        for (index, spec) in specs.enumerated() {
            let button = NewTabCard(title: spec.0, subtitle: spec.1, icon: spec.2, quick: true)
            button.setAccessibilityIdentifier(spec.3)
            button.fire = { [weak self] in
                guard let self else { return }
                switch index {
                case 0: self.onLocal?()
                case 1: self.onWorkspace?()
                case 2: self.onCollaboration?()
                default: self.onNewHost?()
                }
            }
            document.addSubview(button); quick.append(button)
        }
        recents.wantsLayer = true; recents.layer?.cornerRadius = 13
        recents.layer?.borderWidth = 1; recents.layer?.hbBorder = "line"; recents.layer?.hbBg = "card"
        recents.layer?.masksToBounds = true
        recents.setAccessibilityIdentifier("new-tab-recents")
        document.addSubview(recents)
        observer = NotificationCenter.default.addObserver(forName: .hbVaultChanged, object: nil, queue: .main) { [weak self] note in
            guard let type = note.userInfo?["type"] as? String, ["host", "log", "reset"].contains(type) else { return }
            self?.modelRefresh.invalidate()
        }
        reload()
    }
    required init?(coder: NSCoder) { nil }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); modelRefresh.invalidate() }
    func reload() {
        store.reload()
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let recent = Vault.shared.vault.map { ConnectionLog.latestByHost(in: $0) } ?? [:]
        visibleHosts = store.hosts.filter { host in
            let legal = host.proto == "local" || NewTabTargets.kind(of: host, hosts: store.hosts) != nil
            return legal && (query.isEmpty || host.match(query))
        }.sorted {
            let left = recent[$0.id]?.timestamp ?? $0.lastConnected, right = recent[$1.id]?.timestamp ?? $1.lastConnected
            return left == right ? ($0.label, $0.id) < ($1.label, $1.id) : left > right
        }
        rows.forEach { $0.removeFromSuperview() }; rows = []
        empty?.removeFromSuperview(); empty = nil
        recentTitle.stringValue = query.isEmpty ? L("最近连接") : String(format: L("搜索结果 · %d"), visibleHosts.count)
        for host in visibleHosts {
            let address: String
            if host.proto == "local" {
                let shell = URL(fileURLWithPath:ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh").lastPathComponent
                address = String(format:L("本机 Shell · %@"),shell)
            } else if host.tunnel == "ssh",let via = store.hosts.first(where: { $0.id == host.via }) {
                address = host.proto.uppercased()+" · "+String(format:L("经由 %@ 隧道"),via.label)
            } else { address = (host.user.isEmpty ? "" : host.user + "@") + host.address + ":\(host.port)" }
            let row = NewTabCard(title: host.label, subtitle: address, icon: host.os.isEmpty ? host.proto : host.os, quick: false)
            row.tunnel = host.tunnel == "ssh"; row.separator = host.id != visibleHosts.last?.id
            row.setAccessibilityIdentifier("new-tab-recent-" + host.id)
            row.fire = { [weak self] in self?.connectSaved(host.id) }
            recents.addSubview(row); rows.append(row)
        }
        if visibleHosts.isEmpty, let intent = HostConnectIntent.resolve(search.stringValue,hosts:store.hosts,visible:visibleHosts),
           let target = intent.temporaryHost {
            recentTitle.stringValue = L("快速连接未保存主机")
            let row = NewTabCard(title:target.address,
                subtitle:target.proto.uppercased() + " " + (target.user.isEmpty ? "" : target.user+"@") + target.address + ":\(target.port)",
                icon:"unsaved",quick:false)
            row.setAccessibilityIdentifier("new-tab-quick-connect")
            row.setAccessibilityHelp(L("输入凭据连接"))
            row.fire = { [weak self] in self?.submit() }
            recents.addSubview(row); rows.append(row)
        }
        recents.isHidden = rows.isEmpty
        if rows.isEmpty {
            let box = NewTabEmpty()
            box.setAccessibilityIdentifier("new-tab-empty")
            box.clear.onTap = { [weak self] in self?.clearSearch() }
            document.addSubview(box); empty = box
        }
        needsLayout = true
    }
    private func connectSaved(_ id: String) {
        store.reload()
        guard let host = store.hosts.first(where: { $0.id == id }),
              host.proto == "local" || NewTabTargets.kind(of: host, hosts: store.hosts) != nil else {
            reload(); OperationFeedback.info(L("主机已变更或不可用，请重新选择"), in: self); return
        }
        onConnect?(.saved(host.id))
    }
    @objc private func submit() {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            // The first displayed recent is the empty-search keyboard target.
            // Refresh first: another window may have removed or invalidated it.
            reload()
            if let host = visibleHosts.first { connectSaved(host.id) }
            return
        }
        guard let intent = HostConnectIntent.resolve(search.stringValue, hosts: store.hosts, visible: visibleHosts) else {
            OperationFeedback.info(L("格式：user@host[:port]、ssh user@host -p 端口、rdp://host 或 vnc://host"), in: self); return
        }
        if case .desktop = intent { search.stringValue = "" }
        if case .saved(let id) = intent { connectSaved(id) } else { onConnect?(intent) }
    }
    func clearSearch() {
        search.stringValue = ""; reload(); window?.makeFirstResponder(search)
    }
    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField === search else { return }
        reload()
        // Keep the live editor and the page opaque while filtering results.
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { clearSearch(); return true }
        if selector == #selector(NSResponder.insertNewline(_:)) { submit(); return true }
        return false
    }
    override func layout() {
        super.layout()
        scroll.frame = bounds
        let width = max(1, min(720, scroll.contentSize.width - 80))
        let x = (scroll.contentSize.width - width) / 2
        searchBox.frame = NSRect(x: x, y: 72, width: width, height: 50)
        searchBox.layer?.shadowPath = CGPath(roundedRect:searchBox.bounds,cornerWidth:13,cornerHeight:13,transform:nil)
        searchIcon.frame = NSRect(x: 14, y: 15, width: 20, height: 20)
        escape.frame = NSRect(x: width - 45, y: 15, width: 30, height: 20)
        layoutSingleLineField(escapeText, in: escape.bounds)
        layoutSingleLineField(search, in: NSRect(x: 46, y: 0, width: max(1, width - 103), height: searchBox.bounds.height))
        quickTitle.frame = NSRect(x: x + 2, y: 156, width: width - 4, height: 17)
        let cardWidth = (width - 10) / 2
        let quickTop = quickTitle.frame.maxY + 12
        let quickHeight = quick.map(\.rowHeight).max() ?? 69
        for (index, button) in quick.enumerated() {
            button.frame = NSRect(x: x + CGFloat(index % 2) * (cardWidth + 10),
                                  y: quickTop + CGFloat(index / 2) * (quickHeight + 10),
                                  width: cardWidth, height: quickHeight)
        }
        let quickBottom = quick.last?.frame.maxY ?? quickTop
        recentTitle.frame = NSRect(x: x + 2, y: quickBottom + 34, width: width - 4, height: 17)
        let resultsTop = recentTitle.frame.maxY + 12
        let rowsHeight = rows.reduce(CGFloat(0)) { $0+$1.rowHeight }
        recents.frame = NSRect(x: x, y: resultsTop, width: width, height: rowsHeight+2)
        var top = rowsHeight+1
        for row in rows {
            top -= row.rowHeight
            row.frame = NSRect(x:1,y:top,width:width-2,height:row.rowHeight)
        }
        let emptyHeight = empty?.naturalHeight ?? 0
        empty?.frame = NSRect(x: x, y: resultsTop, width: width, height: emptyHeight)
        document.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width,
            height: max(scroll.contentSize.height, resultsTop+(rows.isEmpty ? emptyHeight : rowsHeight+2)+48))
    }
}

private final class NewTabCard: FocusVisibleButton, TactileTarget, PointerHoverAppearance {
    var tactileStyle:TactileStyle { .card }
    var fire: (() -> Void)?
    var tunnel = false
    var separator = false { didSet { needsDisplay = true } }
    private let heading, detail, glyph: String
    private let quick: Bool
    private var hovering = false
    private lazy var colorMotion = ControlColorMotion(in:self)
    var rowHeight: CGFloat { quick ? 69 : separator ? 63 : 62 }
    override var isFlipped: Bool { false }
    init(title: String, subtitle: String, icon: String, quick: Bool) {
        heading = title; detail = subtitle; glyph = icon; self.quick = quick
        super.init(frame: .zero)
        self.title = title; isBordered = false; wantsLayer = true; focusRingType = .exterior
        target = self; action = #selector(activate)
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false
        layer?.hbBgResolver = { [weak self] in self?.restyle(animated:false); return NSColor.clear.cgColor }
        setAccessibilityLabel(title + " · " + subtitle)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { nil }
    @objc private func activate() { fire?() }
    override func mouseEntered(with event: NSEvent) {
        guard isEnabled,!isHiddenOrHasHiddenAncestor,event.window == nil || event.window === window else { return }
        TactileFeedback.pointerEntered(self)
        updatePointerHover(true,animated:true)
    }
    override func mouseExited(with event: NSEvent) { TactileFeedback.pointerExited(self);updatePointerHover(false,animated:true) }
    func updatePointerHover(_ hovered: Bool, animated: Bool) {
        let hovered = hovered && isEnabled && !isHiddenOrHasHiddenAncestor
        guard hovering != hovered || (!animated && (colorMotion.isAnimating || layer?.animation(forKey:"harbor-newtab-shadow") != nil)) else { return }
        hovering = hovered; restyle(animated:animated)
    }
    override var isEnabled: Bool { didSet { if !isEnabled { TactileFeedback.forView(self)?.finish() } } }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow();TactileFeedback.forView(self)?.finish() }
    override func viewDidHide() { super.viewDidHide();TactileFeedback.forView(self)?.finish() }
    override func layout() {
        super.layout(); layer?.masksToBounds = false
        layer?.shadowPath = CGPath(roundedRect:bounds,cornerWidth:12,cornerHeight:12,transform:nil)
    }
    private func restyle(animated:Bool) {
        let background = hovering && !quick ? Theme.dyn("rowHover") : Theme.dyn("card")
        colorMotion.set([background,hovering && quick ? Theme.c("accent-border").color : Theme.dyn("line")],animated:animated)
        if quick, let layer {
            let old = layer.presentation() ?? layer, from = old.shadowColor
            let shadow = vSurfaceShadow(hovered: true, flipped: isFlipped)
            if !hovering { shadow.shadowColor = (shadow.shadowColor as? NSColor)?.withAlphaComponent(0) }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            self.shadow = shadow
            layer.shadowColor = (shadow.shadowColor as? NSColor)?.cgColor
            layer.shadowOpacity = 1; layer.shadowRadius = shadow.shadowBlurRadius; layer.shadowOffset = shadow.shadowOffset
            CATransaction.commit()
            if animated, window?.isVisible == true, !ViewEntrance.reduceMotion {
                let fade = CABasicAnimation(keyPath:"shadowColor"); fade.fromValue = from; fade.toValue = layer.shadowColor
                fade.duration = 0.2; fade.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
                ViewEntrance.add(fade,to:layer,key:"harbor-newtab-shadow")
            } else { layer.removeAnimation(forKey:"harbor-newtab-shadow") }
        }
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let surface = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: quick ? 12 : 0, yRadius: quick ? 12 : 0)
        let colors = colorMotion.colors
        guard colors.count == 2 else { return }
        colors[0].setFill(); surface.fill()
        if quick { colors[1].setStroke(); surface.lineWidth = 1; surface.stroke() }
        let iconSize: CGFloat = quick ? 36 : 38
        let iconRect = NSRect(x: quick ? 14 : 15, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)
        let tile = glyph == "unsaved" ? (icon:"server",bg:Theme.RGBA(0x0b4a80)) : osTile(glyph)
        (quick ? Theme.c("accent-soft").color : tile.bg.color).setFill()
        NSBezierPath(roundedRect: iconRect, xRadius: 10, yRadius: 10).fill()
        hbIcon(quick ? glyph : tile.icon, size: 20, tint: quick ? Theme.blue.color : .white).draw(in: iconRect.insetBy(dx: (iconSize-20)/2, dy: (iconSize-20)/2))
        let start = iconRect.maxX + (quick ? 11 : 12)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        (heading as NSString).draw(in: NSRect(x: start, y: bounds.midY + 1, width: max(1, bounds.width - start - (quick ? 13 : tunnel ? 90 : 42)), height: 17),
            withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .init(rawValue:0.35)), .foregroundColor: Theme.dyn("text"), .paragraphStyle: paragraph])
        (detail as NSString).draw(in: NSRect(x: start, y: bounds.midY - 16, width: max(1, bounds.width - start - (quick ? 13 : tunnel ? 90 : 42)), height: 14),
            withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Theme.dyn("text3"), .paragraphStyle: paragraph])
        if !quick { hbIcon("chev", size: 13, tint: Theme.dyn("text3")).draw(in: NSRect(x: bounds.width - 28, y: bounds.midY - 6.5, width: 13, height: 13)) }
        if tunnel {
            // Blend over the current row in sRGB before the device quantizes alpha.
            let tint = Theme.greenPillBg
            ControlColorMotion.interpolate(colors[0], tint.withAlpha(1).color,
                                           fraction: tint.a, space: .sRGB).setFill()
            NSBezierPath(roundedRect:NSRect(x:bounds.width-74,y:bounds.midY-9,width:36,height:18),xRadius:5,yRadius:5).fill()
            (L("隧道") as NSString).draw(at:NSPoint(x:bounds.width-68,y:bounds.midY-6),withAttributes:[.font:NSFont.systemFont(ofSize:10),.foregroundColor:Theme.greenPillFg.color])
        }
        if separator { Theme.rowLine.color.setFill(); NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill() }
    }
}

private final class NewTabEmpty: NSView {
    let clear = HBtn(L("清除搜索"), sm:true)
    private let icon = NSImageView(image:hbIcon("search",size:26,tint:Theme.dyn("text3")))
    private let heading = NSTextField(labelWithString:L("没有匹配的主机"))
    private let detail = NSTextField(labelWithString:L("试试 IP、用户名或主机分组"))
    override var isFlipped: Bool { true }
    private var titleHeight:CGFloat { max(18,ceil(heading.intrinsicContentSize.height)) }
    private var detailHeight:CGFloat { max(17,ceil(detail.intrinsicContentSize.height)) }
    var naturalHeight:CGFloat { 70+26+titleHeight+detailHeight+clear.paddedContentSize.height+30 }
    override init(frame:NSRect) {
        super.init(frame:frame)
        heading.font = .systemFont(ofSize:13,weight:.bold); heading.textColor = Theme.dyn("text2")
        detail.font = .systemFont(ofSize:12); detail.textColor = Theme.dyn("text3")
        heading.alignment = .center; detail.alignment = .center
        clear.minimumContentHeight = 17
        clear.setAccessibilityIdentifier("new-tab-clear")
        [icon,heading,detail,clear].forEach { addSubview($0) }
    }
    required init?(coder:NSCoder) { nil }
    override func layout() {
        super.layout()
        var y:CGFloat = 35 // border1 + padding34
        icon.frame = NSRect(x:bounds.midX-13,y:y,width:26,height:26); y += 34
        layoutSingleLineField(heading,in:NSRect(x:17,y:y,width:max(1,bounds.width-34),height:titleHeight)); y += titleHeight+8
        layoutSingleLineField(detail,in:NSRect(x:17,y:y,width:max(1,bounds.width-34),height:detailHeight)); y += detailHeight+14
        let button = clear.paddedContentSize
        clear.frame = NSRect(x:bounds.midX-button.width/2,y:y,width:button.width,height:button.height)
    }
    override func draw(_ dirtyRect:NSRect) {
        let border = NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:0.5),xRadius:13,yRadius:13)
        border.setLineDash([4,3],count:2,phase:0)
        Theme.c("line-strong").color.setStroke(); border.stroke()
    }
}
