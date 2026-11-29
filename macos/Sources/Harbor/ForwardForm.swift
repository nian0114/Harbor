import AppKit
import CHarbor
import HarborKit

/// FR-06：原型 .field/.field-row 布局，保留实际转发校验和保存动作。
/// Dynamic 隐藏目标；等效命令可展开；冲突预检仍为300ms防抖及保存时复查。
final class ForwardForm: NSView, NSTextFieldDelegate {
    /// (start, obj)：保存交出 vault 对象（未 put）；取消 obj=nil。
    var onDone: ((Bool, OpaquePointer?) -> Void)?
    private var objectID: String?           // Page reloads may free all borrowed objects.
    private var kind: FwdKit.Kind = .local
    private var conflict = false
    private var probeTimer: Timer?
    private var viaIds: [String] = []

    private let kindDD = NSPopUpButton()
    private let col = VFlippedStack()
    private let explain = NSTextField(wrappingLabelWithString: "")
    private let bindE = NSTextField()
    private let portE = NSTextField()
    private let destE = NSTextField()
    private let dportE = NSTextField()
    private var destRow: NSStackView!
    private let viaDD = NSPopUpButton()
    private let hintL = NSTextField(wrappingLabelWithString: "")
    private let cmdL = NSTextField(wrappingLabelWithString: "")
    private let autoSw = VSwitch(frame: .zero)
    private let errL = NSTextField(wrappingLabelWithString: "")
    private var saveBtn: HBtn!
    private var saveStartBtn: HBtn!
    private let footer = NSStackView()
    private let commandDetails = VFlippedStack()
    private let commandToggle = HBtn(L("等效命令"), style: .ghost, sm: true, icon: "chevron-r")

