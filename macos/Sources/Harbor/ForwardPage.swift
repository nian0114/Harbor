import AppKit
import CHarbor
import HarborKit

/// FR-06 Vault「端口转发」页 —— 对齐 prototype forwardingView：
/// 工具栏（新建分裂键 + ▾ 菜单 + 搜索），白卡片表格 = 类型 tag |
/// 监听 | 目标 | 经由 | 流量 | 状态 pill | 开关/编辑/删除；双击编辑，
/// 删除确认 + 9s 撤销；表下 hintbox。mgr "changed" 单行刷新
/// （STATS ≤1/s 不重建）。documentView 翻转坐标：内容少于视口贴顶。
private final class FlippedStack: NSStackView {
    override var isFlipped: Bool { true }
}

final class ForwardPage: NSView {
    private var objs: [OpaquePointer] = []        // "forward" 对象（owned）
    private var filtered: [OpaquePointer]?
    private var rowsBox: FlippedStack!
    private var card: VCard!
    private var rows: [FwdRow] = []
    private var search: VField!
    private var vaultObs: NSObjectProtocol?
    private var tick: Timer?
    private let mgr = ForwardMgr.shared

    override init(frame f: NSRect) {
        super.init(frame: f)
        wantsLayer = true
        layer?.hbBg = "content"
        buildBar()
        let scroll = NSScrollView()
        vConfigurePageScrolling(scroll)
        scroll.drawsBackground = false
        scroll.frame = VaultToolbarLayout.scrollFrame(in: bounds)
        scroll.autoresizingMask = [.width, .height]
        rowsBox = FlippedStack()
        rowsBox.orientation = .vertical
        rowsBox.spacing = 14
        rowsBox.alignment = .leading
        rowsBox.edgeInsets = NSEdgeInsets(top: 4, left: 18,
                                          bottom: 20, right: 18)
        rowsBox.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = rowsBox
        rowsBox.widthAnchor.constraint(
            equalTo: scroll.contentView.widthAnchor).isActive = true
        addSubview(scroll)
        card = VCard()
        card.translatesAutoresizingMaskIntoConstraints = false
        rowsBox.addArrangedSubview(card)
        card.widthAnchor.constraint(
            equalTo: rowsBox.widthAnchor, constant: -36).isActive = true
        let hint = vHintBox(L("VNC / RDP 主机勾选「SSH 隧道」后会自动创建临时本地规则：本机随机端口 → 服务器回环 127.0.0.1:3389/5901，桌面会话关闭即拆除（FR-07）。"))
        hint.translatesAutoresizingMaskIntoConstraints = false
        rowsBox.addArrangedSubview(hint)
        hint.widthAnchor.constraint(
            equalTo: rowsBox.widthAnchor, constant: -36).isActive = true
        mgr.onChange = { [weak self] id in self?.onMgrChange(id) }
        vaultObs = NotificationCenter.default.addObserver(
            forName: .hbVaultChanged, object: nil, queue: .main)
        { [weak self] n in
            let t = n.userInfo?["type"] as? String
            if t == "forward" || t == "host" { self?.fillRows() }
        }
        fillRows()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        mgr.onChange = nil
        if let o = vaultObs {
            NotificationCenter.default.removeObserver(o)
        }
        freeObjs()
        tick?.invalidate()
    }
    private func freeObjs() {
        objs.forEach { hb_obj_free($0) }
        objs = []
    }

    // ---------- 工具栏 ----------
    private func buildBar() {
        let split = VSplit(L("新建转发"), icon: "plus")
        split.main.onTap = { [weak self] in self?.onNew() }
        split.entries = [
            VMenuEntry(L("新建规则")) { [weak self] in self?.onNew() },
            VMenuEntry(L("全部启动")) { [weak self] in
                self?.onStartAll()
            },
            VMenuEntry(L("全部停止")) { [weak self] in
                self?.onStopAll()
            },
            VMenuEntry(L("导出规则 JSON")) { [weak self] in
                self?.onExport()
            },
        ]
        split.size()
        split.frame.origin = NSPoint(x: 18,
            y: VaultToolbarLayout.controlY(height: split.frame.height, in: bounds))
        split.autoresizingMask = [.minYMargin]
        split.main.setAccessibilityIdentifier("fwd-new")
        split.dd.setAccessibilityIdentifier("fwd-menu")
        addSubview(split)
        search = VField(placeholder: L("搜索监听 / 目标 / 主机…"),
                        width: 240)
        search.frame.origin = NSPoint(x: bounds.width - 258,
            y: VaultToolbarLayout.controlY(height: search.frame.height, in: bounds))
        search.autoresizingMask = [.minXMargin, .minYMargin]
        search.onChange = { [weak self] in self?.fillRows() }
        search.entry.setAccessibilityIdentifier("fwd-search")
        addSubview(search)
    }
    private func makeHeader() -> NSView {
        let headerLabel: (String) -> NSTextField = { text in
            let label = vLabel(text, head: true)
            // The compact prototype wraps this header. Keep the native title
            // readable when the forwarding table compresses its text columns.
            label.maximumNumberOfLines = 2
            label.lineBreakMode = .byWordWrapping
            label.cell?.usesSingleLineMode = false
            label.cell?.wraps = true
            return label
        }
        let row = ForwardTableRow(contents: [L("类型"), L("监听"), L("目标"),
            L("经由 SSH 主机"), L("流量"), L("状态"), ""].map(headerLabel), isHeader: true)
        row.setAccessibilityIdentifier("fwd-header")
        return row
    }

