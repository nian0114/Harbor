import AppKit
import HarborKit
import CHarbor

/// 凭据页 —— 对齐 prototype keychainView：工具栏（New key 分裂键 +
/// Certificate/Touch ID/FIDO2 actions + 搜索），白卡片表格 = 名称 |
/// 类型 | 指纹 | 生物识别 pill | 被引用 | 行内 复制公钥/编辑/删除；
/// 表下 hintbox（FR-11）。密钥生成/导入/密码凭据/级联删除（FR-02）。
final class KeychainPage: NSView, NSTableViewDataSource, NSTableViewDelegate {
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); modelRefresh.resume() }
    private lazy var modelRefresh = VisiblePageRefresh(owner: self) { [weak self] in self?.reload() }
    override func viewDidHide() { super.viewDidHide(); modelRefresh.suspend() }
    override func viewDidUnhide() { super.viewDidUnhide(); modelRefresh.resume() }

    private var items: [(id: String, kind: String, name: String,
                         meta: String, fp: String, bits: Int,
                         created: String, usedBy: Int, bio: Bool)] = []
    private var shown: [(id: String, kind: String, name: String,
                         meta: String, fp: String, bits: Int,
                         created: String, usedBy: Int, bio: Bool)] = []
    private let card = VTableCard()
    private var search: VField!
    private var searchMinimumX: CGFloat = 18
    private var teamObserver:NSObjectProtocol?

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
        let box = VFlippedStack()
        box.orientation = .vertical
        box.spacing = 14
        box.alignment = .centerX
        box.edgeInsets = NSEdgeInsets(top: 4, left: 18,
                                      bottom: 20, right: 18)
        box.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = box
        box.widthAnchor.constraint(
            equalTo: scroll.contentView.widthAnchor).isActive = true
        addSubview(scroll)
        card.translatesAutoresizingMaskIntoConstraints = false
        box.addArrangedSubview(card)
        card.widthAnchor.constraint(
            equalTo: box.widthAnchor, constant: -36).isActive = true
        let hint = vHintBox(L("私钥在本机加密存储，保险库密钥保存在 macOS Keychain；同步采用端到端加密（FR-11），服务端无法解密。"))
        hint.translatesAutoresizingMaskIntoConstraints = false
        box.addArrangedSubview(hint)
        hint.widthAnchor.constraint(
            equalTo: box.widthAnchor, constant: -36).isActive = true
        for (i, t) in [L("名称"), L("类型"), L("指纹"),
                       L("生物识别"), L("被引用"), ("")].enumerated() {
            let c = NSTableColumn(identifier: .init("c\(i)"))
            c.title = t
            c.headerCell = TableHeadCell(textCell: t)
            c.resizingMask = []
            c.minWidth = 0
            card.table.addTableColumn(c)
        }
        card.table.dataSource = self
        card.table.delegate = self
        card.table.setAccessibilityIdentifier("kc-table")
        reload()
        teamObserver=NotificationCenter.default.addObserver(forName:.hbVaultChanged,object:nil,queue:.main) { [weak self] note in
            if ["team_access", "host", "key", "cred", "reset"].contains(note.userInfo?["type"] as? String ?? "") { self?.modelRefresh.invalidate() }
        }
        card.sizeColumns = { [weak self] width in
            guard let cols = self?.card.table.tableColumns else { return }
            // Three native actions need 3*26 + 2*4 + 2*14, rather than
            // the prototype's 92pt column containing only two actions.
            vSizeToolColumns(cols, width: width, actionWidth: 114)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let teamObserver { NotificationCenter.default.removeObserver(teamObserver) } }

    override func layout() {
        super.layout()
        let width = min(220, max(24, bounds.width - searchMinimumX - 18))
        search.frame = NSRect(x: bounds.width - width - 18,
                              y: VaultToolbarLayout.controlY(height: VaultToolbarLayout.fieldHeight, in: bounds),
                              width: width, height: VaultToolbarLayout.fieldHeight)
    }

    private func buildBar() {
        let split = VSplit(L("新建密钥"), icon: "plus")
        split.main.onTap = { [weak self] in self?.genKey() }
        split.entries = [
            VMenuEntry(L("生成新密钥")) { [weak self] in
                self?.genKey()
            },
            VMenuEntry(L("导入私钥…")) { [weak self] in
                self?.importKeyBtn()
            },
            VMenuEntry(L("导出全部公钥")) { [weak self] in
                self?.exportAllPub()
            },
            VMenuEntry(L("密码凭据")) { [weak self] in
                self?.newCred()
            },
            VMenuEntry("SSH Agent…") { [weak self] in SSHAgentSettings.present(in:self?.window) },
            VMenuEntry(L("团队共享凭据库…")) { [weak self] in TeamVaultDialog.present(in:self?.window) },
        ]
        split.size()
        split.frame.origin = NSPoint(x: 18,
            y: VaultToolbarLayout.controlY(height: split.frame.height, in: bounds))
        split.autoresizingMask = [.minYMargin]
        split.main.setAccessibilityIdentifier("kc-gen")
        split.dd.setAccessibilityIdentifier("kc-menu")
        addSubview(split)
        var x = 18 + split.frame.width + 8
        for (t, ic, msg) in [
            (L("证书"), "cert", L("导入 SSH 用户证书")),
            (L("Touch ID"), "fingerprint",
             L("Touch ID / 生物识别解锁已在 macOS 生效")),
            (L("FIDO2"), "fido", L("生成 FIDO2 安全密钥")),
        ] {
            let b = HBtn(t, style: .ghost, icon: ic)
            let size = b.paddedContentSize
            b.frame = NSRect(x: x, y: VaultToolbarLayout.controlY(height: size.height, in: bounds),
                             width: size.width, height: size.height)
            b.autoresizingMask = [.minYMargin]
            b.onTap = { [weak self] in
                if ic == "cert" { self?.importCertificate() } else if ic == "fido" { self?.presentFIDO2() } else { self?.showToast(SftpToast(text: msg)) }
            }
            addSubview(b)
            x += b.frame.width + 8
        }
        searchMinimumX = x
        search = VField(placeholder: L("搜索密钥…"), width: 220)
        search.frame.origin = NSPoint(x: bounds.width - 238,
            y: VaultToolbarLayout.controlY(height: search.frame.height, in: bounds))
        search.autoresizingMask = [.minXMargin, .minYMargin]
        search.onChange = { [weak self] in self?.applyFilter() }
        search.entry.setAccessibilityIdentifier("kc-search")
        addSubview(search)
    }
    private func showToast(_ t: SftpToast) {
        OperationFeedback.show(t, from: self)
    }

    func devSelect(id: String) -> Bool {
        guard let i = shown.firstIndex(where: { $0.id == id })
        else { return false }
        card.table.selectRowIndexes(IndexSet(integer: i),
                                    byExtendingSelection: false)
        return true
    }

    func reload() {
        items = []
        // 统计每个 key 被多少 host 引用
        var ref: [String: Int] = [:]
        for h in Vault.shared.list("host") {
            let kid = hb_obj_get_str(h, "key_id").str
            if !kid.isEmpty { ref[kid, default: 0] += 1 }
            let credential = hb_obj_get_str(h,"cred_id").str
            if !credential.isEmpty { ref[credential,default:0] += 1 }
            hb_obj_free(h)
        }
        for o in Vault.shared.list("key") {
            let id = hb_obj_id(o).str
            items.append((id, "key",
                          hb_obj_get_str(o, "name").str,
                          KeyStorage.kind(of: o),
                          hb_obj_get_str(o, "fingerprint").str,
                          Int(hb_obj_get_int(o, "bits", 0)),
                          hb_obj_get_str(o, "created").str,
                          ref[id] ?? 0,
                          hb_obj_get_bool(o, "confirm", false)))
            hb_obj_free(o)
        }
        for o in Vault.shared.list("cred") {
            items.append((hb_obj_id(o).str, "cred",
                          hb_obj_get_str(o, "name").str, L("密码"), "",
                          0, hb_obj_get_str(o, "created").str, ref[hb_obj_id(o).str] ?? 0,
                          false))
            hb_obj_free(o)
        }
        applyFilter()
    }
    private func applyFilter() {
        let q = search?.stringValue.trimmingCharacters(
            in: .whitespaces).lowercased() ?? ""
        shown = q.isEmpty ? items : items.filter {
            "\($0.name) \($0.meta) \($0.fp)".lowercased().contains(q)
        }
        card.table.reloadData()
        card.setRows(shown.count, emptyText: L("无匹配密钥"))
    }

    // MARK: 生成
    @objc private func genKey() {
        let m = HModal(title: L("新建密钥"), icon: "key", iconSize: 13)
        func box(_ control: NSControl) -> NSView { formField(control) }
        let name = NSTextField()
        name.isBordered = false; name.drawsBackground = false; name.focusRingType = .none
        name.font = .systemFont(ofSize: 13); name.hbText = "text"
        name.stringValue = "id_ed25519_new"
        name.setAccessibilityIdentifier("kgen-name")
        let nameGroup = formLabeledGroup(L("密钥名称"), input: box(name))

        let type = NSPopUpButton()
        type.isBordered = false; type.font = .systemFont(ofSize: 13)
        type.addItems(withTitles: ["ED25519", "ECDSA P-256", "RSA 3072", "RSA 4096",
                                  "ED25519-SK (FIDO2)", "ECDSA P-384", "ECDSA P-521"])
        type.menu?.autoenablesItems = false
        type.item(at:4)?.isEnabled = true
        type.setAccessibilityIdentifier("kgen-type")
        let c1 = formLabeledGroup(L("算法"), input: box(type))

        let pp = NSSecureTextField()
        pp.isBordered = false; pp.drawsBackground = false; pp.focusRingType = .none
        pp.font = .systemFont(ofSize: 13); pp.hbText = "text"
        pp.placeholderString = L("可选")
        pp.setAccessibilityIdentifier("kgen-pass")
        let c2 = formLabeledGroup(L("Passphrase（可选）"), input: box(pp))
        m.addBody(formRow(nameGroup, c1, leftWeight: 1.3))

        let bio = Biometric.canEvaluate()
        let bioRow = NSView()
        bioRow.setAccessibilityIdentifier("kgen-confirm-row")
        let confirm = VSwitch(frame: .zero)
        confirm.setAccessibilityIdentifier("kgen-confirm")
        confirm.setAccessibilityRole(.checkBox)
        confirm.setAccessibilityLabel(L("签名需 Touch ID"))
        confirm.setOn(false)
        confirm.isEnabled = bio
        confirm.alphaValue = bio ? 1 : 0.45
        let bioTitle = CheckRowLabel(L("签名需 Touch ID"), role: .boldTitle)
        let help = CheckRowLabel(bio ? "macOS Touch ID" : Biometric.unavailableReason(), role: .detail)
        help.setAccessibilityIdentifier("kgen-confirm-detail")
        confirm.setAccessibilityHelp(help.stringValue)
        let bioLabels = NSStackView(views: [bioTitle, help])
        bioLabels.orientation = .vertical; bioLabels.alignment = .leading; bioLabels.spacing = 2
        [bioLabels, confirm].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            bioRow.addSubview($0)
        }
        NSLayoutConstraint.activate([
            bioLabels.leadingAnchor.constraint(equalTo: bioRow.leadingAnchor),
            bioLabels.trailingAnchor.constraint(equalTo: confirm.leadingAnchor, constant: -10),
            bioLabels.topAnchor.constraint(equalTo: bioRow.topAnchor),
            bioLabels.bottomAnchor.constraint(equalTo: bioRow.bottomAnchor),
            bioTitle.widthAnchor.constraint(equalTo: bioLabels.widthAnchor),
            help.widthAnchor.constraint(equalTo: bioLabels.widthAnchor),
            confirm.trailingAnchor.constraint(equalTo: bioRow.trailingAnchor),
            confirm.centerYAnchor.constraint(equalTo: bioRow.centerYAnchor),
            confirm.widthAnchor.constraint(equalToConstant: 38),
            confirm.heightAnchor.constraint(equalToConstant: 22),
            bioRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
        ])
        m.addBody(bioRow)
        m.addBody(c2)
        let skHelp = NSTextField(wrappingLabelWithString:
            L("ED25519-SK 需要支持 Ed25519 的 FIDO2 安全密钥；选择后会打开设备与 PIN 配置。"))
        skHelp.font = .systemFont(ofSize: 11)
        skHelp.hbText = "text3"
        m.addBody(skHelp)

        m.addFootBtn(L("取消"), style: .gray, accept: false)
        m.addFootBtn(L("生成密钥"), style: .primary, accept: true)
        // Persist before accepting dismissal. A rejected Vault write must
        // leave the same secure editor and selected algorithm ready to retry.
        m.permitsDismissal = { [weak self, weak m] accepted in
            guard accepted else { return true }
            guard let self, let m else { return false }
            let t: hb_key_type
            var bits = 0
            switch type.indexOfSelectedItem {
            case 1: t = HB_KEY_ECDSA_P256
            case 5: t = HB_KEY_ECDSA_P384
            case 6: t = HB_KEY_ECDSA_P521
            case 2: t = HB_KEY_RSA; bits = 3072
            case 3: t = HB_KEY_RSA; bits = 4096
            case 0: t = HB_KEY_ED25519
            case 4:
                self.presentFIDO2(parent:m,name:name.stringValue,confirm:bio && confirm.isOn) { [weak m] in m?.dismiss(false) }
                return false
            default: return false
            }
            guard KeyOps.generate(type: t, bits: bits,
                name: name.stringValue, pass: pp.stringValue,
                confirm: bio && confirm.isOn, source: self, failureSource: m) != nil else { return false }
            self.reload()
            return true
        }
        m.present(kind: "kgen", in: window) { _ in
            pp.stringValue = ""
        }
    }

    private func presentFIDO2(parent:HModal?=nil,name:String="id_ed25519_sk",confirm:Bool=false,completed:(()->Void)?=nil) {
        guard let owner=parent?.window ?? window else { return }
        DispatchQueue.global(qos:.userInitiated).async { [weak self,weak owner] in
            var devices:UnsafeMutablePointer<hb_fido_device>?,count=0
            let code=hb_fido_devices(&devices,&count)
            let choices=(0..<count).compactMap { i -> (String,String)? in
                guard let path=devices?[i].path,let title=devices?[i].name else { return nil }
                return (String(cString:path),String(cString:title))
            }
            hb_fido_devices_free(devices,count)
            DispatchQueue.main.async { [weak self,weak owner] in
                guard let self,let owner,owner.isVisible else { return }
                guard code == HB_OK,!choices.isEmpty else {
                    OperationFeedback.info(L("未发现可用的 FIDO2 安全密钥。请插入 USB 安全密钥，或连接受支持的 NFC 读卡器后重试。"),in:parent ?? self,kind:.err);return
                }
                let modal=HModal(title:L("生成 FIDO2 安全密钥"),icon:"fido")
                let label=NSTextField(string:name),device=NSPopUpButton(),pin=NSSecureTextField()
                label.setAccessibilityIdentifier("fido-name");device.setAccessibilityIdentifier("fido-device");pin.setAccessibilityIdentifier("fido-pin")
                device.addItems(withTitles:choices.map {$0.1})
                modal.addBody(formLabeledGroup(L("密钥名称"),input:formField(label)))
                modal.addBody(formLabeledGroup(L("安全密钥设备"),input:formField(device)))
                modal.addBody(formLabeledGroup(L("安全密钥 PIN（可选，仅本次使用）"),input:formField(pin)))
                modal.addBody(vHintBox(L("按生成后请触碰安全密钥。硬件私钥不离开设备；保险库只加密保存句柄。PIN 不保存，不支持的设备会报错。Mac 的 NFC 需要外接 PCSC 读卡器。")))
                let status=vWrappedLabel("",font:.systemFont(ofSize:12),token:"text2");modal.addBody(status)
                modal.addFootBtn(L("取消"),accept:false);modal.addFootBtn(L("生成密钥"),style:.primary,accept:true)
                var active=true,busy=false
                modal.permitsDismissal={ [weak self,weak modal] accept in
                    guard accept else { return true }
                    guard !busy,let self,let modal,choices.indices.contains(device.indexOfSelectedItem) else { return false }
                    busy=true;device.isEnabled=false;label.isEnabled=false;pin.isEnabled=false
                    let path=choices[device.indexOfSelectedItem].0,keyName=label.stringValue.isEmpty ? "id_ed25519_sk" : label.stringValue
                    let secret=hb_secret_strdup(pin.stringValue);pin.stringValue=""
                    status.stringValue=L("请触碰安全密钥；最多等待 25 秒。取消后不会保存生成结果。")
                    DispatchQueue.global(qos:.userInitiated).async {
                        var key=hb_key_info(),error:UnsafeMutablePointer<CChar>?
                        let code=hb_fido_generate(path,secret,keyName,&key,&error)
                        if let secret { hb_secret_free(secret) }
                        let detail=error.map {String(cString:$0)} ?? "";free(error)
                        DispatchQueue.main.async { [weak self,weak modal] in
                            defer { hb_key_info_clear(&key) }
                            guard active,let self,let modal,modal.window?.sheetParent != nil else { return }
                            busy=false;device.isEnabled=true;label.isEnabled=true;pin.isEnabled=true
                            guard code == HB_OK else { status.stringValue=L("安全密钥生成失败，请检查设备与 PIN 后重试")+(detail.isEmpty ? "" : ": "+detail);return }
                            guard let vault=Vault.shared.vault else { status.stringValue=L("保险库尚未就绪，无法保存密钥");return }
                            switch KeyStorage.saveSecurityKey(vault:vault,key:key,name:keyName,confirm:confirm) {
                            case .success:self.reload();modal.dismiss(false);completed?()
                            case .failure:status.stringValue=L("无法保存安全密钥，请重试")
                            }
                        }
                    }
                    return false
                }
                modal.present(kind:"fido-generation",in:owner) { _ in active=false;pin.stringValue="" }
            }
        }
    }

    private func importCertificate() {
        guard let owner=window else { return }
        let picker=NSOpenPanel();picker.canChooseDirectories=false;picker.allowsMultipleSelection=false
        picker.beginSheetModal(for:owner) { [weak self,weak owner] result in
            guard result == .OK,let self,let owner,let url=picker.url else { return }
            guard let data=try? Data(contentsOf:url,options:.mappedIfSafe),data.count<=131072,
                  let line=String(data:data,encoding:.utf8) else {
                OperationFeedback.info(L("无法读取 SSH 证书文件"),in:self,kind:.err);return
            }
            let keys=Vault.shared.list("key");defer { keys.forEach { hb_obj_free($0) } }
            var matches:[(String,String,CertificateStorage.Details)]=[]
            for key in keys {
                if let details=CertificateStorage.inspect(line,publicKey:hb_obj_get_str(key,"public").str) {
                    matches.append((hb_obj_id(key).str,hb_obj_get_str(key,"name").str,details))
                }
            }
            guard let first=matches.first else {
                OperationFeedback.info(L("证书无效、已过期、尚未生效，或没有匹配的私钥；请先导入对应私钥。"),in:self,kind:.err);return
            }
            let modal=HModal(title:L("导入 SSH 用户证书"),icon:"cert")
            let select=NSPopUpButton();select.addItems(withTitles:matches.map { $0.1 })
            select.setAccessibilityIdentifier("certificate-key")
            modal.addBody(formLabeledGroup(L("匹配的密钥"),input:formField(select)))
            let d=first.2
            let expiry=d.validBefore == UInt64.max ? L("永久") : Date(timeIntervalSince1970:Double(d.validBefore)).description
            modal.addBody(vWrappedLabel(L("授权主体")+": "+(d.principals.isEmpty ? L("由服务器决定") : d.principals)+"\n"+L("有效期至")+": "+expiry+"\nCA: "+d.caFingerprint,font:.systemFont(ofSize:12),token:"text2"))
            modal.addBody(vHintBox(L("本机验证证书签名、有效期和密钥匹配；CA 信任及账号授权由 SSH 服务器决定。在主机认证方式中选择 SSH 证书认证。")))
            modal.addFootBtn(L("取消"),accept:false);modal.addFootBtn(L("导入"),style:.primary,accept:true)
            modal.permitsDismissal={ [weak self,weak modal] accept in
                guard accept else { return true }
                guard let self,let modal,let vault=Vault.shared.vault,matches.indices.contains(select.indexOfSelectedItem) else { return false }
                switch CertificateStorage.attach(vault:vault,keyID:matches[select.indexOfSelectedItem].0,line:line) {
                case .success:self.reload();return true
                case .failure:OperationFeedback.info(L("无法保存 SSH 证书，请重试"),in:modal,kind:.err);return false
                }
            }
            modal.present(kind:"certificate-import",in:owner) { _ in }
        }
    }

    // MARK: 编辑（名称/确认签名）
    private func editKey(id: String) {
        guard let it = items.first(where: { $0.id == id }),
              it.kind == "key",
              let o = Vault.shared.get(id) else { return }
        defer { hb_obj_free(o) }
        let modal = HModal(title: L("编辑密钥"), icon: "key")
        let name = NSTextField()
        name.stringValue = hb_obj_get_str(o, "name").str
        name.setAccessibilityIdentifier("kedit-name")
        name.setAccessibilityLabel(L("名称"))
        modal.addBody(formLabeledGroup(L("名称"), input: formField(name)))
        if let details=CertificateStorage.inspect(hb_obj_get_str(o,"certificate").str,publicKey:hb_obj_get_str(o,"public").str) {
            modal.addBody(vWrappedLabel(L("SSH 证书认证")+" · "+details.keyID+"\n"+details.principals+"\nCA: "+details.caFingerprint,font:.systemFont(ofSize:12),token:"text2"))
        }
        // FR-02：签名需 Touch ID —— 数据模型上是 key.confirm（Linux 语义
        // "使用前确认"）。有生物识别 → 用 LAContext 评估；没有（VM）→
        // 选项禁用并说明原因，已置位的密钥仍按确认框执行。
        let bio = Biometric.canEvaluate()
        let conf = NSButton(checkboxWithTitle:
            bio ? L("签名需 Touch ID") : L("每次用此密钥签名前先确认"),
            target: nil, action: nil)
        conf.state = hb_obj_get_bool(o, "confirm", false) ? .on : .off
        conf.isEnabled = bio
        conf.font = .systemFont(ofSize: 13)
        conf.hbContentTint = "text"
        conf.setAccessibilityIdentifier("kedit-confirm")
        modal.addBody(conf)
        if !bio {
            modal.addBody(vWrappedLabel(L("此设备没有可用的 Touch ID，已开启的密钥仍可要求确认。"),
                font: .systemFont(ofSize: 11.5), token: "text3"))
        }
        modal.addFootBtn(L("取消"), accept: false)
        modal.addFootBtn(L("保存"), style: .primary, accept: true)
        modal.permitsDismissal = { [weak self, weak modal] accepted in
            guard accepted else { return true }
            guard let self, let modal, let vault = Vault.shared.vault else { return false }
            // Read and patch under the same Vault transaction. A retained
            // object snapshot could overwrite concurrent metadata or revive
            // a key deleted while its editor was open.
            let result = hb_vault_update_key_metadata(vault, id, name.stringValue,
                bio ? (conf.state == .on ? 1 : 0) : -1)
            guard result == HB_OK else {
                OperationFeedback.info(result == HB_ERR_NOT_FOUND ? L("密钥不存在或已删除")
                    : L("保存密钥失败，请重试。"), in: modal, kind: .err)
                return false
            }
            self.reload()
            return true
        }
        modal.present(kind: "kedit", in: window) { _ in }
    }

    // MARK: 导入
    @objc private func importKeyBtn() { importKey(path: nil) }
    func importKey(path: String?) {
        var p = path
        if p == nil {
            let op = NSOpenPanel()
            op.showsHiddenFiles = true
            guard op.runModal() == .OK, let u = op.url else { return }
            p = u.path
        }
        guard let p else { return }
        KeyOps.presentImport(path: p, from: self) { [weak self] _ in self?.reload() }
    }
    func doImport(path: String, pass: String) {
        _ = KeyOps.doImport(path: path, pass: pass, window: window)
        reload()
    }

    // MARK: 公钥
    func copyPub(id: String, write: (String) -> Bool = { ClipboardCopy.write($0) }) {
        let object = Vault.shared.get(id)
        defer { object.map { hb_obj_free($0) } }
        let pub = object.flatMap { hb_obj_get_str($0, "public")?.str }
        ClipboardCopy.publish(pub, success: L("公钥已复制"), from: self,
                              missing: L("公钥不可用，请先导入或生成密钥"), write: write)
    }
    func exportAllPub(path: String? = nil) {
        VaultFileActions.export(.publicKeys, from: self, path: path)
    }

    // MARK: 密码凭据
    @objc private func newCred() {
        credentialEditor(id:nil)
    }
    private func credentialEditor(id:String?) {
        let modal = HModal(title: id == nil ? L("新建密码凭据") : L("编辑密码凭据"), icon: "key")
        let name = NSTextField()
        if let id, let object = Vault.shared.get(id) {
            name.stringValue = hb_obj_get_str(object,"name").str; hb_obj_free(object)
        }
        name.setAccessibilityIdentifier("cred-name")
        name.setAccessibilityLabel(L("名称"))
        modal.addBody(formLabeledGroup(L("名称"), input: formField(name, placeholder: L("名称"))))
        let pw = NSSecureTextField()
        pw.setAccessibilityIdentifier("cred-pass")
        pw.setAccessibilityLabel(L("密码"))
        modal.addBody(formLabeledGroup(L("密码"), input: formField(pw, placeholder:id == nil ? L("密码") : L("留空保留原密码"))))
        modal.addFootBtn(L("取消"), accept: false)
        modal.addFootBtn(L("保存"), style: .primary, accept: true)
        modal.permitsDismissal = { [weak self, weak modal] accepted in
            guard accepted else { return true }
            guard let self, let modal else { return false }
            guard id != nil || !pw.stringValue.isEmpty else {
                OperationFeedback.info(L("请输入密码"), in: modal, kind: .err)
                return false
            }
            guard let vault = Vault.shared.vault else {
                OperationFeedback.info(L("保存密码凭据失败，请重试。"), in: modal, kind: .err)
                return false
            }
            let result: hb_err
            if let id {
                result = hb_vault_update_credential(vault,id,name.stringValue,pw.stringValue.isEmpty ? nil : pw.stringValue)
            } else if let object = hb_obj_new("cred") {
                defer { hb_obj_free(object) }
                hb_obj_set_str(object,"name",name.stringValue)
                hb_obj_set_int(object,"created",Int64(Date().timeIntervalSince1970))
                result = hb_vault_create_credential(vault,object,pw.stringValue)
            } else { result = HB_ERR_NOMEM }
            guard result == HB_OK else {
                OperationFeedback.info(L("保存密码凭据失败，请重试。"), in: modal, kind: .err)
                return false
            }
            self.reload()
            OperationFeedback.info(L("密码凭据已保存到保险库"), in: self, kind: .ok)
            return true
        }
        modal.present(kind: "cred", in: window) { _ in
            pw.stringValue = ""
        }
    }

    // MARK: 删除（级联）
    private func del(id: String) {
        guard let it = items.first(where: { $0.id == id }) else { return }
        // 引用计数：多少 host.key_id == it.id
        let refs = Vault.shared.list("host").filter {
            let k = hb_obj_get_str($0, it.kind == "key" ? "key_id" : "cred_id").str == it.id
            hb_obj_free($0); return k
        }.count
        let a = NSAlert()
        a.messageText = it.kind == "key" ? L("删除密钥") : L("删除密码凭据")
        a.informativeText = String(format: L("确定删除 %@？"), it.name)
            + (refs > 0 ? "\n" + String(format: it.kind == "key" ? L("%d 台主机引用它，删除后将移除密钥引用并改用自动认证（Agent／默认密钥／密码）。") : L("%d 台主机引用它，删除后将改为每次连接时输入密码。"), refs) : "")
            + "\n" + L("删除后 9 秒内可撤销。")
        a.addButton(withTitle: L("删除")); a.addButton(withTitle: L("取消"))
        if #available(macOS 11.0, *) { a.buttons[0].hasDestructiveAction = true }
        a.alertStyle = .warning
        DialogRegistry.shared.present(alert: a, kind: "kdel",
                                      in: window) { [weak self] ok in
            guard ok, let self else { return }
            DeletionFeedback.delete(id: it.id, type: it.kind, title: it.name, from: self,
                didChange: { [weak self] in self?.reload() })
        }
    }

    func numberOfRows(in t: NSTableView) -> Int { shown.count }
    func tableView(_ t: NSTableView, rowViewForRow row: Int)
        -> NSTableRowView? { let view = VTableRowView(); view.hasBottomSeparator = row < shown.count-1; return view }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?,
                   row: Int) -> NSView? {
        let it = shown[row]
        let col = c?.identifier.rawValue ?? ""
        switch col {
        case "c0":
            let s = NSStackView()
            s.orientation = .horizontal
            s.alignment = .centerY
            s.spacing = TableBodyTypography.size(TableBodyTypography.text(" ", role: .bold)).width
            s.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
            let iv = NSImageView()
            iv.image = hbInheritedIcon("key", size: 16, in: iv)
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.widthAnchor.constraint(equalToConstant: 16).isActive = true
            iv.heightAnchor.constraint(equalToConstant: 16).isActive = true
            s.addArrangedSubview(iv)
            s.addArrangedSubview(ToolTextLabel(it.name, role: .bold, horizontalPadding: 0))
            return s
        case "c1":
            return vToolLabel(it.meta.lowercased() == "ed25519" ? "ED25519" :
                (it.bits > 0 ? "\(it.meta.uppercased()) \(it.bits)" : it.meta))
        case "c2":
            let label = vToolLabel(it.fp.isEmpty
                ? (it.kind == "cred" ? "••••••" : "—") : it.fp,
                mono: true)
            label.lineBreakMode = .byTruncatingMiddle; label.toolTip = it.fp
            return label
        case "c3":
            let wrap = NSView()
            let p = it.bio ? VPill(L("Touch ID"), kind: .on)
                : VPill(L("关闭"), kind: .off, dot: false)
            p.translatesAutoresizingMaskIntoConstraints = false
            wrap.addSubview(p)
            NSLayoutConstraint.activate([
                p.leadingAnchor.constraint(
                    equalTo: wrap.leadingAnchor, constant: 14),
                p.centerYAnchor.constraint(
                    equalTo: wrap.centerYAnchor),
            ])
            return wrap
        case "c4":
            return vToolLabel(it.usedBy > 0
                ? String(format: L("%d 台主机"), it.usedBy) : L("0 台主机"))
        default:
            let s = NSStackView()
            s.orientation = .horizontal
            s.spacing = 4
            s.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
            if it.id.hasPrefix("team:") {
                if it.kind == "key" {
                    let copy=VIconBtn(icon:"link",role:.table);copy.toolTip=L("复制公钥")
                    copy.onTap={ [weak self] in self?.copyPub(id:it.id) };s.addArrangedSubview(copy)
                }
                let manage=VIconBtn(icon:"key",role:.table)
                manage.toolTip=L("在团队库中管理")
                let access=String(it.id.dropFirst(5).prefix(36))
                manage.onTap={ [weak self] in TeamVaultDialog.present(in:self?.window,selected:access) }
                s.addArrangedSubview(manage)
                return s
            }
            if it.kind == "key" {
                let cb = VIconBtn(icon: "link", role: .table)
                cb.toolTip = L("复制公钥")
                cb.onTap = { [weak self] in self?.copyPub(id: it.id) }
                cb.setAccessibilityIdentifier("kc-copy-\(it.id)")
                s.addArrangedSubview(cb)
                let eb = VIconBtn(icon: "wand", role: .table)
                eb.toolTip = L("编辑")
                eb.onTap = { [weak self] in self?.editKey(id: it.id) }
                eb.setAccessibilityIdentifier("kc-edit-\(it.id)")
                s.addArrangedSubview(eb)
            } else {
                let edit = VIconBtn(icon:"edit",role:.table)
                edit.toolTip = L("编辑密码凭据")
                edit.setAccessibilityIdentifier("kc-edit-"+it.id)
                edit.onTap = { [weak self] in self?.credentialEditor(id:it.id) }
                s.addArrangedSubview(edit)
            }
            let db = VIconBtn(icon: "trash", kind: .del, role: .table)
            db.toolTip = L("删除密钥")
            db.onTap = { [weak self] in self?.del(id: it.id) }
            db.setAccessibilityIdentifier("kc-del-\(it.id)")
            s.addArrangedSubview(db)
            return s
        }
    }
}

