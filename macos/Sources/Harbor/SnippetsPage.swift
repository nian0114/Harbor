import AppKit
import CHarbor
import HarborKit

/// FR-08 Vault「命令片段」页 —— 对齐 prototype snippetsView：
/// toolbar（New snippet 分裂键 + Shell History ghost + 搜索），
/// .list-plain 卡片列表（sc-title + scope tag + 行内编辑/删除，
/// sc-code 灰底 mono 块，整卡点击发送）；History 为真实功能子栈。
final class SnippetsPage: NSView, NSTableViewDataSource,
                          NSTableViewDelegate {
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); modelRefresh.resume() }
    private lazy var modelRefresh = VisiblePageRefresh(owner: self) { [weak self] in self?.reload() }
    override func viewDidHide() { super.viewDidHide(); modelRefresh.suspend() }
    override func viewDidUnhide() { super.viewDidUnhide(); modelRefresh.resume() }

    private enum Mode { case snips, hist }
    private var mode: Mode = .snips
    /// 发送 snippet → MainWindow.sendSnippet（共享变量/broadcast 流程）。
    var onSendSnippet: ((String) -> Void)?
    /// history_enabled 全局开关变化 → MainWindow 应用到所有 session。
    var onHistoryToggle: (() -> Void)?
    /// host filter 标签解析（id → "name (addr)"）。
    var hostLabel: (String) -> String = { $0 }

    private let scroll = NSScrollView()
    private let box = VFlippedStack()
    private var search: VField!
    private var items: [OpaquePointer] = []         // snippet obj（需 free）
    private var hist: [HistRow] = []
    private var histFilter: String?                 // nil=全部 ""=仅本地
    private var histHostIds: [String] = []          // popup 里出现过的 host_id
    private var histHostPop: NSPopUpButton!
    private let histTable = NSTableView()
    private var histCard: NSView?
    private var histHC: NSLayoutConstraint?
    private var histEmpty: NSTextField?
    private var vaultObs: NSObjectProtocol?

    private struct HistRow {
        let id: Int64, ts: Int64, host: String, cmd: String
    }

    override init(frame f: NSRect) {
        super.init(frame: f)
        wantsLayer = true
        layer?.hbBg = "content"
        vConfigurePageScrolling(scroll)
        scroll.drawsBackground = false
        scroll.wantsLayer = true
        scroll.layer?.hbBg = "content"
        scroll.frame = VaultToolbarLayout.scrollFrame(in: bounds)
        scroll.autoresizingMask = [.width, .height]
        box.orientation = .vertical
        box.spacing = 10
        box.alignment = .leading
        box.edgeInsets = NSEdgeInsets(top: 4, left: 18,
                                      bottom: 20, right: 18)
        box.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = box
        box.widthAnchor.constraint(
            equalTo: scroll.contentView.widthAnchor).isActive = true
        addSubview(scroll)
        let col = NSTableColumn()
        col.resizingMask = .autoresizingMask
        histTable.addTableColumn(col)
        histTable.headerView = nil
        histTable.dataSource = self
        histTable.delegate = self
        histTable.rowHeight = 30
        histTable.intercellSpacing = .zero
        histTable.selectionHighlightStyle = .none
        histTable.backgroundColor = Theme.dyn("card")
        histTable.setAccessibilityIdentifier("hist-table")
        buildBar()
        reload()
        vaultObs = NotificationCenter.default.addObserver(
            forName: .hbVaultChanged, object: nil, queue: .main)
        { [weak self] n in
            switch n.userInfo?["type"] as? String {
            case "history":
                self?.modelRefresh.invalidate()
            case "snippet", "host", "settings", "reset":
                self?.modelRefresh.invalidate()
            default: break
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let o = vaultObs { NotificationCenter.default.removeObserver(o) }
    }

    // MARK: toolbar（两种模式各一套）
    private func buildBar() {
        subviews.filter { $0 !== scroll }.forEach { $0.removeFromSuperview() }
        histHostPop = nil
        var x: CGFloat = 18
        func place(_ v: NSView, w: CGFloat, h: CGFloat = 33) {
            v.frame = NSRect(x: x, y: VaultToolbarLayout.controlY(height: h, in: bounds),
                             width: w, height: h)
            v.autoresizingMask = [.minYMargin]
            addSubview(v)
            x += w + 8
        }
        if mode == .snips {
            let split = VSplit(L("新建代码片段"), icon: "plus")
            split.main.onTap = { [weak self] in self?.newSnip() }
            split.entries = [
                VMenuEntry(L("新建代码片段")) { [weak self] in
                    self?.newSnip()
                },
                VMenuEntry(L("导入 JSON…")) { [weak self] in
                    self?.importJSON()
                },
                VMenuEntry(L("导出 JSON")) { [weak self] in
                    self?.exportJSON()
                },
            ]
            split.size()
            split.main.setAccessibilityIdentifier("snip-new")
            split.dd.setAccessibilityIdentifier("snip-menu")
            place(split, w: split.frame.width, h: split.frame.height)
            let hb = HBtn(L("Shell 历史"), style: .ghost, icon: "clock")
            hb.onTap = { [weak self] in self?.showHist() }
            hb.setAccessibilityIdentifier("snip-hist")
            place(hb, w: hb.paddedContentSize.width, h: hb.paddedContentSize.height)
        } else {
            let back = HBtn("‹ " + L("代码片段"))
            back.onTap = { [weak self] in self?.showSnips() }
            back.setAccessibilityIdentifier("hist-back")
            place(back, w: back.paddedContentSize.width, h: back.paddedContentSize.height)
            let swl = vLabel(L("记录命令历史"))
            place(swl, w: swl.intrinsicContentSize.width, h: 18)
            x -= 4
            let sw = VSwitch(frame: .zero)
            sw.isOn = historyEnabled()
            sw.target = self
            sw.action = #selector(histToggled(_:))
            sw.setAccessibilityIdentifier("hist-enabled")
            place(sw, w: 38, h: 22)
            histHostPop = NSPopUpButton(frame: .zero)
            histHostPop.target = self
            histHostPop.action = #selector(histHostChanged(_:))
            histHostPop.setAccessibilityIdentifier("hist-host")
            place(histHostPop, w: 150, h: 26)
            let cl = HBtn(L("清空历史"))
            cl.onTap = { [weak self] in self?.clearHist() }
            cl.setAccessibilityIdentifier("hist-clear")
            place(cl, w: cl.paddedContentSize.width, h: cl.paddedContentSize.height)
            // 同步开关（M6 之前禁用，对齐 Linux 的 disabled 行）
            let synl = vLabel(L("同步"), dim: true)
            place(synl, w: synl.intrinsicContentSize.width, h: 18)
            x -= 4
            let syn = VSwitch(frame: .zero)
            syn.alphaValue = 0.45
            place(syn, w: 38, h: 22)
        }
        let oldQ = search?.stringValue ?? ""
        search = VField(placeholder: mode == .snips
                        ? L("搜索代码片段…") : L("搜索历史…"), width: 220)
        search.stringValue = oldQ
        search.frame.origin = NSPoint(x: bounds.width - 238,
            y: VaultToolbarLayout.controlY(height: search.frame.height, in: bounds))
        search.autoresizingMask = [.minXMargin, .minYMargin]
        search.onChange = { [weak self] in self?.searchChanged() }
        search.entry.setAccessibilityIdentifier(mode == .snips
                                                ? "snip-search" : "hist-search")
        addSubview(search)
    }

    private func historyEnabled() -> Bool {
        Vault.shared.settingsBool("history_enabled", true)
    }

    // MARK: 数据
    func reload() {
        for o in items { hb_obj_free(o) }
        items = Vault.shared.list("snippet")
        reloadHist()
        // Incoming Vault updates must not detach the active native field editor.
        // Rebuild the toolbar only when changing between Snippets and History.
        if let toggle = subviews.first(where: { $0.accessibilityIdentifier() == "hist-enabled" }) as? VSwitch {
            toggle.isOn = historyEnabled()
        }
        rebuildHostPop()
        rebuildContent()
    }

    private func reloadHist() {
        hist = []
        guard let v = Vault.shared.vault else { return }
        let q = search?.stringValue ?? ""
        let cb: hb_history_cb = { e, ud in
            guard let e, let ud else { return true }
            let p = Unmanaged<SnippetsPage>.fromOpaque(ud)
                .takeUnretainedValue()
            p.hist.append(HistRow(
                id: e.pointee.id, ts: e.pointee.ts,
                host: e.pointee.host_id.map { String(cString: $0) } ?? "",
                cmd: e.pointee.cmd.map { String(cString: $0) } ?? ""))
            return true
        }
        let selfp = Unmanaged.passUnretained(self).toOpaque()
        let qq: String? = q.isEmpty ? nil : q
        (qq ?? "").withCString { qs in
            if let hf = histFilter {
                hf.withCString { hs in
                    _ = hb_vault_history_foreach(
                        v, qq == nil ? nil : qs, hs, cb, selfp)
                }
            } else {
                _ = hb_vault_history_foreach(
                    v, qq == nil ? nil : qs, nil, cb, selfp)
            }
        }
        // host popup 选项 = 现有条目去重 host_id（保持顺序）
        var seen = Set<String>()
        histHostIds = hist.compactMap { r in
            guard !r.host.isEmpty, !seen.contains(r.host) else { return nil }
            seen.insert(r.host)
            return r.host
        }
        // 无过滤时再取一遍全量来填 popup（过滤后 popup 仍要列全）
        if histFilter != nil || !q.isEmpty {
            var all: [String] = []
            let cb2: hb_history_cb = { e, ud in
                guard let e, let ud else { return true }
                let arr = Unmanaged<NSMutableArray>.fromOpaque(ud)
                    .takeUnretainedValue()
                arr.add(e.pointee.host_id.map { String(cString: $0) } ?? "")
                return true
            }
            let arr = NSMutableArray()
            _ = hb_vault_history_foreach(v, nil, nil, cb2,
                Unmanaged.passUnretained(arr).toOpaque())
            var s2 = Set(histHostIds)
            for h in arr.compactMap({ $0 as? String }) where !h.isEmpty {
                if !s2.contains(h) { s2.insert(h); all.append(h) }
            }
            histHostIds.append(contentsOf: all)
        }
    }

    private func rebuildHostPop() {
        guard let p = histHostPop else { return }
        p.removeAllItems()
        p.addItem(withTitle: L("全部主机"))
        p.addItem(withTitle: L("本地"))
        for h in histHostIds { p.addItem(withTitle: hostLabel(h)) }
        let idx: Int
        if let f = histFilter {
            idx = f.isEmpty ? 1
                : (histHostIds.firstIndex(of: f).map { $0 + 2 } ?? 0)
        } else { idx = 0 }
        p.selectItem(at: idx)
    }

    // MARK: 内容（snips 卡片列表 / hist 表格卡片）
    private func rebuildContent() {
        box.arrangedSubviews.forEach {
            box.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        histCard = nil; histHC = nil; histEmpty = nil
        if mode == .snips {
            applySnipFilter()
            let rows = snipFiltered ?? items
            if rows.isEmpty {
                let empty = vEmptyState(icon: "search", title: L("无匹配代码片段"),
                    padding: NSEdgeInsets(top: 30, left: 0, bottom: 30, right: 0))
                addContent(empty)
            } else {
                for o in rows {
                    let c = SnippetCard(
                        title: hb_obj_get_str(o, "title").str,
                        body: hb_obj_get_str(o, "body").str,
                        scope: SnipKit.scopeLabel(
                            hb_obj_get_str(o, "scope").str)
                            { [weak self] in self?.hostLabel($0) })
                    let id = String(cString: hb_obj_id(o))
                    c.onSend = { [weak self] in self?.onSendSnippet?(id) }
                    c.onEdit = { [weak self] in self?.editSnip(id: id) }
                    c.onDelete = { [weak self] in self?.delSnip(id: id) }
                    c.setAccessibilityIdentifier("snip-card-\(id)")
                    c.editBtn.setAccessibilityIdentifier("snip-edit-\(id)")
                    c.delBtn.setAccessibilityIdentifier("snip-del-\(id)")
                    addContent(c)
                }
            }
        } else {
            let card = NSView()
            card.wantsLayer = true
            card.layer?.cornerRadius = 10
            card.layer?.masksToBounds = true
            card.layer?.hbBg = "card"
            histTable.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(histTable)
            NSLayoutConstraint.activate([
                histTable.topAnchor.constraint(equalTo: card.topAnchor),
                histTable.leadingAnchor.constraint(
                    equalTo: card.leadingAnchor),
                histTable.trailingAnchor.constraint(
                    equalTo: card.trailingAnchor),
                histTable.bottomAnchor.constraint(
                    equalTo: card.bottomAnchor),
            ])
            let hc = card.heightAnchor.constraint(
                equalToConstant: max(65, CGFloat(hist.count) * 30))
            hc.isActive = true
            histHC = hc
            let el = NSTextField(labelWithString: L("暂无命令历史"))
            el.font = .systemFont(ofSize: 12.5)
            el.hbText = "text3"
            el.alignment = .center
            el.isHidden = !hist.isEmpty
            el.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(el)
            NSLayoutConstraint.activate([
                el.centerXAnchor.constraint(equalTo: card.centerXAnchor),
                el.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            ])
            histEmpty = el
            histCard = card
            histTable.reloadData()
            addContent(card)
        }
    }
    private func addContent(_ v: NSView) {
        v.translatesAutoresizingMaskIntoConstraints = false
        box.addArrangedSubview(v)
        v.widthAnchor.constraint(equalTo: box.widthAnchor, constant: -36).isActive = true
    }

    // MARK: hist 行
    func numberOfRows(in t: NSTableView) -> Int { hist.count }
    func tableView(_ t: NSTableView, rowViewForRow row: Int)
        -> NSTableRowView? { VTableRowView() }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?,
                   row: Int) -> NSView? {
        let e = hist[row]
        let r = NSStackView()
        r.orientation = .horizontal
        r.spacing = 10
        r.edgeInsets = NSEdgeInsets(top: 5, left: 14,
                                    bottom: 5, right: 14)
        let cmd = vLabel(e.cmd, mono: true)
        cmd.setContentHuggingPriority(.init(1), for: .horizontal)
        cmd.setContentCompressionResistancePriority(.init(1),
                                                    for: .horizontal)
        r.addArrangedSubview(cmd)
        let host = e.host.isEmpty ? L("本地") : hostLabel(e.host)
        let hl = vLabel("\(LogFormat.date(e.ts)) · \(host)", dim: true)
        hl.font = .systemFont(ofSize: 10.5)
        hl.alignment = .right
        hl.translatesAutoresizingMaskIntoConstraints = false
        hl.widthAnchor.constraint(equalToConstant: 190).isActive = true
        r.addArrangedSubview(hl)
        let acts = NSStackView()
        acts.orientation = .horizontal
        acts.spacing = 2
        let sb = VIconBtn(icon: "list")
        sb.toolTip = L("存为代码片段")
        sb.onTap = { [weak self] in
            self?.openEditor(existing: nil, prefillBody: e.cmd)
        }
        sb.setAccessibilityIdentifier("hist-tosnip")
        acts.addArrangedSubview(sb)
        let cp = VIconBtn(icon: "copy")
        cp.toolTip = L("复制")
        cp.onTap = {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(e.cmd, forType: .string)
        }
        cp.setAccessibilityIdentifier("hist-copy")
        acts.addArrangedSubview(cp)
        let db = VIconBtn(icon: "trash", kind: .del)
        db.toolTip = L("删除")
        db.onTap = { [weak self] in self?.histDel(id: e.id) }
        db.setAccessibilityIdentifier("hist-del")
        acts.addArrangedSubview(db)
        r.addArrangedSubview(acts)
        return r
    }

    // MARK: 动作
    private func searchChanged() {
        if mode == .hist {
            reloadHist()
            rebuildContent()
        } else {
            rebuildContent()
        }
    }

    /// snip 行内过滤。
    private var snipFiltered: [OpaquePointer]? = nil
    private func applySnipFilter() {
        let q = (search?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        snipFiltered = q.isEmpty ? nil : items.filter {
            SnipKit.matches(query: q, title: hb_obj_get_str($0, "title").str,
                body: hb_obj_get_str($0, "body").str, scope: hb_obj_get_str($0, "scope").str,
                hostName: { [weak self] in self?.hostLabel($0) })
        }
    }
    private func snipObj(id: String) -> OpaquePointer? {
        items.first { String(cString: hb_obj_id($0)) == id }
    }

    private func showHist() { mode = .hist; buildBar(); reload() }
    private func showSnips() { mode = .snips; buildBar(); reload() }

    @objc private func histToggled(_ s: VSwitch) {
        Vault.shared.setSettingsBool("history_enabled", s.isOn)
        onHistoryToggle?()
    }
    @objc private func histHostChanged(_ p: NSPopUpButton) {
        switch p.indexOfSelectedItem {
        case 0: histFilter = nil
        case 1: histFilter = ""
        default: histFilter = histHostIds[p.indexOfSelectedItem - 2]
        }
        reloadHist()
        rebuildContent()
    }
    private func histDel(id: Int64) {
        guard let v = Vault.shared.vault else { return }
        _ = hb_vault_history_delete(v, id)
        reloadHist()
        rebuildContent()
    }
    private func clearHist() {
        let a = NSAlert()
        a.messageText = L("清空命令历史")
        a.informativeText = L("确定删除全部 Shell 历史？此操作不可撤销。")
        a.addButton(withTitle: L("清空"))
        a.addButton(withTitle: L("取消"))
        DialogRegistry.shared.present(alert: a, kind: "hist-clear",
                                      in: window) { ok in
            guard ok, let v = Vault.shared.vault else { return }
            _ = hb_vault_history_clear(v)
            self.reload()
        }
    }

    private func newSnip() { openEditor(existing: nil, prefillBody: nil) }
    private func editSnip(id: String) {
        guard let o = snipObj(id: id) else { return }
        openEditor(existing: o, prefillBody: nil)
    }
    private func delSnip(id: String) {
        guard let o = snipObj(id: id) else { return }
        let t = hb_obj_get_str(o, "title").str
        let a = NSAlert()
        a.messageText = L("删除代码片段")
        a.informativeText = String(format: L("确定删除 %@？删除后 9 秒内可撤销。"), t)
        a.alertStyle = .warning
        a.addButton(withTitle: L("删除")); a.addButton(withTitle: L("取消"))
        if #available(macOS 11.0, *) { a.buttons[0].hasDestructiveAction = true }
        DialogRegistry.shared.present(alert: a, kind: "snip-del",
                                      in: window) { [weak self] ok in
            guard ok, let self else { return }
            DeletionFeedback.delete(id: id, type: "snippet", title: t, from: self,
                didChange: { [weak self] in self?.reload() })
        }
    }

    // MARK: 共享表单编辑器
    private func openEditor(existing object: OpaquePointer?, prefillBody: String?) {
        guard let parent = window else { return }
        Self.presentEditor(in:parent,existing:object,prefillBody:prefillBody,hostLabel:hostLabel) { [weak self] in
            self?.reload()
        }
    }
    static func presentEditor(in parent:NSWindow,existing object:OpaquePointer?,prefillBody:String?,
                              hostLabel:(String)->String,didSave:@escaping ()->Void) {
        // Copy values before returning to the runloop: reload() frees items.
        let draft = SnippetDraft(id: object.map { hb_obj_id($0).str },
            title: object.map { hb_obj_get_str($0, "title").str } ?? String((prefillBody ?? "").prefix(24)),
            body: prefillBody ?? object.map { hb_obj_get_str($0, "body").str } ?? "",
            scope: object.map { hb_obj_get_str($0, "scope").str } ?? "global",
            run: object.map { hb_obj_get_bool($0, "run", false) } ?? false)
        let hosts = Vault.shared.list("host").map { host -> (id: String, label: String) in
            defer { hb_obj_free(host) }
            let id = hb_obj_id(host).str
            return (id, hostLabel(id))
        }
        let modal = HModal(title: draft.id == nil ? L("新建代码片段") : L("编辑代码片段"), icon: "braces", iconSize: 13)
        let form = SnippetEditor(draft: draft, hosts: hosts, save: { value in
            SnippetWrite.save(in: Vault.shared.vault, id: value.id, title: value.title,
                              body: value.body, scope: value.scope, run: value.run)
        }, didSave: {
            if let view = parent.contentView { OperationFeedback.info(L("代码片段已保存"), in:view) }
            didSave()
        })
        form.install(in: modal)
        modal.present(kind: "snip-edit", in: parent) { _ in }
    }

    // MARK: 导入导出
    func importJSON(path: String? = nil) {
        VaultFileActions.importFile(.snippets, from: self, path: path) { [weak self] in self?.reload() }
    }
    func exportJSON(path: String? = nil) {
        VaultFileActions.export(.snippets, from: self, path: path)
    }

    // MARK: dev
    func devMode(_ m: String) {
        mode = (m == "hist") ? .hist : .snips
        reload()
    }
    func devOpenEditor() {
        openEditor(existing: nil, prefillBody: nil)
    }
    var devState: String {
        var arr: [[String: Any]] = []
        if mode == .snips {
            applySnipFilter()
            for o in snipFiltered ?? items {
                arr.append([
                    "id": String(cString: hb_obj_id(o)),
                    "title": hb_obj_get_str(o, "title").str,
                    "scope": hb_obj_get_str(o, "scope").str])
            }
        } else {
            for e in hist {
                arr.append(["id": e.id, "host": e.host, "cmd": e.cmd])
            }
        }
        let d = try? JSONSerialization.data(withJSONObject: arr)
        return (d.flatMap { String(data: $0, encoding: .utf8) } ?? "[]")
    }
}

/// prototype .snippet-card：白卡 radius 10，hover 边框 cardHover；
/// sc-title（13.5 w600 + scope tag + 行内编辑/删除）+ sc-code
/// （Menlo 12 text2，subtle 底 radius 7，pre-wrap）。整卡点击发送。
final class SnippetCard: ScopedToolTipView {
    var onSend: (() -> Void)?
    var onEdit: (() -> Void)?
    var onDelete: (() -> Void)?
    let editBtn = VIconBtn(icon: "wand", role: .snippet)
    let delBtn = VIconBtn(icon: "trash", kind: .del, role: .snippet)
    private var hovered = false
    private var pressOrigin: NSPoint?
    private weak var pressWindow: NSWindow?
    private var spaceArmed = false
    override var acceptsFirstResponder: Bool { true }

    init(title: String, body: String, scope: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.hbBg = "card"
        layer?.masksToBounds = false
        vApplySurfaceShadow(self)
        restyleBorder()
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited,
                                   .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
        let stack = VFlippedStack()
        stack.orientation = .vertical
        stack.spacing = 8
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 15, left: 17,
                                        bottom: 15, right: 17)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        let head = NSStackView()
        head.setAccessibilityIdentifier("snippet-card-heading")
        head.orientation = .horizontal
        head.alignment = .centerY
        head.spacing = 8
        let tl = vLabel(title, bold: true)
        tl.font = .systemFont(ofSize: 13.5, weight: .semibold)
        tl.lineBreakMode = .byTruncatingTail
        tl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        head.addArrangedSubview(tl)
        let tag = hbTagLabel(scope)
        head.addArrangedSubview(tag)
        // The reference's empty span contributes two 8pt gaps, no flex width.
        head.setCustomSpacing(16, after: tag)
        editBtn.toolTip = L("编辑")
        editBtn.onTap = { [weak self] in self?.onEdit?() }
        head.addArrangedSubview(editBtn)
        delBtn.toolTip = L("删除")
        delBtn.onTap = { [weak self] in self?.onDelete?() }
        head.addArrangedSubview(delBtn)
        for button in [editBtn, delBtn] {
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 29),
                button.heightAnchor.constraint(equalToConstant: 29),
            ])
        }
        let trailingSpace = NSView()
        trailingSpace.setContentHuggingPriority(.init(1), for: .horizontal)
        trailingSpace.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        head.addArrangedSubview(trailingSpace)
        head.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(head)
        head.widthAnchor.constraint(
            equalTo: stack.widthAnchor, constant: -34).isActive = true
        let code = NSView()
        code.setAccessibilityIdentifier("snippet-code-box")
        code.wantsLayer = true
        code.layer?.cornerRadius = 7
        code.layer?.hbBg = "subtle"
        let mono = NSFont(name: "Menlo", size: 12) ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
        let cl = vWrappedLabel(body, font: mono, token: "text2")
        let codeText = NSMutableAttributedString(attributedString: vSystemText(body, font: mono,
            fallbackFont: NSFont(name: "PingFangSC-Regular", size: 12) ?? mono))
        // Normal line boxes follow each line's actual glyph runs. A CJK run
        // must not use AppKit's hidden UI fallback or enlarge every Latin line.
        let codeParagraph = NSMutableParagraphStyle()
        codeParagraph.lineBreakMode = .byWordWrapping
        codeText.addAttribute(.paragraphStyle, value: codeParagraph, range: NSRange(location: 0, length: codeText.length))
        cl.attributedStringValue = codeText
        cl.hbText = "text2"
        cl.setAccessibilityIdentifier("snippet-code")
        cl.translatesAutoresizingMaskIntoConstraints = false
        code.addSubview(cl)
        NSLayoutConstraint.activate([
            cl.topAnchor.constraint(equalTo: code.topAnchor, constant: 8),
            cl.leadingAnchor.constraint(equalTo: code.leadingAnchor,
                                        constant: 11),
            cl.trailingAnchor.constraint(equalTo: code.trailingAnchor,
                                         constant: -11),
            cl.bottomAnchor.constraint(equalTo: code.bottomAnchor,
                                       constant: -8),
        ])
        code.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(code)
        code.widthAnchor.constraint(
            equalTo: stack.widthAnchor, constant: -34).isActive = true
        toolTip = L("点击发送到当前终端")
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        layer?.masksToBounds = false
        vUpdateSurfaceShadow(self, radius: 10)
    }
    override func mouseEntered(with e: NSEvent) {
        hovered = true; restyleBorder()
    }
    override func mouseExited(with e: NSEvent) {
        hovered = false; restyleBorder()
    }
    override func mouseDown(with e: NSEvent) {
        guard let window, !isHiddenOrHasHiddenAncestor else { return }
        window.makeFirstResponder(self)
        pressOrigin = e.locationInWindow; pressWindow = window
    }
    override func mouseDragged(with e: NSEvent) {
        guard let origin = pressOrigin else { return }
        if hypot(e.locationInWindow.x-origin.x, e.locationInWindow.y-origin.y) > 3 {
            pressOrigin = nil; pressWindow = nil
        }
    }
    override func mouseUp(with e: NSEvent) {
        let activate = pressOrigin != nil && pressWindow === window && window != nil
            && !isHiddenOrHasHiddenAncestor && bounds.contains(convert(e.locationInWindow, from: nil))
        pressOrigin = nil; pressWindow = nil
        if activate { onSend?() }
    }
    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              [36, 76, 49].contains(event.keyCode) else { super.keyDown(with: event); return }
        guard !event.isARepeat, window?.firstResponder === self, !isHiddenOrHasHiddenAncestor else { return }
        if event.keyCode == 49 { spaceArmed = true }
        else { onSend?() }
    }
    override func keyUp(with event: NSEvent) {
        guard event.keyCode == 49 else { super.keyUp(with: event); return }
        let activate = spaceArmed && window?.firstResponder === self && !isHiddenOrHasHiddenAncestor
            && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        spaceArmed = false
        if activate { onSend?() }
    }
    override func resignFirstResponder() -> Bool {
        spaceArmed = false
        return super.resignFirstResponder()
    }
    override func viewDidHide() {
        super.viewDidHide(); pressOrigin = nil; pressWindow = nil; spaceArmed = false
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); pressOrigin = nil; pressWindow = nil; spaceArmed = false
    }
    override func accessibilityPerformPress() -> Bool {
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return false }
        onSend?(); return true
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        restyleBorder()
    }
    private func restyleBorder() {
        layer?.hbBorderResolver = { [weak self] in
            guard let self, self.hovered else {
                return Theme.c("cardBorder").color.cgColor
            }
            return Theme.cardHover.color.cgColor
        }
    }
}