    // ---------- 行 ----------
    private final class FwdRow: NSObject {
        let id: String
        weak var page: ForwardPage?
        let view = ForwardTableRow()
        let tag = hbTagLabel("")
        let bind = vLabel("", mono: true)
        let dest = vLabel("", mono: true)
        let via = vLabel("")
        let traffic = vLabel("—")
        let pill = VPill("", kind: .off)
        let sw = VSwitch()
        var swHold = false
        init(id: String, page: ForwardPage) {
            self.id = id; self.page = page
        }
    }

    private func buildRow(_ o: OpaquePointer) -> FwdRow {
        let id = hb_obj_id(o).str
        let r = FwdRow(id: id, page: self)
        let ks = hb_obj_get_str(o, "kind").str
        let kind = FwdKit.Kind(rawValue: ks) ?? .local
        r.tag.stringValue = kind.tag
        r.view.setAccessibilityIdentifier("fwd-row-" + id)
        r.bind.font = vCodeFont()
        r.dest.font = vCodeFont()
        r.bind.setAccessibilityIdentifier("fwd-bind-" + id)
        r.dest.setAccessibilityIdentifier("fwd-dest-" + id)
        r.bind.stringValue = FwdKit.bindText(kind: kind,
            addr: hb_obj_get_str(o, "bind_addr").str,
            port: Int(hb_obj_get_int(o, "bind_port", 0)))
        r.dest.stringValue = FwdKit.destText(kind: kind,
            addr: hb_obj_get_str(o, "dest_addr").str,
            port: Int(hb_obj_get_int(o, "dest_port", 0)))
        r.via.stringValue = viaText(hb_obj_get_str(o, "via").str)
        let act = NSStackView()
        act.orientation = .horizontal
        act.spacing = 6
        r.sw.target = self
        r.sw.action = #selector(onSw(_:))
        r.sw.setAccessibilityIdentifier("fwd-sw-\(id)")
        act.addArrangedSubview(r.sw)
        let eb = VIconBtn(icon: "wand", role: .table)
        eb.toolTip = L("编辑")
        eb.onTap = { [weak self] in
            guard let self,
                  let o = self.objs.first(where: {
                      hb_obj_id($0).str == id }) else { return }
            self.openForm(obj: o)
        }
        eb.setAccessibilityIdentifier("fwd-edit-\(id)")
        act.addArrangedSubview(eb)
        let db = VIconBtn(icon: "trash", kind: .del, role: .table)
        db.toolTip = L("删除规则")
        db.onTap = { [weak self] in self?.delRule(id) }
        db.setAccessibilityIdentifier("fwd-del-\(id)")
        act.addArrangedSubview(db)
        act.widthAnchor.constraint(equalToConstant: 102).isActive = true
        act.heightAnchor.constraint(equalToConstant: 26).isActive = true
        r.sw.widthAnchor.constraint(equalToConstant: 38).isActive = true
        r.sw.heightAnchor.constraint(equalToConstant: 22).isActive = true
        for button in [eb, db] {
            button.widthAnchor.constraint(equalToConstant: 26).isActive = true
            button.heightAnchor.constraint(equalToConstant: 26).isActive = true
        }
        act.alignment = .centerY
        r.view.setContents([r.tag, r.bind, r.dest, r.via, r.traffic, r.pill, act])
        // 双击编辑：行空白区手势
        let g = NSClickGestureRecognizer(target: self,
                                         action: #selector(onDbl(_:)))
        g.numberOfClicksRequired = 2
        g.delaysPrimaryMouseButtonEvents = false
        r.view.addGestureRecognizer(g)
        return r
    }

    private func viaText(_ via: String) -> String {
        if via.isEmpty { return L("（未设置）") }
        if let h = Vault.shared.get(via), !hb_obj_tombstone(h) {
            let nm = hb_obj_get_str(h, "name").str
            hb_obj_free(h)
            return nm.isEmpty ? via : nm
        }
        return L("（已删除）")
    }

    // ---------- 刷新 ----------
    private func updateRow(_ r: FwdRow) {
        let st = mgr.status(r.id)
        if let o = objs.first(where: { hb_obj_id($0).str == r.id }),
           let kind = FwdKit.Kind(rawValue:
                hb_obj_get_str(o, "kind").str) {
            r.bind.stringValue = FwdKit.bindText(kind: kind,
                addr: hb_obj_get_str(o, "bind_addr").str,
                port: Int(hb_obj_get_int(o, "bind_port", 0)),
                actual: st.boundPort)
        }
        r.bind.toolTip = r.bind.stringValue
        r.traffic.stringValue = FwdKit.trafficText(
            running: st.state != .stopped, up: st.up, down: st.down,
            active: st.active)
        switch st.state {
        case .listening:
            r.pill.setText(L("监听中"), kind: .on)
            r.pill.toolTip = st.message
        case .connecting:
            r.pill.setText(L("连接中…"), kind: .run)
            r.pill.toolTip = nil
        case .reconnecting:
            r.pill.setText(L("断开 · %ds 后重连").fmt(st.retryInS),
                           kind: .wait)
            r.pill.toolTip = st.message ?? L("连接断开，自动重连中")
            ensureTick()
        case .failed:
            r.pill.setText(L("失败"), kind: .err)
            r.pill.toolTip = st.message ?? L("启动失败")
        case .stopped:
            r.pill.setText(L("已停止"), kind: .off)
            r.pill.toolTip = st.message
        }
        r.swHold = true
        r.sw.isOn = st.running
        r.swHold = false
    }
    /// 1s 倒计时 tick：只刷 RECONNECTING 行 pill 文本（linux tick_cb）。
    private func ensureTick() {
        if tick != nil { return }
        tick = Timer.scheduledTimer(withTimeInterval: 1,
                                    repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            var any = false
            for r in self.rows {
                let st = self.mgr.status(r.id)
                if st.state == .reconnecting {
                    r.pill.setText(
                        L("断开 · %ds 后重连").fmt(st.retryInS),
                        kind: .wait)
                    any = true
                }
            }
            if !any { t.invalidate(); self.tick = nil }
        }
    }
    private func onMgrChange(_ id: String?) {
        if let id {
            if let r = rows.first(where: { $0.id == id }) {
                updateRow(r)
            }
        } else {
            rows.forEach { updateRow($0) }
        }
        if rows.contains(where: {
            mgr.status($0.id).state == .reconnecting }) {
            ensureTick()
        }
    }
    private func match(_ o: OpaquePointer, _ q: String) -> Bool {
        if q.isEmpty { return true }
        let ks = hb_obj_get_str(o, "kind").str
        let kind = FwdKit.Kind(rawValue: ks) ?? .local
        let s = "\(ks) \(kind.tag) " +
            FwdKit.bindText(kind: kind,
                addr: hb_obj_get_str(o, "bind_addr").str,
                port: Int(hb_obj_get_int(o, "bind_port", 0))) + " " +
            FwdKit.destText(kind: kind,
                addr: hb_obj_get_str(o, "dest_addr").str,
                port: Int(hb_obj_get_int(o, "dest_port", 0))) + " " +
            viaText(hb_obj_get_str(o, "via").str)
        return s.lowercased().contains(q)
    }
    private func fillRows() {
        freeObjs()
        objs = Vault.shared.list("forward")
        objs.sort { hb_obj_get_int($0, "order", 0) <
                    hb_obj_get_int($1, "order", 0) }
        let q = search?.stringValue.trimmingCharacters(
            in: .whitespaces).lowercased() ?? ""
        filtered = objs.filter { match($0, q) }
        rows.removeAll()
        var views: [NSView] = []
        for o in filtered ?? [] {
            let r = buildRow(o)
            rows.append(r)
            views.append(r.view)
            updateRow(r)
        }
        if views.isEmpty {
            views = [vEmptyRow(objs.isEmpty && q.isEmpty
                ? L("还没有转发规则。点击「＋ 新建转发」创建第一条。")
                : L("无匹配规则"))]
        }
        for (index, row) in rows.enumerated() { row.view.isLast = index == rows.count-1 }
        card.fill(header: makeHeader(), rows: views)
    }

    // ---------- 动作 ----------
    @objc private func onSw(_ sw: VSwitch) {
        guard let r = rows.first(where: { $0.sw === sw }),
              !r.swHold else { return }
        if sw.isOn { mgr.start(r.id) } else { mgr.stop(r.id) }
    }
    @objc private func onDbl(_ g: NSClickGestureRecognizer) {
        guard let v = g.view as? ForwardTableRow,
              let r = rows.first(where: { $0.view === v }),
              let o = objs.first(where: { hb_obj_id($0).str == r.id })
        else { return }
        openForm(obj: o)
    }
    private func delRule(_ id: String) {
        guard let o = objs.first(where: { hb_obj_id($0).str == id })
        else { return }
        let kind = FwdKit.Kind(rawValue:
            hb_obj_get_str(o, "kind").str) ?? .local
        let desc = FwdKit.ruleDesc(kind: kind,
            bindAddr: hb_obj_get_str(o, "bind_addr").str,
            bindPort: Int(hb_obj_get_int(o, "bind_port", 0)),
            destAddr: hb_obj_get_str(o, "dest_addr").str,
            destPort: Int(hb_obj_get_int(o, "dest_port", 0)))
        let wasEnabled = hb_obj_get_bool(o, "enabled", false)
        let m = HModal(title: L("删除转发规则"), width: 420)
        let msg = NSTextField(wrappingLabelWithString: L("确定删除 %@？监听将立即停止。删除后 9 秒内可撤销。").fmt(desc))
        msg.font = .systemFont(ofSize: 13); msg.hbText = "text2"
        m.addBody(msg)
        m.addFootBtn(L("取消"), style: .gray, accept: false)
        m.addFootBtn(L("删除"), style: .danger, accept: true)
        m.present(kind: "fwd-del", in: window) { [weak self] ok in
            guard ok, let self else { return }
            DeletionFeedback.delete(id: id, type: "forward", title: desc, from: self,
                onDeleted: { self.mgr.stop(id) },
                onUndo: { [manager = self.mgr] in if wasEnabled { manager.start(id) } },
                didChange: { [weak self] in self?.fillRows() })
        }
    }
    private func showToast(_ t: SftpToast) {
        OperationFeedback.show(t, from: self)
    }

    @objc private func onNew() { openForm(obj: nil) }
    @objc private func onStartAll() {
        mgr.performBatch(ids: objs.map { hb_obj_id($0).str }, starting: true, from: self)
    }
    @objc private func onStopAll() {
        mgr.performBatch(ids: objs.map { hb_obj_id($0).str }, starting: false, from: self)
    }
    @objc private func onExport() { exportJSON() }
    func exportJSON(path: String? = nil) {
        VaultFileActions.export(.forwards, from: self, path: path)
    }
    private func openForm(obj: OpaquePointer?) {
        guard let w = window else { return }
        let modal = HModal(title: obj == nil ? L("新建转发") : L("编辑转发"), icon: "fwd", iconSize: 13)
        let form = ForwardForm(frame: .zero)
        form.install(in: modal)
        if let obj { form.fill(obj) }
        form.onDone = { [weak modal, weak form] start, out in
            guard let out else { modal?.dismiss(false); return }
            defer { hb_obj_free(out) }
            guard let vault = Vault.shared.vault, hb_vault_put(vault, out) == HB_OK else {
                form?.reportSaveFailure()
                return
            }
            if start { ForwardMgr.shared.start(hb_obj_id(out).str) }
            modal?.dismiss(true)
        }
        modal.present(kind: "forward-form", in: w) { _ in }
    }

    // ---------- dev ----------
    var devState: String {
        var s = "rules=\(objs.count) shown=\(filtered?.count ?? 0)\n"
        for o in filtered ?? objs {
            let id = hb_obj_id(o).str
            let st = mgr.status(id)
            s += "\(id): \(hb_obj_get_str(o, "kind").str) " +
                 "bind=\(hb_obj_get_str(o, "bind_addr").str):" +
                 "\(hb_obj_get_int(o, "bind_port", 0)) " +
                 "dest=\(hb_obj_get_str(o, "dest_addr").str):" +
                 "\(hb_obj_get_int(o, "dest_port", 0)) " +
                 "via=\(hb_obj_get_str(o, "via").str) " +
                 "en=\(hb_obj_get_bool(o, "enabled", false) ? 1 : 0) " +
                 "auto=\(hb_obj_get_bool(o, "autostart", false) ? 1 : 0) " +
                 "state=\(st.state) port=\(st.boundPort) " +
                 "up=\(st.up) down=\(st.down) act=\(st.active) " +
                 "retry=\(st.retryInS) " +
                 "msg=\(st.message ?? "-")\n"
        }
        return s
    }
    func devSwitch(_ id: String, _ on: Bool) {
        if on { mgr.start(id) } else { mgr.stop(id) }
    }
    func devOpenForm(_ id: String?) {
        if let id,
           let o = objs.first(where: { hb_obj_id($0).str == id }) {
            openForm(obj: o)
        } else { openForm(obj: nil) }
    }
}
