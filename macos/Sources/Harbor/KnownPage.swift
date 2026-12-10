import AppKit
import CHarbor
import HarborKit

/// Window-local browsing state, never part of the Vault or synced preferences.
final class KnownBrowserState {

    var grid = true
    var searchOpen = false
    var query = ""
    var dateSort = 0 // original / newest / oldest

    func reset() {
        grid = true; searchOpen = false; query = ""; dateSort = 0
    }
}

/// FR-09 desktop browser; trust, import parsing, export and Undo remain real Vault operations.
final class KnownPage: NSView, NSTableViewDataSource, NSTableViewDelegate {
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); modelRefresh.resume() }
    private lazy var modelRefresh = VisiblePageRefresh(owner: self) { [weak self] in self?.reload() }
    override func viewDidHide() { super.viewDidHide(); modelRefresh.suspend() }
    override func viewDidUnhide() { super.viewDidUnhide(); modelRefresh.resume() }

    private let browserState: KnownBrowserState
    private let card = VTableCard()
    private var tableWidth: NSLayoutConstraint!
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private let titleLabel = vLabel("Known Hosts", bold: true)
    private var empty: NSView!
    private let importButton = HBtn(L("导入"))
    private let moreButton = KnownToolButton(icon: "dots", title: L("更多"))
    private let searchButton = KnownToolButton(icon: "search", title: L("搜索"))
    private let viewButton = KnownToolButton(icon: "grid", title: L("切换列表视图"))
    private let sortButton = KnownToolButton(icon: "calendar", title: L("按添加日期排序"))
    private var search: VField!
    private var items: [OpaquePointer] = []
    private var filtered: [OpaquePointer] = []
    private var cards: [KnownHostCard] = []
    private var observers: [NSObjectProtocol] = []
    private var grid: Bool { get { browserState.grid } set { browserState.grid = newValue } }
    private var searchOpen: Bool { get { browserState.searchOpen } set { browserState.searchOpen = newValue } }
    private var dateSort: Int { get { browserState.dateSort } set { browserState.dateSort = newValue } }
    var copyFingerprint: (String) -> Bool = { ClipboardCopy.write($0) }
    private var layingOut = false
    private let colIDs = ["host", "keytype", "fp", "added", "del"]

    convenience override init(frame f: NSRect) {
        self.init(frame: f, browserState: KnownBrowserState())
    }
    init(frame f: NSRect, browserState: KnownBrowserState) {
        self.browserState = browserState
        super.init(frame: f)
        wantsLayer = true; layer?.hbBg = "content"
        buildBar()
        scroll.frame = VaultToolbarLayout.scrollFrame(in: bounds,
            rowHeight: max(importButton.paddedContentSize.height, searchOpen ? VaultToolbarLayout.fieldHeight : 30),
            bottomPadding: 4)
        scroll.drawsBackground = false; vConfigurePageScrolling(scroll)
        scroll.setAccessibilityIdentifier("known-scroll")
        scroll.documentView = document; addSubview(scroll)
        titleLabel.font = .systemFont(ofSize: 15, weight: .bold)
        titleLabel.setAccessibilityIdentifier("known-title")
        document.addSubview(titleLabel); document.addSubview(card)
        card.translatesAutoresizingMaskIntoConstraints = false
        tableWidth = card.widthAnchor.constraint(equalToConstant: max(1, f.width-36))
        NSLayoutConstraint.activate([tableWidth, card.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 18), card.topAnchor.constraint(equalTo: document.topAnchor, constant: 52)])
        let clear = HBtn(L("清除筛选"), sm: true)
        clear.setAccessibilityIdentifier("known-clear"); clear.onTap = { [weak self] in self?.clearFilters() }
        clear.constrainToContent()
        empty = vEmptyState(icon: "search", title: L("无匹配条目"), sub: L("换个主机名或指纹关键词试试。"),
            padding: NSEdgeInsets(top: 36, left: 0, bottom: 36, right: 0), actions: clear, iconSize: 24, actionSpacing: 8)
        empty.setAccessibilityIdentifier("known-empty")
        empty.frame = NSRect(x: 18, y: 57, width: max(160, f.width-36), height: 230)
        document.addSubview(empty)
        let titles = [L("主机"), L("密钥类型"), L("指纹 (SHA256)"), L("添加时间"), ""]
        for (i, id) in colIDs.enumerated() {
            let col = NSTableColumn(identifier: .init(id)); col.title = titles[i]
            col.headerCell = TableHeadCell(textCell: titles[i]); col.minWidth = 0; col.resizingMask = []
            card.table.addTableColumn(col)
        }
        card.table.dataSource = self; card.table.delegate = self
        card.table.target = self; card.table.action = #selector(rowDetails)
        card.table.setAccessibilityIdentifier("known-table")
        card.sizeColumns = { [weak self] width in
            guard let self else { return }
            let action = min(92, width), host = max(0, width*0.28)
            let rest = max(0, (width-action-host)/3)
            for (i, col) in self.card.table.tableColumns.enumerated() { col.width = i == 0 ? host : i == 4 ? action : rest }
        }
        observers.append(NotificationCenter.default.addObserver(forName: .hbVaultChanged, object: nil, queue: .main) { [weak self] n in
            if ["known", "reset"].contains(n.userInfo?["type"] as? String ?? "") { self?.modelRefresh.invalidate() }
        })
        scroll.contentView.postsFrameChangedNotifications = true
        observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in self?.layoutBrowser() })
        reload()
    }
    required init?(coder: NSCoder) { nil }
    deinit { observers.forEach(NotificationCenter.default.removeObserver); items.forEach(hb_obj_free) }

    private func buildBar() {
        importButton.setAccessibilityIdentifier("known-import")
        importButton.onTap = { [weak self] in self?.importPrompt() }; addSubview(importButton)
        search = VField(placeholder: L("搜索主机 / 指纹…"), width: 260)
        search.stringValue = browserState.query
        search.isHidden = !searchOpen
        search.entry.setAccessibilityIdentifier("known-search")
        search.onChange = { [weak self] in self?.applyFilter() }
        search.onCancel = { [weak self] in self?.setSearch(false) }
        addSubview(search)
        for (button, id, action) in [(searchButton, "known-search-toggle", #selector(toggleSearch)), (viewButton, "known-view-toggle", #selector(toggleView)), (sortButton, "known-sort", #selector(toggleSort)), (moreButton, "known-more", #selector(more))] {
            button.setAccessibilityIdentifier(id); button.target = self; button.action = action; addSubview(button)
        }
        updateBrowserControls()
    }
    private func updateBrowserControls() {
        searchButton.selected = searchOpen
        let searchCaption = searchOpen ? L("关闭搜索") : L("搜索")
        searchButton.toolTip = searchCaption; searchButton.setAccessibilityLabel(searchCaption)
        viewButton.iconName = grid ? "grid" : "list"; viewButton.selected = grid
        let viewCaption = grid ? L("切换列表视图") : L("切换卡片视图")
        viewButton.toolTip = viewCaption; viewButton.setAccessibilityLabel(viewCaption)
        sortButton.selected = dateSort != 0
        let sortCaption = dateSort == 1 ? L("日期：最新优先") : dateSort == 2 ? L("日期：最早优先") : L("按添加日期排序")
        sortButton.toolTip = sortCaption; sortButton.setAccessibilityLabel(sortCaption)
    }
    override func layout() {
        super.layout()
        let importSize = importButton.paddedContentSize
        let rowHeight = max(importSize.height, searchOpen ? VaultToolbarLayout.fieldHeight : 30)
        importButton.frame = NSRect(x: 18,
                                   y: VaultToolbarLayout.controlY(height: importSize.height, in: bounds, rowHeight: rowHeight),
                                   width: max(72, importSize.width), height: importSize.height)
        var x = bounds.width-18-30
        for button in [moreButton, sortButton, viewButton, searchButton] {
            button.frame = NSRect(x: x,
                y: VaultToolbarLayout.controlY(height: 30, in: bounds, rowHeight: rowHeight),
                width: 30, height: 30); x -= 34
        }
        search.isHidden = !searchOpen
        search.frame = NSRect(x: max(importButton.frame.maxX+8, x+26-min(260, max(40, x+18-importButton.frame.maxX))),
                              y: VaultToolbarLayout.controlY(height: VaultToolbarLayout.fieldHeight, in: bounds, rowHeight: rowHeight),
                              width: min(260, max(40, searchButton.frame.minX-8-importButton.frame.maxX-8)),
                              height: VaultToolbarLayout.fieldHeight)
        search.frame.origin.x = searchButton.frame.minX-8-search.frame.width
        scroll.frame = VaultToolbarLayout.scrollFrame(in: bounds, rowHeight: rowHeight, bottomPadding: 4)
        layoutBrowser()
    }
    private func layoutBrowser() {
        guard !layingOut, scroll.contentSize.width >= 36 else { return }; layingOut = true; defer { layingOut = false }
        let width = max(1, scroll.contentSize.width), available = max(0, width-36)
        titleLabel.frame = NSRect(x: 20, y: 18, width: available, height: 18)
        let y: CGFloat = 52
        card.isHidden = grid || filtered.isEmpty
        empty.isHidden = !filtered.isEmpty
        empty.frame = NSRect(x: 18, y: y, width: max(160, available), height: 230)
        let columns = max(1, Int((available+14)/314)), cardWidth = max(0, (available-CGFloat(columns-1)*14)/CGFloat(columns))
        for (i, card) in cards.enumerated() {
            card.isHidden = !grid
            card.frame = NSRect(x: 18+CGFloat(i%columns)*(cardWidth+14), y: y+CGFloat(i/columns)*80, width: cardWidth, height: 66)
            card.needsLayout = true
        }
        tableWidth.constant = available
        document.layoutSubtreeIfNeeded()
        let tableHeight = max(37, card.fittingSize.height)
        card.needsLayout = true; card.layoutSubtreeIfNeeded()
        let bottom = filtered.isEmpty ? empty.frame.maxY : grid ? y+CGFloat((cards.count+columns-1)/columns)*80-14 : y+tableHeight
        document.setFrameSize(NSSize(width: width, height: max(scroll.contentSize.height, bottom+20)))
    }
    @objc private func toggleSearch() { setSearch(!searchOpen) }
    private func setSearch(_ open: Bool) {
        searchOpen = open; updateBrowserControls()
        if !open { search.stringValue = ""; applyFilter() }
        needsLayout = true; layoutSubtreeIfNeeded()
        window?.makeFirstResponder(open ? search.entry : searchButton)
    }
    @objc private func toggleView() {
        grid.toggle(); updateBrowserControls()
        layoutBrowser()
    }
    @objc private func toggleSort() {
        dateSort = (dateSort+1)%3; updateBrowserControls(); applyFilter()
    }
    private func clearFilters() { search.stringValue = ""; dateSort = 0; updateBrowserControls(); applyFilter() }
    @objc private func more() {
        VMenu.show(anchor: moreButton, entries: [VMenuEntry(L("从文件导入…")) { [weak self] in self?.importFile(path: nil) },
            VMenuEntry(L("导出")) { [weak self] in self?.exportFile(path: nil) },
            VMenuEntry(L("写回 ~/.ssh/known_hosts")) { [weak self] in self?.writeBackBtn() }])
    }
    func reload() {
        items.forEach(hb_obj_free); items = Vault.shared.list("known"); applyFilter()
    }
    private func applyFilter() {
        browserState.query = search?.stringValue ?? ""
        let query = (search?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let keys: [String] = ["host", "keytype", "fingerprint"]
        filtered = items.filter { object in
            let date = hb_obj_get_int(object, "added", 0)
            return query.isEmpty || keys.contains(where: { hb_obj_get_str(object, $0).str.lowercased().contains(query) })
                || (date > 0 && LogFormat.dateOnly(date).contains(query))
        }
        if dateSort != 0 {
            filtered = filtered.enumerated().sorted { a,b in
                let lhs = hb_obj_get_int(a.element, "added", 0), rhs = hb_obj_get_int(b.element, "added", 0)
                return lhs == rhs ? a.offset < b.offset : dateSort == 1 ? lhs > rhs : lhs < rhs
            }.map(\.element)
        }
        cards.forEach { $0.removeFromSuperview() }
        cards = filtered.map { object in
            let id = hb_obj_id(object).str
            let c = KnownHostCard(id: id, host: KnownFormat.hostDisp(hb_obj_get_str(object, "host").str)) { [weak self] in self?.delEntry(id: id) }
            c.onOpen = { [weak self] in self?.showDetails(id: id) }; document.addSubview(c); return c
        }
        card.table.reloadData(); card.setRows(filtered.count, emptyText: L("无匹配条目")); layoutBrowser()
    }
    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { let r = KnownHostTableRowView(); r.hasBottomSeparator = row < filtered.count-1; return r }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let object = filtered[row], id = hb_obj_id(object).str
        switch column?.identifier.rawValue {
        case "del":
            let wrap = NSView()
            let copy = VIconBtn(icon: "link", kind: .plain, role: .table); copy.toolTip = L("复制指纹")
            copy.setAccessibilityIdentifier("known-copy-"+id)
            let fingerprint = hb_obj_get_str(object, "fingerprint").str
            _ = IconCopyFeedback(button: copy, value: { fingerprint }, write: { [weak self] text in
                self?.copyFingerprint(text) ?? false
            }) { [weak self] in
                guard let self else { return }
                OperationFeedback.info(ClipboardCopy.failureMessage, in: self, kind: .err)
            }
            let del = VIconBtn(icon: "trash", kind: .del, role: .table); del.setAccessibilityIdentifier("known-del")
            del.toolTip = L("删除条目"); del.onTap = { [weak self] in self?.delEntry(id: id) }
            copy.frame = NSRect(x: 10, y: 12, width: 28, height: 28); del.frame = NSRect(x: 42, y: 12, width: 28, height: 28)
            wrap.addSubview(copy); wrap.addSubview(del); return wrap
        case "host": return KnownHostListCell(host: KnownFormat.hostDisp(hb_obj_get_str(object, "host").str))
        case "keytype": return vToolLabel(hb_obj_get_str(object, "keytype").str, mono: true)
        case "fp": let label = vToolLabel(hb_obj_get_str(object, "fingerprint").str, mono: true); label.toolTip = label.stringValue; return label
        default: let added = hb_obj_get_int(object, "added", 0); return vToolLabel(added > 0 ? LogFormat.dateOnly(added) : "—")
        }
    }
    @objc private func rowDetails() {
        let row = card.table.clickedRow
        guard filtered.indices.contains(row) else { return }; showDetails(id: hb_obj_id(filtered[row]).str)
    }
    func showDetails(id: String) {
        guard let object = items.first(where: { hb_obj_id($0).str == id }) else { return }
        let host = KnownFormat.hostDisp(hb_obj_get_str(object, "host").str), fp = hb_obj_get_str(object, "fingerprint").str
        let m = HModal(title: "Known Host", icon: "fingerprint", iconSize: 18)
        let rows = VFlippedStack()
        rows.orientation = .vertical; rows.alignment = .leading; rows.spacing = 0
        m.addBody(rows)
        var separators: [NSView] = []
        func row(_ key: String, value: NSView) {
            let r = NSView(), label = vLabel(key), line = NSView()
            label.font = .systemFont(ofSize: 12.5); label.hbText = "text3"
            if let text = value as? NSTextField { text.alignment = .right }
            line.wantsLayer = true; line.layer?.hbBg = "rowLine"
            [label, value, line].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; r.addSubview($0) }
            r.translatesAutoresizingMaskIntoConstraints = false; rows.addArrangedSubview(r)
            NSLayoutConstraint.activate([
                r.widthAnchor.constraint(equalTo: rows.widthAnchor), r.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
                label.leadingAnchor.constraint(equalTo: r.leadingAnchor), label.widthAnchor.constraint(equalToConstant: 90), label.centerYAnchor.constraint(equalTo: r.centerYAnchor),
                value.trailingAnchor.constraint(equalTo: r.trailingAnchor), value.topAnchor.constraint(equalTo: r.topAnchor, constant: 9), value.bottomAnchor.constraint(equalTo: r.bottomAnchor, constant: -9),
                line.leadingAnchor.constraint(equalTo: r.leadingAnchor), line.trailingAnchor.constraint(equalTo: r.trailingAnchor), line.bottomAnchor.constraint(equalTo: r.bottomAnchor), line.heightAnchor.constraint(equalToConstant: 1)])
            if let pill = value as? VPill {
                pill.widthAnchor.constraint(equalToConstant: pill.intrinsicContentSize.width).isActive = true
                value.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 12).isActive = true
            } else { value.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 12).isActive = true }
            separators.append(line)
        }
        func text(_ value: String, mono: Bool = false, bold: Bool = false) -> NSTextField {
            let field = NSTextField(wrappingLabelWithString: value)
            field.font = mono ? .monospacedSystemFont(ofSize: 12.5, weight: .regular) : .systemFont(ofSize: 12.5, weight: bold ? .semibold : .regular)
            field.hbText = "text"; field.alignment = .right
            return field
        }
        row(L("主机"), value: text(host, bold: true))
        let port = hb_obj_get_int(object, "port", 22)
        if port > 0 && port != 22 { row(L("端口"), value: text(String(port))) }
        let fingerprint = text(fp, mono: true)
        fingerprint.isSelectable = true; fingerprint.setAccessibilityIdentifier("known-detail-fingerprint")
        row(L("指纹 (SHA256)"), value: fingerprint)
        row(L("密钥类型"), value: text(hb_obj_get_str(object, "keytype").str, mono: true))
        row(L("状态"), value: VPill(L("已信任"), kind: .on, dot: true))
        let added = hb_obj_get_int(object, "added", 0)
        row(L("添加时间"), value: text(added > 0 ? LogFormat.dateOnly(added) : "—"))
        let sync = SyncService.shared
        row(L("云同步"), value: text(sync.state == .signedOut ? L("未登录，未同步") : sync.scopeGet("known") ? L("已开启 · E2EE") : L("未开启")))
        separators.last?.isHidden = true
        m.addBody(vHintBox(L("指纹变更会触发安全告警并阻断连接；删除后下次连接将重新进行 TOFU 确认。")))
        let delete = m.addFootBtn(L("删除"), style: .danger, icon: "trash", id: "known-detail-delete") { [weak self, weak m] in
            m?.dismiss(false) { [weak self] in self?.delEntry(id: id) }
        }
        m.moveFooterActionToLeading(delete)
        let copy = m.addFootBtn(L("复制指纹"), id: "known-detail-copy")
        _ = CopyButtonFeedback(button: copy, duration: 1.4, idleTitle: L("复制指纹"), value: { fp }, write: copyFingerprint) { [weak self] in
            guard let self else { return }; OperationFeedback.info(ClipboardCopy.failureMessage, in: self, kind: .err)
        }
        m.addFootBtn(L("完成"), style: .primary, accept: true, id: "known-detail-done")
        m.present(kind: "known-detail", in: window) { _ in }
    }
    private func delEntry(id: String) {
        guard let object = items.first(where: { hb_obj_id($0).str == id }) else { return }
        let host = KnownFormat.hostDisp(hb_obj_get_str(object, "host").str)
        let m = HModal(title: L("删除已知主机"), width: 420)
        m.addBody(vWrappedLabel(String(format: L("确定删除 %@ 的指纹记录？下次连接将重新弹出指纹确认（TOFU）。删除后 9 秒内可撤销。"), host), font: .systemFont(ofSize: 13), token: "text2"))
        m.addFootBtn(L("取消"), accept: false); m.addFootBtn(L("删除"), style: .danger, accept: true)
        m.present(kind: "known-del", in: window) { [weak self] ok in
            guard ok, let self else { return }
            DeletionFeedback.delete(id: id, type: "known", title: host, from: self, didChange: { [weak self] in self?.reload() })
        }
    }
    private func importPrompt() {
        let m = HModal(title: L("导入 known_hosts"), width: 420)
        let label = vLabel(L("每行：host keytype base64…"))
        label.font = .systemFont(ofSize: 12, weight: .semibold); label.hbText = "text2"
        let text = KnownImportTextView(); text.setAccessibilityIdentifier("known-import-text")
        let field = WatchTextEditor.surface(editor: text, height: 36)
        text.font = .systemFont(ofSize: 13)
        let group = VFlippedStack(); group.orientation = .vertical; group.alignment = .leading; group.spacing = 5
        group.addArrangedSubview(label); group.addArrangedSubview(field)
        field.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
        m.addBody(group)
        let error = vWrappedLabel("", font: .systemFont(ofSize: 11.5), token: "red")
        error.setAccessibilityIdentifier("known-import-error"); error.isHidden = true; m.addBody(error)
        m.addFootBtn(L("取消"), accept: false)
        let submit = m.addFootBtn(L("确定"), style: .primary, id: "known-import-submit") { [weak self, weak m] in
            guard let self, let vault = Vault.shared.vault else { return }
            guard text.string.utf8.count <= 8*1024*1024 else { error.stringValue = L("输入内容过长"); error.isHidden = false; m?.refitToContent(); return }
            var report = hb_import_result(); defer { hb_import_result_free(&report) }
            let status = text.string.withCString { hb_known_import_text(vault, $0, &report) }
            self.reload()
            guard status == HB_OK else { error.stringValue = String(format: L("导入未完成，已写入 %d 条；保存到保险库失败，请重试。"), report.created); error.isHidden = false; m?.refitToContent(); return }
            let message = report.created > 0 ? String(format: L("已导入 %d 条 known_hosts 记录"), report.created) : L("未识别到新条目（已存在的会跳过）")
            m?.dismiss(true) { [weak self] in guard let self else { return }; OperationFeedback.info(message, in: self) }
        }
        text.onSubmit = { [weak submit] in submit?.performClick(nil) }
        m.present(kind: "known-import", in: window) { _ in }
        m.window?.makeFirstResponder(text)
    }
    func importFile(path: String?) {
        VaultFileActions.importFile(.knownHosts, from: self, path: path) { [weak self] in self?.reload() }
    }
    @objc private func exportBtn() { exportFile(path: nil) }
    func exportFile(path: String?) {
        VaultFileActions.export(.knownHosts, from: self, path: path)
    }

    @objc private func writeBackBtn() {
        let dst = NSHomeDirectory() + "/.ssh/known_hosts"
        let a = NSAlert()
        a.messageText = L("写回 known_hosts")
        a.informativeText = String(format:
            L("将把保险库中的 %d 条已知主机写入 %@（原文件备份为 .harbor-bak）。继续？"),
            items.count, dst)
        a.addButton(withTitle: L("写入"))
        a.addButton(withTitle: L("取消"))
        DialogRegistry.shared.present(alert: a, kind: "known-write",
                                      in: window) { [weak self] ok in
            guard ok else { return }
            self?.doWriteBack(dst)
        }
    }
    private func doWriteBack(_ dst: String) {
        guard let v = Vault.shared.vault else { return }
        var out: UnsafeMutablePointer<CChar>?
        guard hb_known_export_text(v, &out) == HB_OK, let out
        else { return }
        let txt = String(cString: out)
        free(out)
        let fm = FileManager.default
        // dotfiles 仓库可能是符号链接：解析到真实目标再写（同 Linux）。
        var real = dst
        if let r = try? fm.destinationOfSymbolicLink(atPath: dst),
           !r.isEmpty {
            real = r.hasPrefix("/")
                ? r : (dst as NSString).deletingLastPathComponent + "/" + r
        }
        // 精确行去重追加（同 Linux）：已有行保留原样，只补缺失行。
        let existing = (try? String(contentsOfFile: real,
                                    encoding: .utf8)) ?? ""
        var have = Set(existing.split(separator: "\n")
                           .map { String($0) })
        var add: [String] = []
        for l in txt.split(separator: "\n") where !have.contains(String(l)) {
            have.insert(String(l)); add.append(String(l))
        }
        if fm.fileExists(atPath: real) {
            try? fm.copyItem(atPath: real, toPath: real + ".harbor-bak")
        }
        try? fm.createDirectory(
            atPath: (real as NSString).deletingLastPathComponent,
            withIntermediateDirectories: true)
        var body = existing
        if !body.isEmpty && !body.hasSuffix("\n") { body += "\n" }
        body += add.joined(separator: "\n")
        if !add.isEmpty { body += "\n" }
        try? body.write(toFile: real, atomically: true, encoding: .utf8)
        // 新建文件默认 0600（同 Linux）；已有文件保留原权限。
        if existing.isEmpty {
            try? fm.setAttributes([.posixPermissions: 0o600],
                                  ofItemAtPath: real)
        }
    }

    // MARK: dev
    var devState: String {
        var arr: [[String: Any]] = []
        for o in filtered {
            arr.append([
                "id": String(cString: hb_obj_id(o)),
                "host": hb_obj_get_str(o, "host").str,
                "port": hb_obj_get_int(o, "port", 22),
                "keytype": hb_obj_get_str(o, "keytype").str,
                "fp": hb_obj_get_str(o, "fingerprint").str,
                "added": hb_obj_get_int(o, "added", 0)])
        }
        let d = try? JSONSerialization.data(withJSONObject: arr)
        return d.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
}