/// 密钥生成/导入（KeychainPage 与 HostForm 内联复用）。返回新 key id。
enum KeyOps {
    @discardableResult
    static func generate(type: hb_key_type, bits: Int, name: String, pass: String,
                         confirm: Bool = false, source: NSView? = nil,
                         failureSource: NSView? = nil) -> String? {
        guard let vault = Vault.shared.vault else {
            if let source = failureSource ?? source {
                OperationFeedback.info(L("保险库尚未就绪，无法保存密钥"), in: source, kind: .err)
            }
            return nil
        }
        return report(KeyStorage.generate(vault: vault, type: type, bits: bits,
            name: name, pass: pass, confirm: confirm), importing: false, in: source,
            failureSource: failureSource)
    }
    @discardableResult
    static func doImport(path: String, pass: String, window: NSWindow?,
                         failureSource: NSView? = nil) -> String? {
        guard let vault = Vault.shared.vault else {
            if let source = failureSource ?? window?.contentView {
                OperationFeedback.info(L("保险库尚未就绪，无法保存密钥"), in: source, kind: .err)
            }
            return nil
        }
        return report(KeyStorage.importKey(vault: vault, path: path, pass: pass),
                      importing: true, in: window?.contentView, failureSource: failureSource)
    }
    /// Both import entry points retain the selected file and native secure
    /// editor until inspection and atomic persistence have actually succeeded.
    static func presentImport(path: String, from source: NSView, imported: @escaping (String) -> Void) {
        guard let owner = source.window else { return }
        let modal = HModal(title: L("私钥口令（无口令留空）"), icon: "key")
        let file = vWrappedLabel(URL(fileURLWithPath: path).lastPathComponent,
            font: .systemFont(ofSize: 13), token: "text2")
        file.toolTip = path
        file.setAccessibilityIdentifier("kimp-file")
        modal.addBody(file)
        let password = NSSecureTextField()
        password.setAccessibilityIdentifier("kimp-pass")
        password.setAccessibilityLabel(L("口令（可空）"))
        modal.addBody(formLabeledGroup(L("口令（可空）"),
            input: formField(password, placeholder: L("口令（可空）"))))
        modal.addFootBtn(L("取消"), accept: false)
        modal.addFootBtn(L("导入"), style: .primary, accept: true)
        modal.permitsDismissal = { [weak source, weak modal, weak owner] accepted in
            guard accepted else { return true }
            guard let source, let modal, let owner, source.window === owner,
                  modal.window?.sheetParent != nil else { return false }
            guard let id = doImport(path: path, pass: password.stringValue,
                window: owner, failureSource: modal) else { return false }
            imported(id)
            return true
        }
        modal.present(kind: "kimport", in: owner) { _ in password.stringValue = "" }
    }
    private static func report(_ result: Result<KeyStorage.Saved, KeyStorage.Failure>,
                               importing: Bool, in source: NSView?, failureSource: NSView? = nil) -> String? {
        switch result {
        case .success(let saved):
            if let source {
                var text = String(format: importing
                    ? L("密钥「%@」已导入本地保险库") : L("密钥「%@」已生成并保存到本地保险库"), saved.name)
                if importing && saved.sourceEncrypted {
                    text += "\n" + L("源口令不会保存，使用时按需询问并验证。")
                }
                OperationFeedback.info(text, in: source, kind: .ok)
            }
            return saved.id
        case .failure(let error):
            let text: String
            switch error {
            case .generation: text = L("密钥生成失败，请重试或更换算法。")
            case .inspection(let code):
                text = code == HB_ERR_PASSPHRASE ? L("口令错误或需要口令") : L("无法识别或读取私钥文件")
            case .persistence: text = L("密钥未保存：无法写入保险库，请检查可用空间或权限后重试。")
            }
            if let source = failureSource ?? source { OperationFeedback.info(text, in: source, kind: .err) }
            return nil
        }
    }
}
