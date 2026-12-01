import AppKit
import CHarbor
import HarborKit

/// Native inline onboarding. Only the final explicit save path writes a host;
/// connection events, host-key challenges and secret prompts drive later steps.
final class SSHOnboardingPage: NSScrollView, NSTextFieldDelegate {
    enum Phase { case username, authentication, connecting, hostKey, secret }
    private(set) var phase: Phase
    private(set) var host: HostRec
    private(set) var busy = false
    var onConnect: ((HostRec,String?) -> Void)?
    var onClose: (() -> Void)?
    var onAdvancedSaved: ((HostRec,String?) -> Void)?
    let username = NSTextField()
    let password = NSSecureTextField()
    let keyPicker = NSPopUpButton()
    let progress = SSHOnboardingProgress()
    private let persistence: QuickSSHHostStore
    private(set) var preferNoSave = false
    private var savedHostID:String?
    private let content = FlippedView(), header = NSView(), segments = NSView(), actions = NSView()
    private let tile = NSView(), glyph = NSImageView()
    private let nameLabel = NSTextField(labelWithString:""), addressLabel = NSTextField(labelWithString:"")
    private let logToggle = SSHFlowButton(L("显示日志"))
    private let userBox: SSHFloatingField
    let passwordBox: SSHFloatingField
    private let keyBox: SSHFloatingField
    private let passwordButton = SSHFlowButton(L("密码"),kind:.segment,glyph:"lock")
    private let keyButton = SSHFlowButton(L("公钥"),kind:.segment,glyph:"key")
    private let closeButton = SSHFlowButton(L("关闭")), editButton = SSHFlowButton(L("编辑"))
    private let split = NSView(), splitSurface = NSView(), divider = NSView()
    private let submitButton = SSHFlowButton(L("继续并保存"),kind:.primary)
    private let moreButton = SSHFlowButton(L("更多连接选项"),kind:.primary,glyph:"chevDown")
    private let continueButton = SSHFlowButton(L("仅本次继续"),kind:.menu)
    private let splitMenu = SSHFlowMenuSurface()
    private let trustText = NSTextField(wrappingLabelWithString:""), trustBox = NSView()
    private let trustButton = SSHFlowButton(L("信任并继续"),kind:.primary)
    private let errorLabel = NSTextField(wrappingLabelWithString:"")
    private let detailsButton = SSHFlowButton(L("技术详情"),kind:.ghost,glyph:"chevron-r")
    private let detailsLabel = NSTextField(wrappingLabelWithString:"")
    private let logBox = NSView(), logLabel = NSTextField(wrappingLabelWithString:"")
    private var logs = NSMutableAttributedString()
    private var method = "password", selectedKey = ""
    private var identityFileChoice:String?
    private var keySelectionReady = false
    private var logHidden = true, menuOpen = false, detailsOpen = false
    private var networkStage: Int?, failure = false, active = true
    private var pendingTrust: ((Bool) -> Void)?, pendingSecret: ((String?) -> Void)?
    private var observer: NSObjectProtocol?, keyObserver: NSObjectProtocol?, menuMonitor: Any?
    private weak var editorWindow: NSWindow?