    override init(frame f: NSRect) {
        super.init(frame: f)
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = ModalLayout.bodySpacing
        col.detachesHiddenViews = true
        col.translatesAutoresizingMaskIntoConstraints = false
        addSubview(col)
        NSLayoutConstraint.activate([
            col.widthAnchor.constraint(equalTo: widthAnchor),
            col.leadingAnchor.constraint(equalTo: leadingAnchor),
            col.topAnchor.constraint(equalTo: topAnchor),
            col.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        func append(_ view: NSView) {
            view.translatesAutoresizingMaskIntoConstraints = false
            col.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
        }
        func field(_ title: String, _ control: NSControl, id: String,
                   placeholder: String? = nil) -> NSView {
            control.setAccessibilityIdentifier(id)
            control.setAccessibilityLabel(title)
            if let text = control as? NSTextField { text.delegate = self }
            let stack = VFlippedStack()
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 5
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            label.hbText = "text2"
            label.setAccessibilityIdentifier(id + "-label")
            stack.addArrangedSubview(label)
            let box = formField(control, placeholder: placeholder)
            box.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(box)
            box.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            return stack
        }
        func pair(_ left: NSView, _ right: NSView) -> NSStackView {
            let row = NSStackView(views: [left, right])
            row.orientation = .horizontal
            row.alignment = .top
            row.distribution = .fillEqually
            row.spacing = 12
            return row
        }

        kindDD.addItems(withTitles: [FwdKit.Kind.local.label, FwdKit.Kind.remote.label,
                                     FwdKit.Kind.dynamic.label])
        kindDD.target = self
        kindDD.action = #selector(onKind)
        append(field(L("类型"), kindDD, id: "fwdf-kind"))
        append(pair(field(L("绑定地址"), bindE, id: "fwdf-bind", placeholder: "127.0.0.1"),
                    field(L("端口"), portE, id: "fwdf-port", placeholder: "15432")))
        destRow = pair(field(L("目标地址"), destE, id: "fwdf-dest", placeholder: "db.internal"),
                       field(L("目标端口"), dportE, id: "fwdf-dport", placeholder: "5432"))
        append(destRow)
        bindE.stringValue = "127.0.0.1"
        portE.stringValue = "15432"
        destE.stringValue = "db.internal"
        dportE.stringValue = "5432"
        append(field(L("经由 SSH 主机"), viaDD, id: "fwdf-via"))
        reloadHosts()
        viaDD.target = self
        viaDD.action = #selector(onVia)

        hintL.font = .systemFont(ofSize: 11.5)
        hintL.hbText = "amber"
        hintL.isHidden = true
        append(hintL)
        errL.font = .systemFont(ofSize: 11.5)
        errL.hbText = "pillErrFg"
        errL.setAccessibilityIdentifier("fwdf-err")
        errL.isHidden = true
        append(errL)

        let autoLabel = NSTextField(labelWithString: L("随主机连接自动启动"))
        autoLabel.font = .systemFont(ofSize: 13)
        autoLabel.hbText = "text"
        autoLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        autoSw.setAccessibilityIdentifier("fwdf-auto")
        autoSw.setAccessibilityLabel(L("随主机连接自动启动"))
        autoSw.toolTip = L("该 SSH 主机连上时自动拉起此规则")
        let autoRow = NSStackView(views: [autoLabel, NSView(), autoSw])
        autoRow.orientation = .horizontal
        autoRow.alignment = .centerY
        autoRow.spacing = 10
        autoSw.widthAnchor.constraint(equalToConstant: 38).isActive = true
        autoSw.heightAnchor.constraint(equalToConstant: 22).isActive = true
        append(autoRow)

        // Keep the real command/explanation available without competing with
        // the primary fields. Expanding never resets the draft or validation.
        commandToggle.setAccessibilityIdentifier("fwdf-command-toggle")
        commandToggle.onTap = { [weak self] in self?.toggleCommand() }
        commandToggle.heightAnchor.constraint(equalToConstant: 26).isActive = true
        col.addArrangedSubview(commandToggle)
        commandDetails.orientation = .vertical
        commandDetails.alignment = .leading
        commandDetails.spacing = 6
        commandDetails.isHidden = true
        explain.font = .systemFont(ofSize: 11.5)
        explain.hbText = "text3"
        cmdL.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        cmdL.hbText = "text2"
        cmdL.isSelectable = true
        cmdL.setAccessibilityIdentifier("fwdf-cmd")
        for label in [explain, cmdL] {
            label.translatesAutoresizingMaskIntoConstraints = false
            commandDetails.addArrangedSubview(label)
            label.widthAnchor.constraint(equalTo: commandDetails.widthAnchor).isActive = true
        }
        append(commandDetails)

        footer.orientation = .horizontal
        footer.spacing = 9
        func button(_ title: String, id: String, action: Selector,
                    style: HBtn.Style = .gray) -> HBtn {
            let button = HBtn(title, style: style)
            button.target = self
            button.action = action
            button.setAccessibilityIdentifier(id)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: max(72, button.intrinsicContentSize.width + 28)).isActive = true
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
            footer.addArrangedSubview(button)
            return button
        }
        _ = button(L("取消"), id: "fwdf-cancel", action: #selector(onCancel))
        saveBtn = button(L("保存"), id: "fwdf-save", action: #selector(onSave))
        saveStartBtn = button(L("保存并启动"), id: "fwdf-savestart", action: #selector(onSaveStart), style: .primary)
        saveStartBtn.keyEquivalent = "\r"
        saveStartBtn.keyEquivalentModifierMask = []
        onKind()
        NotificationCenter.default.addObserver(self, selector: #selector(hostsChanged(_:)),
            name: .hbVaultChanged, object: nil)
    }
    /// The shared modal owns the title, scrolling viewport and fixed footer.
    func install(in modal: HModal) {
        modal.addBody(self)
        for button in footer.arrangedSubviews.compactMap({ $0 as? HBtn }) {
            footer.removeArrangedSubview(button)
            button.removeFromSuperview()
            modal.foot.addArrangedSubview(button)
        }
    }
    private func reflow() {
        needsLayout = true
        (window as? ModalWindow)?.refit()
    }
    private func toggleCommand() {
        commandDetails.isHidden.toggle()
        commandToggle.icon = commandDetails.isHidden ? "chevron-r" : "chevron-d"
        reflow()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { probeTimer?.invalidate() }

    // ---------- hosts ----------
    private func reloadHosts() {
        let selected = viaId()
        viaDD.removeAllItems()
        viaIds = []
        viaDD.addItem(withTitle: L("选择主机…"))
        viaIds.append("")
        let store = HostStore()
        store.reload()
        for host in store.hosts where HostRoutes.isSSH(host) {
            let user = host.user.isEmpty ? NSUserName() : host.user
            viaDD.addItem(withTitle: user + "@" + host.label)
            viaIds.append(host.id)
        }
        if let selected, let index = viaIds.firstIndex(of: selected) { viaDD.selectItem(at: index) }
    }
    @objc private func hostsChanged(_ notification: Notification) {
        guard notification.userInfo?["type"] as? String == "host" else { return }
        reloadHosts()
        refreshCmd()
        doProbe()
    }
    private func carrierError() -> String? {
        guard let id = viaId() else { return L("请选择经由 SSH 主机") }
        let store = HostStore()
        store.reload()
        return HostRoutes.validate([id], targetID: nil, hosts: store.hosts) == nil
            ? nil : L("经由主机须为可用的 SSH 主机")
    }

    // ---------- 编辑填充 ----------
    func fill(_ o: OpaquePointer) {
        objectID = hb_obj_id(o).str
        let ks = hb_obj_get_str(o, "kind").str
        kind = FwdKit.Kind(rawValue: ks) ?? .local
        kindDD.selectItem(at: kind == .local ? 0 : kind == .remote ? 1 : 2)
        bindE.stringValue = hb_obj_get_str(o, "bind_addr").str
        let bp = hb_obj_get_int(o, "bind_port", 0)
        portE.stringValue = bp > 0 ? "\(bp)" : ""
        destE.stringValue = hb_obj_get_str(o, "dest_addr").str
        let dp = hb_obj_get_int(o, "dest_port", 0)
        dportE.stringValue = dp > 0 ? "\(dp)" : ""
        let vid = hb_obj_get_str(o, "via").str
        if let i = viaIds.firstIndex(of: vid) {
            viaDD.selectItem(at: i)
        }
        autoSw.setOn(hb_obj_get_bool(o, "autostart", false))
        onKind()
    }

    // ---------- 取值 ----------
    private func bindAddr() -> String {
        let s = bindE.stringValue.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "127.0.0.1" : s
    }
    private func bindPort() -> Int {
        Int(portE.stringValue.trimmingCharacters(in: .whitespaces)) ?? 0
    }
    private func destAddr() -> String {
        destE.stringValue.trimmingCharacters(in: .whitespaces)
    }
    private func destPort() -> Int {
        Int(dportE.stringValue.trimmingCharacters(in: .whitespaces)) ?? 0
    }
    private func viaId() -> String? {
        let i = viaDD.indexOfSelectedItem
        guard i >= 0 && i < viaIds.count, !viaIds[i].isEmpty
        else { return nil }
        return viaIds[i]
    }

    // ---------- 刷新 ----------
    @objc private func onKind() {
        kind = kindDD.indexOfSelectedItem == 0 ? .local :
               kindDD.indexOfSelectedItem == 1 ? .remote : .dynamic
        explain.stringValue = kind.explain
        destRow.isHidden = kind == .dynamic
        scheduleProbe()
        refreshCmd()
        refreshHints()
        reflow()
    }
    @objc private func onVia() { refreshCmd(); doProbe() }
    func controlTextDidChange(_ n: Notification) {
        scheduleProbe()
        refreshCmd()
        refreshHints()
    }
    private func refreshHints() {
        hintL.stringValue = FwdKit.hint(kind: kind,
            bindAddr: bindAddr(), bindPort: bindPort()) ?? ""
        hintL.isHidden = hintL.stringValue.isEmpty
        reflow()
    }
    private func refreshCmd() {
        var user: String?, addr: String?, port = 22, jumps: String?
        if let vid = viaId(),
           let h = Vault.shared.get(vid), !hb_obj_tombstone(h) {
            user = hb_obj_get_str(h, "user").str
            if user?.isEmpty == true { user = nil }
            addr = hb_obj_get_str(h, "address").str
            if addr?.isEmpty == true {
                addr = hb_obj_get_str(h, "name").str
            }
            if addr?.isEmpty == true { addr = nil }
            port = Int(hb_obj_get_int(h, "port", 22))
            var names: [String] = []
            var jids: UnsafeMutablePointer<UnsafePointer<CChar>?>?
            let nj = hb_obj_get_strv(h, "jump", &jids)
            for i in 0..<nj {
                if let j = jids?[i],
                   let jh = Vault.shared.get(String(cString: j)),
                   !hb_obj_tombstone(jh) {
                    var nm = hb_obj_get_str(jh, "name").str
                    if nm.isEmpty {
                        nm = hb_obj_get_str(jh, "address").str
                    }
                    names.append(nm.isEmpty ? String(cString: j) : nm)
                    hb_obj_free(jh)
                } else if let j = jids?[i] {
                    names.append(String(cString: j))
                }
            }
            if let jids { free(jids) }
            jumps = names.isEmpty ? nil : names.joined(separator: ",")
            hb_obj_free(h)
        }
        cmdL.stringValue = FwdKit.cmdPreview(kind: kind,
            bindAddr: bindAddr(), bindPort: bindPort(),
            destAddr: destAddr(), destPort: destPort(),
            user: user, hostAddr: addr, hostPort: port, jumps: jumps)
    }

    // ---------- 冲突预检（linux do_probe + rule_conflict）----------
    private func setPortErr(_ msg: String?) {
        let carrier = carrierError()
        showError(msg ?? carrier ?? "")
        conflict = msg != nil
        saveBtn.isEnabled = !conflict && carrier == nil
        saveStartBtn.isEnabled = !conflict && carrier == nil
    }
    private func scheduleProbe() {
        probeTimer?.invalidate()
        probeTimer = Timer.scheduledTimer(withTimeInterval: 0.3,
            repeats: false) { [weak self] _ in self?.doProbe() }
    }
    private func portHeldBySelf() -> Bool {
        guard let objectID, let obj = Vault.shared.get(objectID) else { return false }
        defer { hb_obj_free(obj) }
        let st = ForwardMgr.shared.status(objectID)
        guard st.state == .listening || st.state == .connecting ||
              st.state == .reconnecting else { return false }
        let sa = hb_obj_get_str(obj, "bind_addr").str
        return (sa.isEmpty ? "127.0.0.1" : sa) == bindAddr() &&
               Int(hb_obj_get_int(obj, "bind_port", 0)) == bindPort()
    }
    private func doProbe() {
        let addr = bindAddr()
        let port = bindPort()
        if !FwdKit.addrOk(addr) {
            setPortErr(L("绑定地址必须是数字 IP（IPv4/IPv6）或 localhost"))
            return
        }
        if port < 1 || port > 65535 {
            setPortErr(L("端口必须在 1–65535"))
            return
        }
        if kind == .remote || portHeldBySelf() {
            setPortErr(nil)
            return
        }
        /* 其它已存 local/dynamic 规则同端口（通配地址视为重叠） */
        let selfId = objectID
        for o in Vault.shared.list("forward") {
            defer { hb_obj_free(o) }
            if hb_obj_id(o).str == selfId { continue }
            if hb_obj_get_str(o, "kind").str == "remote" { continue }
            if Int(hb_obj_get_int(o, "bind_port", 0)) != port { continue }
            let oa = hb_obj_get_str(o, "bind_addr").str
            let oaN = oa.isEmpty ? "127.0.0.1" : oa
            if FwdKit.isWildcard(addr) || FwdKit.isWildcard(oaN) ||
               oaN == addr {
                setPortErr(L("端口 %d 已被另一条转发规则占用（%@:%d）")
                    .fmt(port, oaN,
                         Int(hb_obj_get_int(o, "bind_port", 0))))
                return
            }
        }
        var err: UnsafeMutablePointer<CChar>?
        if hb_pf_probe_bind(addr, Int32(port), &err) != HB_OK {
            setPortErr(err.map { String(cString: $0) } ?? L("端口不可用"))
            if let err { free(err) }
            return
        }
        if let err { free(err) }
        setPortErr(nil)
    }

    // ---------- 保存 ----------
    private func showError(_ message: String) {
        errL.stringValue = message
        errL.isHidden = message.isEmpty
        reflow()
    }
    func reportSaveFailure() { showError(L("保存转发规则失败，请重试")) }
    private func doSave(_ start: Bool) {
        probeTimer?.invalidate(); probeTimer = nil
        doProbe()                       /* 保存时复查（linux 同） */
        if conflict { return }          /* 行内红字已给出 */
        if let error = carrierError() { showError(error); return }
        if let msg = FwdKit.validate(kind: kind, bindAddr: bindAddr(),
            bindPort: bindPort(), destAddr: destAddr(),
            destPort: destPort(), viaSet: viaId() != nil) {
            showError(msg)              /* 显示但不冻结保存键 */
            return
        }
        guard let onDone else { return }
        let o: OpaquePointer
        if let objectID {
            guard let current = Vault.shared.get(objectID) else {
                showError(L("转发规则不存在或已删除")); return
            }
            guard !hb_obj_tombstone(current) else {
                hb_obj_free(current)
                showError(L("转发规则不存在或已删除")); return
            }
            o = current
        } else {
            guard let created = Vault.shared.newObj("forward") else { return }
            o = created
            hb_obj_set_int(o, "order",
                           Int64(Date().timeIntervalSince1970))
            hb_obj_set_bool(o, "enabled", false)
        }
        hb_obj_set_str(o, "kind", kind.rawValue)
        hb_obj_set_str(o, "bind_addr", bindAddr())
        hb_obj_set_int(o, "bind_port", Int64(bindPort()))
        if kind == .dynamic {
            hb_obj_set_str(o, "dest_addr",
                           nil as UnsafePointer<CChar>?)
            hb_obj_set_int(o, "dest_port", 0)
        } else {
            hb_obj_set_str(o, "dest_addr", destAddr())
            hb_obj_set_int(o, "dest_port", Int64(destPort()))
        }
        if let vid = viaId() {
            hb_obj_set_str(o, "via", vid)
        } else {
            hb_obj_set_str(o, "via", nil as UnsafePointer<CChar>?)
        }
        hb_obj_set_bool(o, "autostart", autoSw.isOn)
        onDone(start, o)
    }
    @objc private func onSave() { doSave(false) }
    @objc private func onSaveStart() { doSave(true) }
    @objc private func onCancel() { onDone?(false, nil) }
}
