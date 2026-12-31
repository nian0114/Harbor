import AppKit
import CHarbor
import HarborKit

// Objective-C association keys are pointer identities, not string values.
// A temporary UTF-8 pointer from a String literal is not a stable key.
private enum AccountActionKey {
    static var context: UInt8 = 0
    static var words: UInt8 = 0
    static var oldPassword: UInt8 = 0
    static var text: UInt8 = 0
    static var code: UInt8 = 0
    static var sheet: UInt8 = 0
}

/// M6 账户页（FR-11）——对齐 linux/src/hb-account-view.c。
/// 未登录：登录卡（邮箱/密码/TOTP/错误行 + 注册/恢复）；服务器独立配置。
/// 已登录：E2EE 横幅 + 账号卡 + 设备卡 + 同步范围卡 + 冲突卡列表。
final class AccountPage: NSView {
    private let svc = SyncService.shared
    private var obs: NSObjectProtocol?

    // 未登录表单
    private var emE = NSTextField()
    private var pwE = NSSecureTextField()
    private var totpE = NSTextField()
    private var totpRow: NSStackView?
    private var errL = NSTextField(wrappingLabelWithString: "")
    private let deviceList = AccountDeviceList()
    private var wordsDialog: RecoveryWordsDialog?

    static let defaultServer = SyncServerConfiguration.defaultServer

    override init(frame f: NSRect) {
        super.init(frame: f)
        obs = NotificationCenter.default.addObserver(
            forName: .hbSyncChanged, object: nil, queue: .main) {
            [weak self] _ in self?.rebuild()
        }
        rebuild()
    }
    required init?(coder: NSCoder) { nil }
    deinit { obs.map { NotificationCenter.default.removeObserver($0) } }

    // ---------- 小部件 ----------
    private func label(_ s: String, _ size: CGFloat = 12,
                       bold: Bool = false,
                       dim: Bool = false) -> NSTextField {
        let l = InheritingTextField(wrappingLabelWithString: s)
        l.font = bold ? .boldSystemFont(ofSize: size)
                      : .systemFont(ofSize: size)
        if dim { l.textColor = .secondaryLabelColor } else { l.hbText = "inherit" }
        return l
    }
    private func h4(_ s: String) -> NSTextField { label(s, 14, bold: true) }
    private func psub(_ s: String) -> NSTextField {
        let text = label(s, 12, dim: true)
        text.hbText = "text2"
        return text
    }
    private func hint(_ s: String, color: NSColor) -> NSTextField {
        let l = label(s, 11.5); l.hbText = nil; l.textColor = color; return l
    }
    private func btn(_ t: String, primary: Bool = false,
                     danger: Bool = false,
                     act: Selector) -> NSButton {
        let b = NSButton(title: t, target: self, action: act)
        b.bezelStyle = .rounded
        if primary { b.keyEquivalent = "\r" }
        if danger { b.contentTintColor = .systemRed }
        return b
    }
    private func field(_ t: String, _ e: NSTextField) -> NSStackView {
        let l = label(t, 11.5, dim: true)
        l.widthAnchor.constraint(equalToConstant: 110).isActive = true
        e.translatesAutoresizingMaskIntoConstraints = false
        e.widthAnchor.constraint(greaterThanOrEqualToConstant: 220)
            .isActive = true
        let r = NSStackView(views: [l, e])
        r.orientation = .horizontal; r.spacing = 8
        return r
    }
    private func card() -> NSStackView {
        let v = NSStackView()
        v.orientation = .vertical
        v.alignment = .leading
        v.spacing = 10
        v.edgeInsets = .init(top: 14, left: 16, bottom: 14, right: 16)
        v.wantsLayer = true
        v.layer?.hbBg = "card"
        v.layer?.cornerRadius = 8
        v.layer?.borderWidth = 1
        v.layer?.hbBorder = "line"
        return v
    }

    private func loginField(_ title: String, _ entry: NSTextField,
                            placeholder: String = "") -> NSStackView {
        let caption = makeFormLabel(title)
        entry.setAccessibilityLabel(title)
        let box = formField(entry, placeholder: placeholder)
        box.translatesAutoresizingMaskIntoConstraints = false
        let row = VFlippedStack()
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 5
        row.addArrangedSubview(caption)
        caption.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        row.addArrangedSubview(box)
        box.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        return row
    }

    private func hbtn(_ t: String, style: HBtn.Style = .gray, sm: Bool = false,
                      icon: String? = nil, act: Selector) -> HBtn {
        let b = HBtn(t, style: style, sm: sm, icon: icon)
        b.target = self
        b.action = act
        b.constrainToContent(minimumWidth: sm ? 52 : 76)
        return b
    }

    // ---------- 重建 ----------
    private func rebuild() {
        deviceList.activate(account: svc.state == .signedOut ? nil :
            (svc.server ?? "") + "\u{0}" + (svc.email ?? ""))
        subviews.forEach { $0.removeFromSuperview() }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        let col = VFlippedStack()
        col.orientation = .vertical
        col.alignment = .centerX   // 子卡显式宽度
        col.spacing = 14
        col.edgeInsets = .init(top: svc.state == .signedOut ? 40 : 14,
                               left: 18, bottom: 20, right: 18)
        col.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = col
        col.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        if svc.state == .signedOut {
            let login = buildSignedOut()
            col.addArrangedSubview(login)
            // Prefer the card's own 460pt width, then shrink to fit. An
            // equality with the scroll document also pulled the window down
            // to card width once the required 460pt cap became active.
            let preferred = login.widthAnchor.constraint(equalToConstant: 460)
            preferred.priority = .defaultHigh
            NSLayoutConstraint.activate([
                login.widthAnchor.constraint(lessThanOrEqualTo: col.widthAnchor, constant: -36),
                login.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
                preferred,
            ])
        } else {
            buildSignedIn(col)
        }
        if svc.mergePending && mergeSheet == nil { askMerge() }
    }