    convenience init(target:SSHQuickTarget,persistence:QuickSSHHostStore = QuickSSHHostStore()) {
        self.init(host:target.host,persistence:persistence)
    }
    init(host:HostRec,persistence:QuickSSHHostStore = QuickSSHHostStore()) {
        self.host = host; phase = host.user.isEmpty ? .username : .authentication
        savedHostID = host.id.isEmpty ? nil : host.id
        preferNoSave = !host.id.isEmpty && (host.auth == "ask" || host.user.isEmpty)
        if host.auth == "key" {
            method = "key"; selectedKey = host.keyId
            if host.keyId.isEmpty,!host.identityFile.isEmpty { identityFileChoice = host.identityFile; selectedKey = "$identity-file" }
        }

        self.persistence = persistence
        userBox = SSHFloatingField(L("用户名"),control:username)
        passwordBox = SSHFloatingField(L("密码"),control:password,secure:true)
        keyBox = SSHFloatingField(L("公钥"),control:keyPicker)
        super.init(frame:.zero)
        setAccessibilityIdentifier("ssh-onboarding")
        drawsBackground = false; hasVerticalScroller = true; autohidesScrollers = true
        content.wantsLayer = true; content.layer?.hbBg = "content"; documentView = content
        [header,progress,userBox,segments,passwordBox,keyBox,actions,trustBox,errorLabel,detailsButton,detailsLabel,logBox,splitMenu].forEach { content.addSubview($0) }
        tile.wantsLayer = true; tile.layer?.cornerRadius = 12; tile.layer?.backgroundColor = Theme.RGBA(0x0b4a80).color.cgColor
        glyph.image = hbIcon("server",size:20,tint:.white); tile.addSubview(glyph)
        header.addSubview(tile); header.addSubview(nameLabel); header.addSubview(addressLabel); header.addSubview(logToggle)
        nameLabel.font = .systemFont(ofSize:15,weight:.bold); nameLabel.hbText = "text"; nameLabel.lineBreakMode = .byTruncatingTail
        addressLabel.font = .systemFont(ofSize:12); addressLabel.hbText = "text3"; addressLabel.lineBreakMode = .byTruncatingTail
        nameLabel.stringValue = host.label; addressLabel.stringValue = "SSH \(host.address):\(host.port)"
        segments.wantsLayer = true; segments.layer?.cornerRadius = 10
        segments.layer?.hbBgResolver = { (Theme.isDark ? Theme.subtle : Theme.RGBA(0xe3e7ed)).color.cgColor }
        segments.addSubview(passwordButton); segments.addSubview(keyButton)
        [closeButton,editButton,split].forEach { actions.addSubview($0) }
        split.wantsLayer = true; split.layer?.cornerRadius = 9; split.layer?.masksToBounds = false
        if #available(macOS 14, *) { split.clipsToBounds = false }
        let splitShadow = NSShadow(); splitShadow.shadowColor = Theme.blue.color.withAlphaComponent(0.24)
        splitShadow.shadowBlurRadius = 1; splitShadow.shadowOffset = NSSize(width:0,height:-1); split.shadow = splitShadow
        splitSurface.wantsLayer = true; splitSurface.layer?.cornerRadius = 9; splitSurface.layer?.masksToBounds = true; splitSurface.layer?.hbBg = "blue"
        split.addSubview(splitSurface)
        submitButton.joinsSplit = true; moreButton.joinsSplit = true
        splitSurface.addSubview(submitButton); splitSurface.addSubview(moreButton)
        divider.wantsLayer = true; divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.28).cgColor; splitSurface.addSubview(divider)
        moreButton.text = ""; moreButton.setAccessibilityLabel(L("更多连接选项")); moreButton.toolTip = L("更多连接选项")
        splitMenu.addSubview(continueButton); splitMenu.isHidden = true
        trustBox.wantsLayer = true; trustBox.layer?.cornerRadius = 10; trustBox.layer?.hbBg = "tableHead"
        trustText.font = .systemFont(ofSize:12); trustText.hbText = "text"; trustText.isSelectable = true
        trustBox.addSubview(trustText); trustBox.addSubview(trustButton)
        errorLabel.font = .systemFont(ofSize:12); errorLabel.hbText = "red"
        detailsLabel.font = .systemFont(ofSize:11); detailsLabel.hbText = "text3"; detailsLabel.isSelectable = true
        logBox.wantsLayer = true; logBox.layer?.cornerRadius = 10; logBox.layer?.hbBg = "subtle"
        logBox.layer?.borderWidth = 1; logBox.layer?.hbBorder = "line"
        logLabel.font = .systemFont(ofSize:12); logLabel.hbText = "text"; logLabel.isSelectable = true; logBox.addSubview(logLabel)
        for (view,id) in [(username as NSView,"username"),(password,"password"),(passwordBox.revealed!,"password-visible"),(passwordBox.eye,"password-eye"),(keyPicker,"key"),(passwordButton,"password-mode"),(keyButton,"key-mode"),(closeButton,"close"),(editButton,"edit"),(submitButton,"submit"),(moreButton,"more"),(continueButton,"continue"),(splitMenu,"menu"),(logToggle,"logs"),(logBox,"log-card"),(errorLabel,"error"),(detailsButton,"details"),(trustText,"fingerprint"),(trustButton,"trust")] {
            view.setAccessibilityIdentifier("ssh-onboarding-"+id)
        }
        username.delegate = self; password.delegate = self; passwordBox.revealed?.delegate = self
        username.stringValue = host.user
        closeButton.fire = { [weak self] in self?.requestClose() }
        editButton.fire = { [weak self] in self?.editHost() }
        submitButton.fire = { [weak self] in self?.submit(save:!(self?.preferNoSave ?? false)) }
        continueButton.fire = { [weak self] in self?.submit(save:self?.preferNoSave ?? false) }
        moreButton.fire = { [weak self] in self?.setMenuOpen(!(self?.menuOpen ?? false)) }
        moreButton.onArrow = { [weak self] in self?.setMenuOpen(true); self?.window?.makeFirstResponder(self?.continueButton) }
        passwordButton.fire = { [weak self] in self?.setMethod("password") }
        keyButton.fire = { [weak self] in self?.setMethod("key") }
        passwordButton.onArrow = { [weak self] in self?.setMethod("key"); self?.window?.makeFirstResponder(self?.keyButton) }
        keyButton.onArrow = { [weak self] in self?.setMethod("password"); self?.window?.makeFirstResponder(self?.passwordButton) }
        logToggle.fire = { [weak self] in
            guard let self else { return }; self.logHidden.toggle(); self.refresh()
            if !self.logHidden {
                ViewEntrance.show(self.logBox,duration:0.32,offset:8,
                                  timingFunction:CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1))
            }
        }
        detailsButton.fire = { [weak self] in guard let self else { return }; self.detailsOpen.toggle(); self.refresh() }
        keyPicker.target = self; keyPicker.action = #selector(keySelected)
        keyObserver = NotificationCenter.default.addObserver(forName:.hbVaultChanged,object:nil,queue:.main) { [weak self] note in
            if note.userInfo?["type"] as? String == "key" { self?.reloadKeys() }
        }
        reloadKeys(); refresh()
    }
    required init?(coder:NSCoder) { nil }
    deinit {
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let menuMonitor { NSEvent.removeMonitor(menuMonitor) }
    }
    func focusInitial() {
        guard active, window != nil else { return }
        if phase == .username { window?.makeFirstResponder(username) }
        else if phase == .authentication || phase == .secret { window?.makeFirstResponder(method == "key" && phase != .secret ? keyPicker : passwordBox.activeField) }
        else if phase == .hostKey { window?.makeFirstResponder(closeButton) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        if let window {
            observer = NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:window,queue:.main) { [weak self] _ in self?.setMenuOpen(false) }
        } else { setMenuOpen(false) }
    }
    override func viewDidHide() { super.viewDidHide(); setMenuOpen(false) }
    func animateEntrance() {
        for (view,delay) in [(header,0.0),(progress,0.05),(segments,0.08),(userBox,0.09),(passwordBox,0.11),(keyBox,0.11),(actions,phase == .username ? 0.13 : 0.14)] where !view.isHidden {
            ViewEntrance.show(view,duration:0.26,offset:8,delay:delay)
        }
    }
    private func setMenuOpen(_ open: Bool) {
        menuOpen = open && !busy && (phase == .username || phase == .authentication)
        moreButton.glyphRotated = menuOpen
        splitMenu.isHidden = !menuOpen
        if let menuMonitor { NSEvent.removeMonitor(menuMonitor); self.menuMonitor = nil }
        if menuOpen {
            ViewEntrance.show(splitMenu,duration:0.16,offset:8,key:"harbor-menu-entry",
                timingFunction:CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1))
            menuMonitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.keyDown]) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                if event.type == .keyDown && event.keyCode == 53 {
                    self.setMenuOpen(false); self.window?.makeFirstResponder(self.moreButton); return nil
                }
                if event.type != .keyDown {
                    let p = self.content.convert(event.locationInWindow,from:nil)
                    if !self.splitMenu.frame.contains(p) && !self.split.convert(self.split.bounds,to:self.content).contains(p) { self.setMenuOpen(false) }
                }
                return event
            }
        }
        needsLayout = true
    }
    private func setMethod(_ value: String) {
        guard phase == .authentication, !busy else { return }
        method = value; setMenuOpen(false); refresh(); focusInitial()
    }
    @objc private func keySelected() { selectedKey = keyPicker.selectedItem?.representedObject as? String ?? "" }
    private func reloadKeys() {
        let prior = selectedKey
        keyPicker.removeAllItems()
        for key in Vault.shared.list("key") {
            defer { hb_obj_free(key) }
            let id = hb_obj_id(key).str, name = hb_obj_get_str(key,"name").str
            let type = hb_obj_get_str(key,"keytype").str
            let label = (name.isEmpty ? id : name) + " · " + type + (hb_obj_get_bool(key,"confirm",false) ? " · "+L("每次使用需确认") : "")
            keyPicker.addItem(withTitle:label); keyPicker.lastItem?.representedObject = id
        }
        if let file = identityFileChoice {
            keyPicker.insertItem(withTitle:String(format:L("密钥文件 · %@"),file),at:0)
            keyPicker.item(at:0)?.representedObject = "$identity-file"
        }
        let available = keyPicker.numberOfItems > 0
        if !available { keyPicker.addItem(withTitle:L("暂无可用密钥，请先导入或生成")) }
        else if let item = keyPicker.itemArray.first(where: { $0.representedObject as? String == prior }) { keyPicker.select(item) }
        else if keySelectionReady || !prior.isEmpty {
            keyPicker.insertItem(withTitle:L("请选择一个密钥"),at:0); keyPicker.selectItem(at:0)
        }
        keySelectionReady = true
        selectedKey = keyPicker.selectedItem?.representedObject as? String ?? ""
        keyPicker.isEnabled = available
    }
    func submit(save: Bool) {
        guard active, !busy else { return }
        setMenuOpen(false)
        if phase == .username {
            let user = username.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !user.isEmpty, !user.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespaces.contains($0) }) else {
                showError(L("请输入用户名")); focusInitial(); return
            }
            host.user = user; preferNoSave = !save; phase = .authentication; errorLabel.stringValue = ""
            refresh(); animateEntrance(); focusInitial(); return
        }
        if phase == .secret {
            let secret = passwordBox.stringValue
            guard !secret.isEmpty else { showError(L("请输入密码或私钥口令")); focusInitial(); return }
            let reply = pendingSecret; pendingSecret = nil; passwordBox.stringValue = ""
            phase = .connecting; busy = true; refresh(); window?.makeFirstResponder(closeButton); reply?(secret); return
        }
        guard phase == .authentication else { return }
        let secret = method == "password" ? passwordBox.stringValue : nil
        if method == "password" && secret?.isEmpty != false { showError(L("请输入密码")); focusInitial(); return }
        if method == "key" {
            reloadKeys()
            if selectedKey != "$identity-file" {
                guard !selectedKey.isEmpty, let key = Vault.shared.get(selectedKey) else { showError(L("请选择一个密钥")); return }
                guard hb_obj_type(key).str == "key",!hb_obj_tombstone(key) else { hb_obj_free(key); showError(L("请选择一个密钥")); return }
                hb_obj_free(key)
            }
        }
        host.auth = method; host.keyId = method == "key" && selectedKey != "$identity-file" ? selectedKey : ""
        host.identityFile = method == "key" && selectedKey == "$identity-file" ? identityFileChoice ?? "" : ""
        if save {
            switch persistence.save(host,password:secret,credentialsOnly:savedHostID != nil) {
            case .success(let record): host = record
            case .failure(let reason):
                if let id = persistence.savedID { host.id = id }
                showError(reason == .password ? L("主机字段已保存，但密码未保存，请重新输入后重试") : L("保存主机失败，请重试")); return
            }
        }
        busy = true; phase = .connecting; networkStage = nil; failure = false
        errorLabel.stringValue = ""; detailsLabel.stringValue = ""; detailsOpen = false; logs = NSMutableAttributedString()
        passwordBox.stringValue = ""; refresh()
        window?.makeFirstResponder(closeButton)
        onConnect?(host,secret)
    }
    private func showError(_ text: String) { errorLabel.stringValue = text; refresh() }
    func append(_ line: String, stage: Int, error: Bool) {
        let paragraph = NSMutableParagraphStyle(); paragraph.minimumLineHeight = 22.8; paragraph.maximumLineHeight = 22.8
        logs.append(NSAttributedString(string:(logs.length == 0 ? "" : "\n")+line,attributes:[.font:NSFont.systemFont(ofSize:12),.foregroundColor:error ? Theme.dyn("red") : Theme.dyn("text"),.paragraphStyle:paragraph]))
        logLabel.attributedStringValue = logs
        if !error, (0...4).contains(stage) { networkStage = [0,0,1,2,3][stage] }
        failure = failure || error; refresh()
    }
    func failed(_ message: String, details: String?) {
        guard active else { return }
        failure = true; busy = false; phase = .authentication
        pendingTrust = nil; pendingSecret = nil; passwordBox.stringValue = ""; passwordBox.caption = L("密码")
        errorLabel.stringValue = message; detailsLabel.stringValue = details ?? ""
        refresh(); focusInitial()
    }
    func askHostKey(_ challenge: ConnCtl.HostKeyChallenge, reply: @escaping (Bool) -> Void) {
        guard active else { reply(false); return }
        pendingTrust = reply; phase = .hostKey; busy = true
        trustText.stringValue = (challenge.changed ? L("主机密钥已变更") : L("首次连接 · 验证主机指纹")) + "\n\n" + challenge.host + "\n" + challenge.fingerprint + "\n\n"
            + L("请通过带外渠道核对指纹后再信任，防止中间人攻击。")
        trustButton.text = challenge.changed ? L("仍然连接") : L("信任并继续")
        trustButton.fire = { [weak self] in
            guard let self, self.active, let response = self.pendingTrust else { return }
            self.pendingTrust = nil; self.phase = .connecting; self.refresh(); response(true)
        }
        refresh(); focusInitial()
    }
    func askSecret(passphrase: Bool, title: String, reply: @escaping (String?) -> Void) {
        guard active else { reply(nil); return }
        pendingSecret = reply; phase = .secret; busy = false
        passwordBox.caption = passphrase ? L("私钥口令") : title.isEmpty ? L("密码") : title
        passwordBox.stringValue = ""; refresh(); focusInitial()
    }
    func invalidate() {
        active = false; setMenuOpen(false)
        let trust = pendingTrust, secret = pendingSecret; pendingTrust = nil; pendingSecret = nil
        trust?(false); secret?(nil); passwordBox.stringValue = ""
        if let editorWindow { editorWindow.sheetParent?.endSheet(editorWindow) }
    }
    private func requestClose() { invalidate(); onClose?() }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) { submit(save:!preferNoSave); return true }
        return false
    }
    override func cancelOperation(_ sender:Any?) {
        if menuOpen { setMenuOpen(false); window?.makeFirstResponder(moreButton) }
        else { requestClose() }
    }
    private func editHost() {
        guard active, phase == .username, let root = window else { return }
        let parent = DialogRegistry.sheetParent(for:root)
        let sheet = HostEditorWindow(contentRect:NSRect(x:0,y:0,width:520,height:640),styleMask:[.borderless],backing:.buffered,defer:false)
        sheet.isOpaque = false; sheet.backgroundColor = .clear; sheet.hasShadow = true; sheet.isReleasedWhenClosed = false
        let form = HostForm(frame:NSRect(x:0,y:0,width:520,height:640),title:savedHostID == nil ? L("新建主机") : L("编辑主机"))
        var record = host; record.user = username.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        form.fill(record)
        form.onCancel = { [weak self] in parent.endSheet(sheet); self?.focusInitial() }
        form.onSave = { [weak self,weak form] value,password in
            guard let self, self.active else { return }
            switch self.persistence.save(value,password:password) {
            case .failure(let reason):
                if let id = self.persistence.savedID { var saved = value; saved.id = id; form?.fill(saved) }
                form?.restorePasswordForRetry(password)
                OperationFeedback.info(reason == .password ? L("主机字段已保存，但密码未保存，请重新输入后重试") : L("保存主机失败，请重试"),in:self,kind:.err)
            case .success(let saved):
                self.host = saved; self.savedHostID = saved.id; self.preferNoSave = saved.auth == "ask" || saved.user.isEmpty; parent.endSheet(sheet)
                if saved.proto != "ssh" || (!["password","key","ask"].contains(saved.auth) && !saved.user.isEmpty) {
                    self.onAdvancedSaved?(saved,password); return
                }
                self.phase = saved.user.isEmpty ? .username : .authentication
                self.method = saved.auth == "key" ? "key" : "password"; self.selectedKey = saved.keyId
                self.identityFileChoice = saved.auth == "key" && saved.keyId.isEmpty && !saved.identityFile.isEmpty ? saved.identityFile : nil
                if self.identityFileChoice != nil { self.selectedKey = "$identity-file" }
                self.reloadKeys()
                self.passwordBox.stringValue = password ?? ""; self.refresh(); self.focusInitial()
            }
        }
        sheet.contentView = form; sheet.initialFirstResponder = form.initialField
        sheet.fitToParent(parent) { _ in 640 }; parent.beginSheet(sheet) { _ in }
        editorWindow = sheet; sheet.makeKey(); sheet.makeFirstResponder(form.initialField)
    }
    private func refresh() {
        let usernameStep = phase == .username, auth = phase == .authentication, secret = phase == .secret
        userBox.isHidden = !usernameStep; segments.isHidden = !auth
        passwordBox.isHidden = !(secret || (auth && method == "password")); keyBox.isHidden = !(auth && method == "key")
        passwordButton.selected = method == "password"; keyButton.selected = method == "key"
        logToggle.isHidden = usernameStep; logToggle.text = logHidden ? L("显示日志") : L("隐藏日志")
        editButton.isHidden = !usernameStep; split.isHidden = !(usernameStep || auth || secret)
        submitButton.text = secret || preferNoSave ? L("继续") : L("继续并保存")
        continueButton.text = preferNoSave ? L("继续并保存") : L("仅本次继续")
        moreButton.isHidden = secret; divider.isHidden = secret
        trustBox.isHidden = phase != .hostKey
        progress.update(count:usernameStep ? 2 : 4,current:usernameStep ? 0 : networkStage,failed:failure)
        errorLabel.isHidden = errorLabel.stringValue.isEmpty
        detailsButton.isHidden = detailsLabel.stringValue.isEmpty
        detailsLabel.isHidden = !detailsOpen || detailsLabel.stringValue.isEmpty
        logBox.isHidden = logHidden || usernameStep
        needsLayout = true
    }
    private func textHeight(_ label:NSTextField,width:CGFloat) -> CGFloat {
        ceil(label.attributedStringValue.boundingRect(with:NSSize(width:max(1,width),height:.greatestFiniteMagnitude),options:[.usesLineFragmentOrigin,.usesFontLeading]).height)
    }
    override func layout() {
        super.layout()
        let width = max(1,contentSize.width), column = min(380,max(1,width-48)), x = (width-column)/2
        header.frame = NSRect(x:x,y:128,width:column,height:42)
        tile.frame = NSRect(x:0,y:0,width:42,height:42); glyph.frame = NSRect(x:11,y:11,width:20,height:20)
        let identityWidth = max(0,column-54-(logToggle.isHidden ? 0 : 90))
        layoutSingleLineField(nameLabel,in:NSRect(x:54,y:22,width:identityWidth,height:18))
        layoutSingleLineField(addressLabel,in:NSRect(x:54,y:3,width:identityWidth,height:16))
        logToggle.frame = NSRect(x:column-86,y:8,width:86,height:26)
        progress.frame = NSRect(x:x,y:198,width:column,height:28)
        var bottom: CGFloat = 226
        if !userBox.isHidden { userBox.frame = NSRect(x:x,y:bottom+22,width:column,height:42); bottom = userBox.frame.maxY }
        if !segments.isHidden {
            segments.frame = NSRect(x:x,y:bottom+24,width:column,height:40)
            let segmentWidth = (column-9)/2
            passwordButton.frame = NSRect(x:3,y:3,width:segmentWidth,height:34)
            keyButton.frame = NSRect(x:6+segmentWidth,y:3,width:segmentWidth,height:34)
            bottom = segments.frame.maxY
        }
        for field in [passwordBox,keyBox] where !field.isHidden { field.frame = NSRect(x:x,y:bottom+22,width:column,height:42); bottom = field.frame.maxY }
        if !trustBox.isHidden {
            let height = textHeight(trustText,width:column-32)
            trustBox.frame = NSRect(x:x,y:bottom+22,width:column,height:height+84)
            trustText.frame = trustText.frame(forAlignmentRect:NSRect(x:16,y:68,width:column-32,height:height))
            trustButton.frame = NSRect(x:column-16-trustButton.measuredWidth,y:16,width:trustButton.measuredWidth,height:36)
            bottom = trustBox.frame.maxY
        }
        let splitWidth = submitButton.measuredWidth+(moreButton.isHidden ? 0 : 32)
        let required = closeButton.measuredWidth+10+splitWidth+(editButton.isHidden ? 0 : editButton.measuredWidth+10)
        let wrapped = !split.isHidden && required > column
        actions.frame = NSRect(x:x,y:bottom+24,width:column,height:wrapped ? 82 : 36)
        closeButton.frame = NSRect(x:0,y:wrapped ? 46 : 0,width:closeButton.measuredWidth,height:36)
        split.frame = NSRect(x:max(0,column-splitWidth),y:0,width:min(column,splitWidth),height:36)
        splitSurface.frame = split.bounds
        split.layer?.shadowPath = CGPath(roundedRect:split.bounds,cornerWidth:9,cornerHeight:9,transform:nil)
        submitButton.frame = NSRect(x:0,y:0,width:submitButton.measuredWidth,height:36)
        moreButton.frame = NSRect(x:submitButton.measuredWidth,y:0,width:32,height:36)
        divider.frame = NSRect(x:submitButton.measuredWidth,y:0,width:1,height:36)
        editButton.frame = NSRect(x:wrapped ? column-editButton.measuredWidth : split.frame.minX-10-editButton.measuredWidth,
            y:wrapped ? 46 : 0,width:editButton.measuredWidth,height:36)
        bottom = actions.frame.maxY
        for label in [errorLabel] where !label.isHidden {
            let height = textHeight(label,width:column); label.frame = label.frame(forAlignmentRect:NSRect(x:x,y:bottom+12,width:column,height:height)); bottom += 12+height
        }
        if !detailsButton.isHidden { detailsButton.frame = NSRect(x:x,y:bottom+4,width:detailsButton.measuredWidth,height:28); bottom += 32 }
        if !detailsLabel.isHidden { let height = textHeight(detailsLabel,width:column); detailsLabel.frame = detailsLabel.frame(forAlignmentRect:NSRect(x:x,y:bottom+4,width:column,height:height)); bottom += height+4 }
        if !logBox.isHidden {
            let height = textHeight(logLabel,width:column-34)
            logBox.frame = NSRect(x:x,y:bottom+26,width:column,height:height+30)
            logLabel.frame = logLabel.frame(forAlignmentRect:NSRect(x:17,y:15,width:column-34,height:height)); bottom = logBox.frame.maxY
        }
        let menuWidth = max(112,continueButton.measuredWidth+12), menuHeight = continueButton.menuHeight
        splitMenu.frame = NSRect(x:x+column-menuWidth,y:actions.frame.maxY+6,width:menuWidth,height:menuHeight+12)
        continueButton.frame = NSRect(x:6,y:6,width:menuWidth-12,height:menuHeight)
        content.frame = NSRect(x:0,y:0,width:width,height:max(contentSize.height,max(bottom,menuOpen ? splitMenu.frame.maxY : 0)+32))
    }
}