    // ---------- 未登录 ----------
    private func buildSignedOut() -> NSView {
        let p = VPanel()
        p.append(vPanelTitle(L("登录 Harbor 账号"), icon: "cloud"))
        p.append(vPanelSubtitle(L(
            "登录后从云端拉取密文并在本地解密，恢复全部保险库与同步。")))
        pwE.setAccessibilityIdentifier("account-password")
        totpE.setAccessibilityIdentifier("account-totp")
        p.append(loginField(L("邮箱"), emE, placeholder: "nian@harbor.dev"))
        emE.setAccessibilityIdentifier("account-email")
        p.append(loginField(L("主密码"), pwE, placeholder: L("经 Argon2id 派生主密钥")))
        let tr = loginField(L("TOTP 验证码"), totpE, placeholder: "123 456")
        totpRow = tr
        p.append(tr)
        errL.hbText = nil; errL.textColor = .systemRed
        errL.isHidden = errL.stringValue.isEmpty
        p.append(errL)
        let row = NSStackView()
        row.orientation = .horizontal; row.spacing = 9
        let login = hbtn(L("登录并同步"), style: .primary, icon: "lock", act: #selector(doLogin))
        login.setAccessibilityIdentifier("account-signin")
        login.keyEquivalent = "\r"
        row.addArrangedSubview(login)
        row.addArrangedSubview(hbtn(L("注册新账号"), act: #selector(openRegister)))
        row.addArrangedSubview(hbtn(L("用恢复码恢复"), act: #selector(openRecover)))
        p.append(row)
        p.append(serverConfigurationRow())
        p.append(vHintBox(L(
            "零知识架构：密码错误则无法解密保险库，服务端不能帮你重置。")))
        return p
    }

    private func serverConfigurationRow() -> NSView {
        let address=psub(svc.configuredServer)
        address.setAccessibilityIdentifier("account-server-address")
        address.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        let configure=hbtn(L("配置服务器"),sm:true,icon:"gear",act:#selector(openServerConfiguration))
        configure.setAccessibilityIdentifier("account-server-configure")
        let row=NSStackView(views:[address,configure]);row.orientation = .horizontal;row.spacing=10
        return row
    }

    @objc private func openServerConfiguration() {
        guard let parent=window else { return }
        let modal=HModal(title:L("同步服务器"))
        let address=NSTextField(string:svc.configuredServer)
        editorField(L("服务器地址"),address,id:"account-server",in:modal)
        let signedIn=svc.state != .signedOut
        address.isEditable = !signedIn
        modal.addBody(vHintBox(signedIn
            ? L("请先退出登录，再更换同步服务器。退出后已保存的地址会保留。")
            : L("服务器地址单独保存在本机，保存后不会自动登录。")))
        let error=editorError(in:modal)
        let certificate=HBtn(L("服务器证书"),style:.ghost,sm:true)
        certificate.onTap = { [weak self,weak modal] in
            modal?.dismiss(false,afterDismiss:{ [weak self] in self?.serverCertificate() })
        }
        modal.addBody(certificate)
        modal.addFootBtn(L("取消"),accept:false)
        let save=modal.addFootBtn(signedIn ? L("完成") : L("保存服务器"),style:.primary)
        save.keyEquivalent = "\r"
        save.setAccessibilityIdentifier("account-server-save")
        save.onTap = { [weak self,weak modal] in
            guard let self else { return }
            if signedIn { modal?.dismiss(true);return }
            guard let normalized=SyncKit.checkServer(address.stringValue) else {
                error.stringValue=L("服务器地址仅支持 https:// 或回环 http://");error.isHidden=false;modal?.refitToContent();return
            }
            guard self.svc.configureServer(normalized) else {
                error.stringValue=L("服务器地址保存失败，请重试。");error.isHidden=false;modal?.refitToContent();return
            }
            modal?.dismiss(true)
        }
        modal.present(kind:"account-server",in:parent) { _ in }
    }

    private func showErr(_ m: String?) {
        errL.stringValue = m ?? ""
        errL.isHidden = (m ?? "").isEmpty
    }

    @objc private func doLogin() {
        guard let nsrv = SyncKit.checkServer(svc.configuredServer) else {
            showErr(L("服务器地址仅支持 https:// 或回环 http://")); return
        }
        let em = emE.stringValue, pw = pwE.stringValue
        let tp = totpE.stringValue
        if em.isEmpty || pw.isEmpty {
            showErr(L("请填写邮箱与密码")); return
        }
        showErr(nil)
        svc.login(server: nsrv, email: em, password: pw,
                  totp: tp.isEmpty ? nil : tp) { [weak self] r in
            guard let self else { return }
            if r.ok { self.showErr(nil); return }   // merge 由 rebuild 处理
            if r.code == "totp_required" {
                self.totpRow?.isHidden = false
                self.showErr(L("需要两步验证码"))
                self.window?.makeFirstResponder(self.totpE)
                return
            }
            if r.code == "rate_limited", r.retryAfter > 0 {
                self.showErr(SyncKit.retryMsg(r.retryAfter)); return
            }
            self.showErr(r.message ?? L("登录失败"))
            if let url = URL(string: nsrv), TransportSecurity.shared.pendingFingerprint(for: url) != nil {
                self.serverCertificate()
            }
        }
        pwE.stringValue = ""; totpE.stringValue = ""
    }

    // ---------- 已登录 ----------
    private func buildSignedIn(_ col: NSStackView) {
        func append(_ view: NSView) {
            view.translatesAutoresizingMaskIntoConstraints = false
            col.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: col.widthAnchor, constant: -36).isActive = true
        }

        let banner = E2eeBannerView(
            title: L("端到端加密同步已开启 — 服务端零知识"),
            subtitle: L("主密钥由密码经 Argon2id 派生；保险库数据在设备端用 XChaCha20-Poly1305 加密后才上传。服务端仅存密文，无法解密任何凭据。"),
            actionTitle: L("轮换恢复码"),
            target: self, action: #selector(openRotate))
        append(banner)

        let acct = VPanel()
        acct.append(vPanelTitle(L("账号"), icon: "user"))
        let emailStr = svc.email ?? L("账号")
        let acctRow = NSStackView()
        acctRow.orientation = .horizontal; acctRow.spacing = 11
        acctRow.alignment = .centerY
        let avatar = AcctAvatarView(letter: emailStr.first.map { String($0).uppercased() } ?? "H")
        avatar.translatesAutoresizingMaskIntoConstraints = false
        avatar.widthAnchor.constraint(equalToConstant: 34).isActive = true
        avatar.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let acctInfo = NSStackView()
        acctInfo.orientation = .vertical; acctInfo.spacing = 2
        acctInfo.alignment = .leading
        acctInfo.addArrangedSubview(label(emailStr, 13, bold: true))
        var sub = ""
        if let s = svc.server { sub += s + " · " }
        sub += svc.statusText
        sub = AccountStatusText.totp(svc.totpStatus) + " · " + sub
        if svc.lastSync > 0 {
            let df = DateFormatter(); df.dateFormat = "MM-dd HH:mm:ss"
            sub += " · " + L("上次同步") + " " + df.string(
                from: Date(timeIntervalSince1970:
                           TimeInterval(svc.lastSync)))
        }
        if let e = svc.lastError { sub += "  " + e }
        let subL = label(sub, 11.5, dim: true)
        subL.hbText = "text3"
        acctInfo.addArrangedSubview(subL)
        let logoutB = hbtn(L("退出"), style: .gray, sm: true, act: #selector(openLogout))
        acctRow.addArrangedSubview(avatar)
        acctRow.addArrangedSubview(acctInfo)
        acctRow.addArrangedSubview(NSView())
        acctRow.addArrangedSubview(logoutB)
        acct.append(acctRow)

        let actions = [
            hbtn(L("立即同步"), sm: true, act: #selector(syncNow)),
            hbtn(L("修改密码"), sm: true, act: #selector(openChangePw)),
            hbtn(AccountStatusText.totpAction(svc.totpStatus), sm: true, act: #selector(openTotp)),
        ]
        let actRow = NSStackView(views: actions + [NSView()])
        actRow.spacing = 6
        acct.append(actRow)
        acct.append(serverConfigurationRow())

        acct.append(vPanelTitle(L("已登录设备"), icon: "phone"))
        switch deviceList.phase {
        case .idle, .loading:
            acct.append(vPanelSubtitle(L("正在获取设备列表…")))
            if deviceList.phase == .idle { refreshDevices() }
        case .loaded:
            if deviceList.devices.isEmpty { acct.append(vPanelSubtitle(L("暂无已登录设备"))) }
        case .failed:
            let message = vPanelSubtitle(deviceList.error ?? L("设备列表加载失败，请重试"))
            message.setAccessibilityIdentifier("account-devices-error")
            acct.append(message)
            let retry = hbtn(L("重试"), sm: true, act: #selector(retryDevices))
            retry.setAccessibilityIdentifier("account-devices-retry")
            acct.append(retry)
        }
        let deviceRows = VFlippedStack()
        deviceRows.orientation = .vertical; deviceRows.alignment = .leading; deviceRows.spacing = 0
        for (index, device) in deviceList.devices.enumerated() {
            let row = AccountDeviceRow(device: device, last: index == deviceList.devices.count-1) { [weak self] in
                guard let self, self.deviceList.devices.contains(where: { $0.id == device.id }) else { return }
                self.openRevoke(device.id, device.name.isEmpty ? device.id : device.name)
            }
            row.translatesAutoresizingMaskIntoConstraints = false
            deviceRows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: deviceRows.widthAnchor).isActive = true
        }
        acct.append(deviceRows)

        let sp = VPanel()
        sp.append(vPanelTitle(L("同步范围"), icon: "cloud"))
        sp.append(vPanelSubtitle(L(
            "关闭的项目不参与同步。冲突采用版本向量 + LWW 合并，同字段冲突保留双版本供选择。")))
        let scopes: [(String, String)] = [
            ("hosts",    L("主机与分组")),
            ("keys",     L("密钥与凭据（E2EE）")),
            ("snippets", L("代码片段")),
            ("forwards", L("端口转发规则")),
            ("known",    L("已知主机")),
            ("settings", L("外观与设置")),
            ("history", L("Shell 历史（E2EE，默认关闭）")),
            ("logs", L("连接日志（E2EE，默认关闭）")),
        ]
        let scopeRows = VFlippedStack()
        scopeRows.orientation = .vertical; scopeRows.alignment = .leading; scopeRows.spacing = 0
        for (key, title) in scopes {
            let row = AccountScopeRow(title: title, key: key, on: svc.scopeGet(key), last: false) { [weak self] sw in self?.scopeSw(sw) }
            row.translatesAutoresizingMaskIntoConstraints = false
            scopeRows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: scopeRows.widthAnchor).isActive = true
        }
        sp.append(scopeRows)
        sp.append(vHintBox(L("历史与日志须单独开启同步；开启后上传已有记录。开启期间的手动删除会同步到其他设备，关闭后只影响本机；重新开启可能恢复云端记录。日志保留期清理仅影响本机。")))
        sp.append(vHintBox(L("新设备登录同账号后自动拉取密文并在本地解密。忘记密码可用 24 词恢复码恢复；两者皆无则数据不可恢复（零知识代价）。")))
        // Keep surplus height below the rows as the device list changes.
        for panel in [acct, sp] {
            let spacer = NSView()
            panel.setCustomSpacing(0, after: panel.arrangedSubviews.last!)
            panel.append(spacer)
            let collapse = spacer.heightAnchor.constraint(equalToConstant: 0)
            collapse.priority = .fittingSizeCompression
            NSLayoutConstraint.activate([spacer.heightAnchor.constraint(greaterThanOrEqualToConstant: 0), collapse])
        }
        append(VPanelColumns(left: acct, right: sp, equalHeightInRow: true))

        // 冲突卡
        if let s = svc.sync {
            var cl: UnsafeMutablePointer<hb_sync_conflict>?
            var n = 0
            if hb_sync_conflicts(s, &cl, &n) == HB_OK, let cl, n > 0 {
                let arr = UnsafeBufferPointer(start: cl, count: n)
                for c in arr { append(conflictCard(c)) }
                hb_sync_conflicts_free(cl, n)
            } else if let cl { hb_sync_conflicts_free(cl, n) }
        }
    }

    @objc private func serverCertificate() {
        guard let address = SyncKit.checkServer(svc.configuredServer), let url = URL(string: address), let window else { return }
        let alert = NSAlert()
        alert.messageText = L("服务器证书")
        if url.scheme == "http" {
            alert.informativeText = L("本地回环连接使用 HTTP，不保存证书锁定。")
            alert.addButton(withTitle: L("完成"))
            DialogRegistry.shared.present(alert: alert, kind: "server-certificate", in: window) { _ in }
            return
        }
        let pin: String?
        do { pin = try TransportSecurity.shared.savedPin(for: url) }
        catch {
            alert.informativeText = L("无法读取 Keychain 中的服务器证书锁定。")
            alert.addButton(withTitle: L("完成"))
            DialogRegistry.shared.present(alert: alert, kind: "server-certificate", in: window) { _ in }; return
        }
        if pin == nil, let fingerprint = TransportSecurity.shared.pendingFingerprint(for: url) {
            alert.alertStyle = .warning
            alert.informativeText = address + "\n\nSHA-256\n" + fingerprint + "\n\n"
                + L("系统无法验证签发方。请通过可信渠道核对指纹，确认后仅在 Harbor 中信任此地址的这张证书。")
            alert.addButton(withTitle: L("信任此证书"))
            alert.addButton(withTitle: L("取消"))
            DialogRegistry.shared.present(alert: alert, kind: "server-certificate", in: window, requiresExplicitAction: true) { [weak self] accept in
                guard accept else { return }
                do {
                    try TransportSecurity.shared.trustCertificate(for: url, fingerprint: fingerprint)
                    self?.showErr(nil)
                } catch {
                    self?.showErr(L("无法更新服务器证书锁定，请解锁 Keychain 后重试。"))
                }
            }
            return
        }
        alert.informativeText = address + "\n\n" + (pin ?? L("首次通过系统校验的 TLS 连接会保存服务器公钥指纹。"))
            + "\n\n" + (TransportSecurity.shared.failure(for: url) ?? "")
        guard pin != nil else {
            alert.addButton(withTitle: L("完成"))
            DialogRegistry.shared.present(alert: alert, kind: "server-certificate", in: window) { _ in }
            return
        }
        alert.addButton(withTitle: L("移除已保存的指纹"))
        alert.addButton(withTitle: L("取消"))
        DialogRegistry.shared.present(alert: alert, kind: "server-certificate", in: window, requiresExplicitAction: true) { [weak self] accept in
            if accept, !TransportSecurity.shared.forgetPin(for: url) {
                self?.showErr(L("无法更新服务器证书锁定，请解锁 Keychain 后重试。"))
            }
        }
    }

    private func conflictCard(_ c: hb_sync_conflict) -> NSView {
        let card = card()
        let id = c.id.map { String(cString: $0) } ?? ""
        let tp = c.type.map { String(cString: $0) } ?? ""
        card.addArrangedSubview(h4("\(tp) · \(id.prefix(8))"))
        // 当前版本 data JSON
        var curJson: String?
        if let o = Vault.shared.get(id) {
            defer { hb_obj_free(o) }
            curJson = hb_obj_to_json(o).map { String(cString: $0) }
        }
        let loserJson = c.loser_summary.map { String(cString: $0) }
        let fields = (c.fields_json.flatMap { String(cString: $0) })
            .flatMap { try? JSONDecoder().decode(
                [String].self, from: Data($0.utf8)) } ?? []
        for f in fields {
            let secret = SyncKit.isSecretField(f)
            let cv = secret ? L("••• (已更改)")
                            : (SyncKit.memberStr(curJson, f) ?? "—")
            let ov = secret ? L("••• (已更改)")
                            : (SyncKit.memberStr(loserJson, f) ?? "—")
            card.addArrangedSubview(psub(f))
            let hdr = NSStackView()
            hdr.orientation = .horizontal; hdr.spacing = 8
            let a = psub(L("当前")); let b = psub(L("另一版本"))
            a.setContentHuggingPriority(.defaultLow, for: .horizontal)
            b.setContentHuggingPriority(.defaultLow, for: .horizontal)
            hdr.addArrangedSubview(a); hdr.addArrangedSubview(b)
            card.addArrangedSubview(hdr)
            let row2 = NSStackView()
            row2.orientation = .horizontal; row2.spacing = 8
            let av = label(cv); let bv = label(ov)
            av.setContentHuggingPriority(.defaultLow, for: .horizontal)
            bv.setContentHuggingPriority(.defaultLow, for: .horizontal)
            row2.addArrangedSubview(av); row2.addArrangedSubview(bv)
            card.addArrangedSubview(row2)
        }
        let row = NSStackView()
        row.orientation = .horizontal; row.spacing = 8
        let kb = NSButton(title: L("保留当前"), target: self,
                          action: #selector(conflictKeep(_:)))
        let tb = NSButton(title: L("使用另一版本"), target: self,
                          action: #selector(conflictTake(_:)))
        kb.identifier = .init(id); tb.identifier = .init(id)
        row.addArrangedSubview(kb); row.addArrangedSubview(tb)
        card.addArrangedSubview(row)
        return card
    }

    @objc private func conflictKeep(_ b: NSButton) {
        guard let s = svc.sync, let id = b.identifier?.rawValue else { return }
        id.withCString { _ = hb_sync_conflict_keep_local(s, $0) }
        rebuild()
    }
    @objc private func conflictTake(_ b: NSButton) {
        guard let s = svc.sync, let id = b.identifier?.rawValue else { return }
        id.withCString { _ = hb_sync_conflict_take_other(s, $0) }
        svc.syncNow()
        rebuild()
    }
    @objc private func scopeSw(_ sw: VSwitch) {
        guard sw.isEnabled, let key = sw.identifier?.rawValue else { return }
        if !svc.setScope(key, sw.isOn) {
            sw.setOn(svc.scopeGet(key))
            OperationFeedback.info(L("同步范围未保存，请重试"), in: self, kind: .err)
        } else {
            toast(String(format: L("同步范围已保存：%@ %@；同步结果请查看账号状态。"),
                key, sw.isOn ? L("开启") : L("关闭")))
        }
    }
    @objc private func syncNow() { svc.syncNow() }

    private func refreshDevices() {
        guard let request = deviceList.begin() else { return }
        svc.devices { [weak self] r in
            guard let self else { return }
            guard self.deviceList.finish(request, devices: r.ok ? r.devices : nil,
                error: r.message ?? L("设备列表加载失败，请重试")) else { return }
            self.rebuild()
        }
    }
    @objc private func retryDevices() {
        deviceList.reload()
        rebuild()
    }

    // ================= 对话框 =================

    private func sheet(_ title: String, _ v: NSView,
                       _ w: CGFloat, _ h: CGFloat) -> NSWindow {
        let s = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: w, height: h),
            styleMask: [.titled], backing: .buffered, defer: false)
        s.title = title
        s.isReleasedWhenClosed = false
        s.contentView = v
        return s
    }

    private func dlgColumn(_ w: CGFloat) -> NSStackView {
        let col = NSStackView()
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 10
        col.edgeInsets = .init(top: 16, left: 18, bottom: 16, right: 18)
        col.frame = NSRect(x: 0, y: 0, width: w, height: 10)
        return col
    }

    // ---- merge 询问 ----
    private func askMerge() {
        let col = dlgColumn(440)
        col.addArrangedSubview(psub(L(
            "本机保险库中已有数据。合并后将上传加密副本并与云端保持一致；" +
            "丢弃则以云端内容覆盖本机同步范围内的数据。")))
        let row = NSStackView()
        row.orientation = .horizontal; row.spacing = 8
        let mb = btn(L("合并本机数据到账号"), primary: true,
                     act: #selector(mergeYes))
        let db = btn(L("丢弃本机数据，使用云端"), danger: true,
                     act: #selector(mergeNo))
        row.addArrangedSubview(mb); row.addArrangedSubview(db)
        col.addArrangedSubview(row)
        let s = sheet(L("首次登录"), col, 440, 150)
        mergeSheet = s
        window?.beginSheet(s) { _ in }
    }
    private weak var mergeSheet: NSWindow?
    @objc private func mergeYes() {
        svc.confirmMerge(true)
        if let s = mergeSheet { window?.endSheet(s); mergeSheet = nil }
    }
    @objc private func mergeNo() {
        svc.confirmMerge(false)
        if let s = mergeSheet { window?.endSheet(s); mergeSheet = nil }
    }

    // Business editors share the same field and modal chrome as host/forward
    // forms. Each callback retains only its own draft, not the presenting page.
    private func editorField(_ title: String, _ control: NSTextField,
                             id: String, in modal: HModal) {
        control.setAccessibilityIdentifier(id)
        control.setAccessibilityLabel(title)
        let caption = makeFormLabel(title)
        let group = VFlippedStack()
        group.orientation = .vertical; group.alignment = .leading; group.spacing = 5
        let input = formField(control)
        for view in [caption as NSView, input] {
            view.translatesAutoresizingMaskIntoConstraints = false
            group.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
        }
        modal.addBody(group)
    }
    private func editorError(in modal: HModal) -> NSTextField {
        let error = NSTextField(wrappingLabelWithString: "")
        error.font = .systemFont(ofSize: 11.5); error.hbText = "red"
        error.setAccessibilityIdentifier("account-editor-error")
        error.isHidden = true
        modal.addBody(error)
        return error
    }
    private func editorSubmit(_ title: String, id: String, action: Selector,
                              in modal: HModal) -> HBtn {
        modal.addFootBtn(L("取消"), accept: false, id: "account-editor-cancel")
        let submit = modal.addFootBtn(title, style: .primary, id: id)
        submit.target = self; submit.action = action
        submit.keyEquivalent = "\r"
        return submit
    }

    // ---- 注册 ----
    @objc private func openRegister() {
        guard let parent = window else { return }
        guard let nsrv = SyncKit.checkServer(svc.configuredServer) else {
            showErr(L("服务器地址仅支持 https:// 或回环 http://")); return
        }
        let modal = HModal(title: L("注册新账号"))
        modal.addBody(vHintBox(L("零知识：Harbor 服务器只存加密数据，无法帮你找回或重置密码。忘记密码且没有 24 词恢复码或其他已登录设备时，数据不可恢复。"), style: .amber))
        let email = NSTextField(), password = NSSecureTextField(), confirmation = NSSecureTextField()
        editorField(L("邮箱"), email, id: "register-email", in: modal)
        editorField(L("主密码"), password, id: "register-password", in: modal)
        editorField(L("确认密码"), confirmation, id: "register-confirm", in: modal)
        let error = editorError(in: modal)
        let submit = editorSubmit(L("注册"), id: "register-submit", action: #selector(regGo(_:)), in: modal)
        objc_setAssociatedObject(submit, &AccountActionKey.context,
            RegCtx(modal: modal, em: email, pw: password, pw2: confirmation, err: error, server: nsrv),
            .OBJC_ASSOCIATION_RETAIN)
        modal.present(kind: "account-register", in: parent) { _ in
            [email, password, confirmation].forEach { $0.stringValue = "" }
        }
    }

    private final class RegCtx: NSObject {
        weak var modal: HModal?
        let em: NSTextField, pw: NSSecureTextField, pw2: NSSecureTextField
        let err: NSTextField, server: String
        init(modal: HModal, em: NSTextField, pw: NSSecureTextField,
             pw2: NSSecureTextField, err: NSTextField, server: String) {
            self.modal = modal; self.em = em; self.pw = pw
            self.pw2 = pw2; self.err = err; self.server = server
        }
        func showError(_ message: String) {
            err.stringValue = message; err.isHidden = message.isEmpty
            (modal?.window as? ModalWindow)?.refit()
        }
    }

    @objc private func regGo(_ b: NSButton) {
        guard let c = objc_getAssociatedObject(b, &AccountActionKey.context) as? RegCtx else { return }
        let em = c.em.stringValue, pw = c.pw.stringValue
        if em.isEmpty { c.showError(L("请填写邮箱")); return }
        if pw.count < 8 { c.showError(L("密码至少 8 位")); return }
        if pw != c.pw2.stringValue { c.showError(L("两次密码不一致")); return }
        c.showError("")
        b.isEnabled = false
        svc.register(server: c.server, email: em, password: pw) { [weak self, weak c] r in
            guard let self, let c else { return }
            if !r.ok {
                c.showError(r.code == "rate_limited" && r.retryAfter > 0
                    ? SyncKit.retryMsg(r.retryAfter) : (r.message ?? L("注册失败")))
                b.isEnabled = true; return
            }
            let showWords = { [weak self] in
                if let words = r.words { self?.showWords(words) }
            }
            if let modal = c.modal, modal.window?.sheetParent != nil {
                modal.dismiss(true, afterDismiss: showWords)
            } else {
                // Preserve the recovery acknowledgement if the service has
                // already completed after the editor was dismissed.
                showWords()
            }
        }
        c.pw.stringValue = ""; c.pw2.stringValue = ""
    }

    // ---- 恢复码展示 + 3 词确认 ----
    private func showWords(_ words: String, copy: ((String) -> Bool)? = nil) {
        guard let window else { return }
        let dialog = copy.map { RecoveryWordsDialog(words: SyncKit.splitWords(words), copy: $0) }
            ?? RecoveryWordsDialog(words: SyncKit.splitWords(words))
        wordsDialog = dialog
        dialog.present(in: window) { [weak self] in self?.wordsDialog = nil }
    }

    // ---- 恢复 ----
    @objc private func openRecover() {
        guard let parent = window else { return }
        guard let nsrv = SyncKit.checkServer(svc.configuredServer) else {
            showErr(L("服务器地址仅支持 https:// 或回环 http://")); return
        }
        let modal = HModal(title: L("用恢复码恢复"))
        modal.addBody(vHintBox(L("没有恢复码、也没有其他已登录设备时，数据无法恢复（零知识）。"), style: .red))
        let email = NSTextField(), words = NSTextField()
        words.placeholderString = L("word1 word2 … word24")
        let password = NSSecureTextField(), confirmation = NSSecureTextField()
        editorField(L("邮箱"), email, id: "recover-email", in: modal)
        editorField(L("24 词恢复码（空格分隔）"), words, id: "recover-words", in: modal)
        editorField(L("新密码"), password, id: "recover-password", in: modal)
        editorField(L("确认新密码"), confirmation, id: "recover-confirm", in: modal)
        let error = editorError(in: modal)
        let submit = editorSubmit(L("恢复"), id: "recover-submit", action: #selector(recGo(_:)), in: modal)
        objc_setAssociatedObject(submit, &AccountActionKey.context,
            RegCtx(modal: modal, em: email, pw: password, pw2: confirmation, err: error, server: nsrv),
            .OBJC_ASSOCIATION_RETAIN)
        objc_setAssociatedObject(submit, &AccountActionKey.words, words, .OBJC_ASSOCIATION_RETAIN)
        modal.present(kind: "account-recover", in: parent) { _ in
            [email, words, password, confirmation].forEach { $0.stringValue = "" }
        }
    }

    @objc private func recGo(_ b: NSButton) {
        guard let c = objc_getAssociatedObject(b, &AccountActionKey.context) as? RegCtx,
              let wd = objc_getAssociatedObject(b, &AccountActionKey.words) as? NSTextField else { return }
        let words = wd.stringValue
        if SyncKit.splitWords(words).count != 24 { c.showError(L("请输入全部 24 个词")); return }
        let pw = c.pw.stringValue
        if pw.count < 8 { c.showError(L("密码至少 8 位")); return }
        if pw != c.pw2.stringValue { c.showError(L("两次密码不一致")); return }
        c.showError("")
        b.isEnabled = false
        svc.recover(server: c.server, email: c.em.stringValue,
                    words: words, newPassword: pw) { [weak c] r in
            guard let c else { return }
            if !r.ok {
                c.showError(r.message ?? L("恢复失败")); b.isEnabled = true; return
            }
            c.modal?.dismiss(true)
            // need_merge remains owned by rebuild/askMerge.
        }
        c.pw.stringValue = ""; c.pw2.stringValue = ""
    }

    // ---- 修改密码 ----
    @objc private func openChangePw() {
        guard let parent = window else { return }
        let modal = HModal(title: L("修改密码"))
        let old = NSSecureTextField(), password = NSSecureTextField(), confirmation = NSSecureTextField()
        editorField(L("当前密码"), old, id: "password-old", in: modal)
        editorField(L("新密码"), password, id: "password-new", in: modal)
        editorField(L("确认新密码"), confirmation, id: "password-confirm", in: modal)
        let error = editorError(in: modal)
        let submit = editorSubmit(L("修改"), id: "password-submit", action: #selector(pwGo(_:)), in: modal)
        objc_setAssociatedObject(submit, &AccountActionKey.context,
            RegCtx(modal: modal, em: NSTextField(), pw: password, pw2: confirmation, err: error, server: ""),
            .OBJC_ASSOCIATION_RETAIN)
        objc_setAssociatedObject(submit, &AccountActionKey.oldPassword, old, .OBJC_ASSOCIATION_RETAIN)
        modal.present(kind: "account-password", in: parent) { _ in
            [old, password, confirmation].forEach { $0.stringValue = "" }
        }
    }

    @objc private func pwGo(_ b: NSButton) {
        guard let c = objc_getAssociatedObject(b, &AccountActionKey.context) as? RegCtx,
              let old = objc_getAssociatedObject(b, &AccountActionKey.oldPassword) as? NSSecureTextField else { return }
        let pw = c.pw.stringValue
        if pw.count < 8 { c.showError(L("新密码至少 8 位")); return }
        if pw != c.pw2.stringValue { c.showError(L("两次密码不一致")); return }
        c.showError("")
        b.isEnabled = false
        svc.changePassword(old: old.stringValue, new: pw) { [weak self, weak c] r in
            guard let self, let c else { return }
            if !r.ok {
                c.showError(r.message ?? L("修改失败")); b.isEnabled = true; return
            }
            self.toast(L("密码已修改"))
            c.modal?.dismiss(true)
        }
        old.stringValue = ""; c.pw.stringValue = ""; c.pw2.stringValue = ""
    }

    // ---- 恢复码轮换 ----
    @objc private func openRotate() {
        guard let w = window else { return }
        let a = NSAlert()
        a.messageText = L("输入主密码以轮换恢复码")
        let pp = NSSecureTextField(
            frame: NSRect(x: 0, y: 0, width: 240, height: 22))
        a.accessoryView = pp
        a.addButton(withTitle: L("轮换"))
        a.addButton(withTitle: L("取消"))
        a.beginSheetModal(for: w) { [weak self] r in
            guard let self, r == .alertFirstButtonReturn else { return }
            let pw = pp.stringValue
            pp.stringValue = ""
            self.svc.rotateRecovery(password: pw) { [weak self] res in
                guard let self else { return }
                if !res.ok {
                    self.toast(res.message ?? L("恢复码轮换失败"))
                    return
                }
                if let w = res.words { self.showWords(w) }
            }
        }
    }

    // ---- TOTP ----
    @objc func openTotp() {
        guard svc.totpStatus != nil else {
            svc.refreshTotpStatus { [weak self] result in
                guard let self else { return }
                if result.ok { self.openTotp() }
                else { self.toast(result.message ?? L("服务器错误")) }
            }
            return
        }
        if svc.totpEnabled {
            // disable：输入验证码
            guard let w = window else { return }
            let a = NSAlert()
            a.messageText = L("关闭两步验证")
            a.informativeText = L("验证码")
            let e = NSTextField(
                frame: NSRect(x: 0, y: 0, width: 200, height: 22))
            a.accessoryView = e
            a.addButton(withTitle: L("关闭"))
            a.addButton(withTitle: L("取消"))
            a.beginSheetModal(for: w) { [weak self] r in
                guard let self, r == .alertFirstButtonReturn else { return }
                self.svc.totpDisable(e.stringValue) { [weak self] res in
                    self?.toast(res.ok ? L("两步验证已关闭")
                                       : (res.message ??
                                          L("两步验证关闭失败")))
                }
            }
            return
        }
        svc.totpSetup { [weak self] r in
            guard let self else { return }
            if !r.ok {
                self.toast(r.message ?? L("获取两步验证密钥失败")); return
            }
            self.showTotpSetup(secret: r.totpSecret ?? "",
                             uri: r.totpUri ?? "")
        }
    }

    private func showTotpSetup(secret: String, uri: String) {
        let col = dlgColumn(460)
        if let image = TotpQRCode.image(uri: uri) {
            col.addArrangedSubview(psub(L("扫描二维码以添加到认证器")))
            let qr = NSImageView(image: image)
            qr.imageScaling = .scaleNone
            qr.setAccessibilityIdentifier("totp-qr")
            qr.setAccessibilityLabel(L("扫描二维码以添加到认证器"))
            col.addArrangedSubview(qr)
            qr.widthAnchor.constraint(equalToConstant: image.size.width).isActive = true
            qr.heightAnchor.constraint(equalToConstant: image.size.height).isActive = true
        }
        col.addArrangedSubview(psub(L(
            "在认证器中添加以下密钥（TOTP · SHA1 · 6 位 · 30 秒）。")))
        let srow = NSStackView()
        srow.orientation = .horizontal; srow.spacing = 8
        let sl = label(secret); sl.font = .monospacedSystemFont(
            ofSize: 12, weight: .regular)
        sl.isSelectable = true
        sl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let cp = btn(L("复制"), act: #selector(copyText(_:)))
        objc_setAssociatedObject(cp, &AccountActionKey.text, secret as NSString,
                                 .OBJC_ASSOCIATION_RETAIN)
        srow.addArrangedSubview(sl); srow.addArrangedSubview(cp)
        col.addArrangedSubview(srow)
        let ul = label(uri); ul.font = .monospacedSystemFont(
            ofSize: 10.5, weight: .regular)
        ul.hbText = nil; ul.textColor = .secondaryLabelColor
        ul.isSelectable = true
        col.addArrangedSubview(ul)
        let code = NSTextField()
        col.addArrangedSubview(field(L("输入当前验证码以启用"), code))
        let s = sheet(L("开启两步验证"), col, 460, 480)
        let row = NSStackView()
        row.orientation = .horizontal; row.spacing = 8
        let ob = btn(L("启用"), primary: true,
                     act: #selector(totpEnableGo(_:)))
        objc_setAssociatedObject(ob, &AccountActionKey.code, code,
                                 .OBJC_ASSOCIATION_RETAIN)
        objc_setAssociatedObject(ob, &AccountActionKey.sheet, s,
                                 .OBJC_ASSOCIATION_RETAIN)
        row.addArrangedSubview(ob)
        col.addArrangedSubview(row)
        window?.beginSheet(s) { _ in }
    }

    @objc private func totpEnableGo(_ b: NSButton) {
        let code = (objc_getAssociatedObject(b, &AccountActionKey.code) as? NSTextField)?
            .stringValue ?? ""
        svc.totpEnable(code) { [weak self] r in
            self?.toast(r.ok ? L("两步验证已开启")
                             : (r.message ?? L("两步验证启用失败")))
        }
        if let s = objc_getAssociatedObject(b, &AccountActionKey.sheet) as? NSWindow {
            window?.endSheet(s)
        }
    }

    @objc private func copyText(_ b: NSButton) {
        if let t = objc_getAssociatedObject(b, &AccountActionKey.text) as? String {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(t, forType: .string)
        }
    }

    // ---- 退出 ----
    @objc private func openLogout() {
        let m = HModal(title: L("退出登录"), width: 440)
        m.addBody(vHintBox(L("退出后停止同步，云端密文保留。擦除会清除全部本地保险库数据（含已关闭同步的范围），并关闭所有会话。")))
        let error = hint("", color: .systemRed)
        m.addBody(error)
        let cancel = m.addFootBtn(L("取消"), style: .gray, accept: false,
                                  id: "logout-cancel")
        // Return, Escape and X all preserve the current account and vault.
        cancel.keyEquivalent = "\r"
        m.addFootBtn(L("保留本地退出"), style: .gray, id: "logout-keep") {
            [weak self, weak m] in
            guard let self else { m?.dismiss(false); return }
            guard self.svc.logout(false) else { return }
            m?.dismiss(true)
            self.toast(L("账号已退出"))
        }
        m.addFootBtn(L("擦除并退出"), style: .danger, id: "logout-wipe") {
            [weak self, weak m] in
            guard let self else { m?.dismiss(false); return }
            guard self.svc.logout(true) else {
                error.stringValue = self.svc.lastError ?? L("操作失败")
                return
            }
            m?.dismiss(true)
        }
        m.present(kind: "logout", in: window) { _ in }
    }
    // ---- 吊销 ----
    private func openRevoke(_ devId: String, _ name: String) {
        let m = HModal(title: L("吊销设备"), icon: "shield", width: ModalLayout.width)
        m.addBody(psub(String(format: L("吊销设备「%@」？"), name)))
        m.addBody(vHintBox(L("吊销后该设备将无法继续同步；离线设备会在下次连接时收到退出通知。")))
        let wipeCb = NSButton(
            checkboxWithTitle: L("同时远程擦除该设备上的数据"),
            target: nil, action: nil)
        wipeCb.setAccessibilityIdentifier("revoke-wipe")
        m.addBody(wipeCb)
        let error = hint("", color: .systemRed)
        m.addBody(error)
        let cancel = m.addFootBtn(L("取消"), style: .gray, accept: false,
                                  id: "revoke-cancel")
        cancel.keyEquivalent = "\r"
        let revoke = m.addFootBtn(L("吊销"), style: .danger, id: "revoke-confirm")
        var pending = false
        revoke.onTap = { [weak self, weak m, weak revoke, weak cancel] in
            guard let self, !pending else { return }
            pending = true
            error.stringValue = ""
            revoke?.isEnabled = false
            wipeCb.isEnabled = false
            cancel?.titleText = L("关闭")
            self.svc.revoke(devId, wipe: wipeCb.state == .on) {
                [weak self, weak m, weak revoke, weak cancel] result in
                guard let self else { return }
                pending = false
                revoke?.isEnabled = true
                wipeCb.isEnabled = true
                cancel?.titleText = L("取消")
                guard result.ok else {
                    let message = result.message ?? L("操作失败")
                    error.stringValue = message
                    self.toast(message)
                    return
                }
                self.deviceList.remove(devId)
                self.deviceList.reload()
                self.rebuild()
                m?.dismiss(true)
                self.toast(L("设备已吊销"))
            }
        }
        m.present(kind: "revoke-device", in: window) { _ in }
    }

    private func toast(_ t: String) {
        OperationFeedback.info(t, in: self)
    }

    // ---------- dev ----------
    var devState: String {
        """
        state=\(svc.state.rawValue) conflicts=\(svc.conflictCount) \
        last=\(svc.lastSync) email=\(svc.email ?? "-") \
        busy=\(svc.isBusy) merge=\(svc.mergePending) \
        totp=\(svc.totpEnabled)
        """
    }

    /// dev：打开恢复码展示对话框（截图用，不经过服务）
    func devWords(_ words: String) { showWords(words) }
    func devWords(_ words: String, pasteboard: NSPasteboard) {
        showWords(words) { value in pasteboard.clearContents(); return pasteboard.setString(value, forType: .string) }
    }
    /// dev：弹 merge 询问
    func devMerge() { svc.confirmMerge(true) }
}

private final class AcctAvatarView: NSView {
    private let letter: String
    init(letter: String) {
        self.letter = letter
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ r: NSRect) {
        let p = NSBezierPath(ovalIn: bounds)
        NSGraphicsContext.saveGraphicsState()
        p.addClip()
        let g = NSGradient(colors: [Theme.grad1.color, Theme.grad2.color])
        g?.draw(in: bounds, angle: -45)
        NSGraphicsContext.restoreGraphicsState()
        let ps = NSMutableParagraphStyle(); ps.alignment = .center
        (letter as NSString).draw(
            in: NSRect(x: 0, y: bounds.midY - 8.5, width: bounds.width, height: 17),
            withAttributes: [.font: NSFont.boldSystemFont(ofSize: 14),
                             .foregroundColor: NSColor.white,
                             .paragraphStyle: ps])
    }
}
