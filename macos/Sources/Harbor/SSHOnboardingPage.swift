import AppKit
import CHarbor
import HarborKit

/// Native inline onboarding. Only the final explicit save path writes a host;
/// connection events, host-key challenges and secret prompts drive later steps.
final class SSHOnboardingPage: NSScrollView, NSTextFieldDelegate, FormKeyboardRegion {
    enum Phase { case username, authentication, connecting, hostKey, secret, failed, connected }
    private(set) var phase: Phase
    private(set) var host: HostRec
    private(set) var busy = false
    var onConnect: ((HostRec,String?) -> Void)?
    var onClose: (() -> Void)?
    var onAdvancedSaved: ((HostRec,String?) -> Void)?
    var onRemoteSettings: (() -> Void)?
    var isRemote: Bool { host.proto == "rdp" || host.proto == "vnc" }
    let username = NSTextField()
    let password = NSSecureTextField()
    let keyPicker = NSPopUpButton()
    let progress = SSHOnboardingProgress()
    private let persistence: QuickSSHHostStore
    private(set) var preferNoSave = false
    private var savedHostID:String?
    private let content = FlippedView(), body = FlippedView(), header = NSView(), segments = NSView(), actions = NSView()
    private let tile = NSView(), glyph = NSImageView()
    private let nameLabel = InheritingTextField(labelWithString:""), addressLabel = NSTextField(labelWithString:"")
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
    private let trustButton = SSHFlowButton(L("添加并继续"),kind:.primary)
    private let trustOnce = SSHFlowButton(L("继续"))
    private let restartButton = SSHFlowButton(L("重新开始"),kind:.primary)
    private let remoteSettingsButton = SSHFlowButton(L("显示与转发"))
    private let trustTitle = NSTextField(labelWithString:"")
    private let trustDesc = NSTextField(wrappingLabelWithString:"")
    private let trustConfirmation = NSTextField(wrappingLabelWithString:"")
    private let fingerprintBox = NSView()
    private let randomart = NSTextField(labelWithString:"")
    private let rememberPassphrase = NSButton(checkboxWithTitle:L("记住（加密）"),target:nil,action:nil)
    private var savePassphrase: ((String) -> Bool)?
    private(set) var authAttempt = 0
    private var passwordAnswers = 0
    private var hadTofu = false, authenticatedStage = false, changedKey = false
    private var saveRequested = false, stagedPassword: String?, automaticPassword: String?
    private var completion = UUID(), started = false
    private(set) var savedConnection = false
    var onReset: (() -> Void)?
    private let errorLabel = NSTextField(wrappingLabelWithString:"")
    private let connectionStatus = NSTextField(labelWithString:"")
    var restoring = false
    private let detailsButton = SSHFlowButton(L("技术详情"),kind:.ghost,glyph:"chevron-r")
    private let detailsLabel = NSTextField(wrappingLabelWithString:"")
    private let logBox = NSView(), logLabel = SSHLogView(frame:.zero)
    private var method = "password", selectedKey = ""
    private var identityFileChoice:String?
    private var keySelectionReady = false
    private var logHidden = true, menuOpen = false, detailsOpen = false
    private var networkStage: Int?, failure = false, active = true
    private var tunnelStarted = false, tunnelReady = false
    private var pendingTrust: ((ConnCtl.HostKeyDecision) -> Void)?, pendingSecret: ((String?) -> Void)?
    private var observer: NSObjectProtocol?, keyObserver: NSObjectProtocol?, menuMonitor: Any?
    private weak var editorWindow: NSWindow?

    convenience init(target:SSHQuickTarget,persistence:QuickSSHHostStore = QuickSSHHostStore()) {
        self.init(host:target.host,persistence:persistence)
    }
    private static func needsUsername(_ host: HostRec) -> Bool {
        // VNC password authentication does not require a username.
        host.user.isEmpty && !(host.proto == "vnc" && host.auth == "password")
    }
    init(host:HostRec,persistence:QuickSSHHostStore = QuickSSHHostStore()) {
        self.host = host; phase = Self.needsUsername(host) ? .username : .connecting
        savedHostID = host.id.isEmpty ? nil : host.id
        preferNoSave = !host.id.isEmpty && (host.auth == "ask" || Self.needsUsername(host))
        if host.proto == "ssh", !["password","ask"].contains(host.auth) {
            method = "key"; selectedKey = host.keyId
            if host.keyId.isEmpty,!host.identityFile.isEmpty { identityFileChoice = host.identityFile; selectedKey = "$identity-file" }
        }

        if !host.id.isEmpty && (host.auth == "password" || (["rdp","vnc"].contains(host.proto) && host.auth != "ask")) {
            let store = HostStore(); store.reload()
            if let stored = store.hosts.first(where: { $0.id == host.id && $0.proto == host.proto }), stored.user == host.user, stored.auth == host.auth, stored.address == host.address, stored.port == host.port {
                if host.proto != "ssh" { automaticPassword = Vault.shared.hostPassword(host.id) }
                savedConnection = true
            }
        } else { savedConnection = !host.id.isEmpty && host.auth != "ask" && !host.user.isEmpty }
        self.persistence = persistence
        userBox = SSHFloatingField(L("用户名"),control:username)
        passwordBox = SSHFloatingField(L("密码"),control:password,secure:true)
        keyBox = SSHFloatingField(L("公钥"),control:keyPicker)
        super.init(frame:.zero)
        setAccessibilityIdentifier("ssh-onboarding")
        drawsBackground = false; hasVerticalScroller = true; autohidesScrollers = true
        content.wantsLayer = true; content.layer?.hbBg = "content"; documentView = content
        [header,progress,body,detailsButton,detailsLabel,logBox,splitMenu].forEach { content.addSubview($0) }
        [userBox,segments,passwordBox,keyBox,actions,trustBox,errorLabel,rememberPassphrase].forEach { body.addSubview($0) }
        rememberPassphrase.setAccessibilityIdentifier("ssh-onboarding-remember-passphrase")
        rememberPassphrase.font = .systemFont(ofSize:12); rememberPassphrase.hbContentTint = "text"
        body.setAccessibilityIdentifier("ssh-onboarding-body")
        header.setAccessibilityIdentifier("ssh-onboarding-header")
        tile.wantsLayer = true; tile.layer?.cornerRadius = 12; tile.layer?.backgroundColor = Theme.RGBA(0x0b4a80).color.cgColor
        let os = osTile(host.os)
        if !host.id.isEmpty { tile.layer?.backgroundColor = os.bg.color.cgColor }
        glyph.image = hbIcon(host.id.isEmpty ? "server" : os.icon,size:20,tint:.white); tile.addSubview(glyph)
        header.addSubview(tile); header.addSubview(nameLabel); header.addSubview(addressLabel); header.addSubview(logToggle)
        nameLabel.font = .systemFont(ofSize:15,weight:.bold); nameLabel.hbText = "inherit"; nameLabel.lineBreakMode = .byTruncatingTail
        addressLabel.font = .systemFont(ofSize:12); addressLabel.hbText = "text3"; addressLabel.lineBreakMode = .byTruncatingTail
        nameLabel.stringValue = host.label; addressLabel.stringValue = "SSH \(host.address):\(host.port)"
        segments.wantsLayer = true; segments.layer?.cornerRadius = 10
        segments.layer?.hbBg = "surface3"
        segments.addSubview(passwordButton); segments.addSubview(keyButton)
        connectionStatus.font = .systemFont(ofSize:13)
        connectionStatus.hbText = "text2"
        connectionStatus.lineBreakMode = .byTruncatingTail
        connectionStatus.setAccessibilityIdentifier("ssh-connection-status")
        actions.addSubview(connectionStatus)
        [closeButton,editButton,split,trustButton,trustOnce,restartButton,remoteSettingsButton].forEach { actions.addSubview($0) }
        remoteSettingsButton.setAccessibilityIdentifier("rd-onboarding-settings")
        remoteSettingsButton.fire = { [weak self] in self?.onRemoteSettings?() }
        split.wantsLayer = true; split.layer?.cornerRadius = 9; split.layer?.masksToBounds = false
        if #available(macOS 14, *) { split.clipsToBounds = false }
        splitSurface.wantsLayer = true; splitSurface.layer?.cornerRadius = 9; splitSurface.layer?.masksToBounds = true
        splitSurface.layer?.hbBgResolver = { [weak self] in
            let shadow = NSShadow(); shadow.shadowColor = Theme.c("accent-glow").color
            shadow.shadowBlurRadius = 1.5; shadow.shadowOffset = NSSize(width:0,height:-1)
            self?.split.shadow = shadow
            return Theme.blue.color.cgColor
        }
        split.addSubview(splitSurface)
        submitButton.joinsSplit = true; moreButton.joinsSplit = true
        splitSurface.addSubview(submitButton); splitSurface.addSubview(moreButton)
        divider.wantsLayer = true; divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.28).cgColor; splitSurface.addSubview(divider)
        moreButton.text = ""; moreButton.setAccessibilityLabel(L("更多连接选项")); moreButton.toolTip = L("更多连接选项")
        splitMenu.addSubview(continueButton); splitMenu.isHidden = true
        trustTitle.font = .systemFont(ofSize:15,weight:.bold); trustTitle.hbText = "text"
        trustDesc.font = .systemFont(ofSize:12.5); trustDesc.hbText = "text2"
        trustConfirmation.font = .systemFont(ofSize:12.5); trustConfirmation.hbText = "text2"
        let confirmationParagraph = NSMutableParagraphStyle()
        confirmationParagraph.minimumLineHeight = 20.625; confirmationParagraph.maximumLineHeight = 20.625
        confirmationParagraph.lineBreakMode = .byWordWrapping
        trustConfirmation.attributedStringValue = NSAttributedString(string:L("是否将此主机添加到已知主机列表？"),attributes:[
            .font:NSFont.systemFont(ofSize:12.5), .foregroundColor:Theme.dyn("text2"), .paragraphStyle:confirmationParagraph])
        trustConfirmation.setAccessibilityIdentifier("ssh-onboarding-trust-confirmation")
        trustText.font = .monospacedSystemFont(ofSize:12,weight:.regular); trustText.hbText = "text"; trustText.isSelectable = true
        fingerprintBox.wantsLayer = true; fingerprintBox.layer?.cornerRadius = 8
        fingerprintBox.layer?.hbBg = "subtle"
        fingerprintBox.layer?.borderWidth = 1; fingerprintBox.layer?.hbBorder = "line"
        fingerprintBox.addSubview(trustText)
        randomart.font = .monospacedSystemFont(ofSize:10,weight:.regular); randomart.hbText = "text2"
        randomart.maximumNumberOfLines = 0; randomart.cell?.usesSingleLineMode = false
        randomart.isSelectable = true; randomart.setAccessibilityIdentifier("ssh-onboarding-randomart")
        fingerprintBox.addSubview(randomart)
        [trustTitle,trustDesc,fingerprintBox,trustConfirmation].forEach { trustBox.addSubview($0) }
        errorLabel.font = .systemFont(ofSize:13.5,weight:.semibold); errorLabel.hbText = "pillErrFg"
        detailsLabel.setAccessibilityIdentifier("ssh-technical-details")
        detailsLabel.font = .systemFont(ofSize:11); detailsLabel.hbText = "text3"; detailsLabel.isSelectable = true
        logBox.wantsLayer = true; logBox.layer?.cornerRadius = 10; logBox.layer?.hbBg = "subtle"
        logBox.layer?.borderWidth = 1; logBox.layer?.hbBorder = "line"
        logLabel.setAccessibilityIdentifier("ssh-onboarding-log-rows"); logBox.addSubview(logLabel)
        for (view,id) in [(username as NSView,"username"),(password,"password"),(passwordBox.revealed!,"password-visible"),(passwordBox.eye,"password-eye"),(keyPicker,"key"),(passwordButton,"password-mode"),(keyButton,"key-mode"),(closeButton,"close"),(editButton,"edit"),(submitButton,"submit"),(moreButton,"more"),(continueButton,"continue"),(splitMenu,"menu"),(logToggle,"logs"),(logBox,"log-card"),(errorLabel,"error"),(detailsButton,"details"),(trustText,"fingerprint"),(trustButton,"trust"),(trustOnce,"trust-once"),(restartButton,"restart")] {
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
        }
        detailsButton.fire = { [weak self] in guard let self else { return }; self.detailsOpen.toggle(); self.refresh() }
        restartButton.fire = { [weak self] in self?.startOver() }
        keyPicker.target = self; keyPicker.action = #selector(keySelected)
        keyObserver = NotificationCenter.default.addObserver(forName:.hbVaultChanged,object:nil,queue:.main) { [weak self] note in
            if note.userInfo?["type"] as? String == "key" || note.userInfo?["type"] as? String == "team_access" { self?.reloadKeys() }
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
        else if phase == .hostKey { window?.makeFirstResponder(changedKey ? closeButton : trustButton) }
        else if phase == .failed { window?.makeFirstResponder(restartButton) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        if let window {
            observer = NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:window,queue:.main) { [weak self] _ in self?.setMenuOpen(false) }
            animateLogEntrance()
        } else { setMenuOpen(false); ViewEntrance.cancel(in:logBox) }
    }
    override func viewDidHide() { super.viewDidHide(); setMenuOpen(false); ViewEntrance.cancel(in:logBox) }
    override func viewDidUnhide() { super.viewDidUnhide(); animateLogEntrance() }
    private func animateLogEntrance() {
        ViewEntrance.show(logBox,duration:0.32,offset:8,
                          timingFunction:CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1))
    }
    func animateEntrance() {
        ViewEntrance.show(header,duration:0.26,offset:8)
        ViewEntrance.show(progress,duration:0.26,offset:8,delay:0.04)
        if phase != .connecting && phase != .connected { animateBody() }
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
        guard phase == .authentication, !busy, method != value else { return }
        method = value; setMenuOpen(false); refresh(); focusInitial(); animateBody()
    }
    @objc private func keySelected() { selectedKey = keyPicker.selectedItem?.representedObject as? String ?? "" }
    private func reloadKeys() {
        let prior = selectedKey
        keyPicker.removeAllItems()
        for key in Vault.shared.list("key") {
            defer { hb_obj_free(key) }
            if host.auth == "cert",!CertificateStorage.isUsable(key) { continue }
            let id = hb_obj_id(key).str, name = hb_obj_get_str(key,"name").str
            let type = KeyStorage.kind(of: key)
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
            host.user = user; preferNoSave = !save
            if isRemote { saveRequested = save }
            beginConnection(); return
        }
        if phase == .secret {
            let secret = passwordBox.stringValue
            guard !secret.isEmpty else { showError(L("请输入密码或私钥口令")); focusInitial(); return }
            if rememberPassphrase.state == .on, let savePassphrase, !savePassphrase(secret) {
                showError(L("无法保存私钥口令，请重试")); return
            }
            savePassphrase = nil; rememberPassphrase.state = .off
            let reply = pendingSecret; pendingSecret = nil; passwordBox.stringValue = ""
            phase = .connecting; busy = true; refresh(); window?.makeFirstResponder(closeButton); reply?(secret); return
        }
        guard phase == .authentication else { return }
        guard persistence.matchesTarget(host) else {
            showError(L("主机已更改或删除，请重新打开连接")); return
        }
        let secret = method == "password" ? passwordBox.stringValue : nil
        if method == "password" && secret?.isEmpty != false { showError(L("请输入密码")); focusInitial(); return }
        if method == "key" {
            reloadKeys()
            if selectedKey != "$identity-file" {
                guard !selectedKey.isEmpty, let key = Vault.shared.get(selectedKey) else { showError(L("请选择一个密钥")); return }
                guard hb_obj_type(key).str == "key",!hb_obj_tombstone(key) else { hb_obj_free(key); showError(L("请选择一个密钥")); return }
                if host.auth == "cert",!CertificateStorage.isUsable(key) { hb_obj_free(key);showError(L("请选择带有效用户证书的密钥"));return }
                hb_obj_free(key)
            }
        }
        host.auth = method == "key" && host.auth == "cert" ? "cert" : method; host.keyId = method == "key" && selectedKey != "$identity-file" ? selectedKey : ""
        host.identityFile = method == "key" && selectedKey == "$identity-file" ? identityFileChoice ?? "" : ""
        if host.auth != "cert" { host.certificateFile="" }
        saveRequested = save; stagedPassword = secret; savedConnection = false
        busy = true; phase = .connecting; failure = false; errorLabel.stringValue = ""
        passwordBox.stringValue = ""; passwordBox.hasError = false; refresh()
        window?.makeFirstResponder(closeButton)
        if method == "password", let reply = pendingSecret {
            passwordAnswers += 1; pendingSecret = nil; reply(secret)
        } else {
            // A key changes libssh2's authentication configuration. Close the
            // waiting password handshake before reconnecting with that identity.
            pendingSecret = nil; onConnect?(host,secret)
        }
    }
    func beginConnection(unattended: Bool = false) {
        guard active, !started, phase == .connecting || phase == .username else { return }
        guard persistence.matchesTarget(host) else { failed(L("主机已更改或删除，请重新打开连接"),details:nil); return }
        started = true
        phase = .connecting; busy = true; failure = false; errorLabel.stringValue = ""
        var connectionHost = host
        if host.auth == "ask" || host.auth == "password" { connectionHost.auth = "password" }
        // Background restoration cannot answer a later password prompt.
        let password = unattended ? persistence.savedSSHPassword(for: host) : nil
        refresh(); onConnect?(connectionHost,password)
    }
    func startOver() {
        guard active, phase == .failed else { return }
        completion = UUID(); pendingTrust = nil; pendingSecret = nil
        savePassphrase = nil; rememberPassphrase.state = .off
        saveRequested = false; stagedPassword = nil; automaticPassword = nil
        started = false; authAttempt = 0; passwordAnswers = 0; hadTofu = false; authenticatedStage = false; networkStage = nil; changedKey = false
        failure = false; detailsLabel.stringValue = ""; detailsOpen = false; logLabel.clear(); logHidden = true
        tunnelStarted = false; tunnelReady = false
        passwordBox.resetSecret(); passwordBox.hasError = false
        phase = Self.needsUsername(host) ? .username : .connecting
        onReset?(); refresh(); animateEntrance()
        if phase == .connecting { beginConnection() } else { focusInitial() }
    }
    func updateDetectedSystem(id:String,pretty:String) {
        host.os = id; host.osPretty = id == "windows" ? "Windows" : pretty
    }
    /// Commit only a successful, explicitly requested credential. Failed/OTP/
    /// passphrase answers never overwrite a host's saved password.
    @discardableResult
    func connected(ready: @escaping () -> Void = {}) -> String? {
        guard active, phase != .connected else { return nil }
        phase = .connected; busy = true; failure = false
        if saveRequested {
            switch persistence.save(host,password:stagedPassword,credentialsOnly:savedHostID != nil) {
            case .success(let saved): host = saved; savedHostID = saved.id; savedConnection = true
            case .failure(let reason):
                OperationFeedback.info(reason == .password ? L("连接成功，但密码未保存，请在主机设置中重试") : L("连接成功，但主机未保存，请在主机设置中重试"),in:self,kind:.err)
            }
        }
        saveRequested = false; stagedPassword = nil; automaticPassword = nil; pendingSecret = nil; pendingTrust = nil
        refresh(); layoutSubtreeIfNeeded()
        let generation = UUID(); completion = generation
        if ViewEntrance.reduceMotion || window?.isVisible != true { ready() }
        else {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.32) { [weak self] in
                guard let self, self.active, self.completion == generation else { return }; ready()
            }
        }
        return host.id.isEmpty ? nil : host.id
    }
    private func showError(_ text: String) { errorLabel.stringValue = text; refresh() }
    func remoteLog(_ line: String, glyph: String, error: Bool = false) {
        guard active, isRemote else { return }
        logLabel.append(line,error:error,glyph:glyph); needsLayout = true
    }
    func remoteStage(_ line: String, stage: Int, error: Bool = false) {
        guard active, isRemote else { return }
        logLabel.append(line,error:error,stage:stage)
        if !error { networkStage = stage; if stage == 3 { authenticatedStage = true; authAttempt = max(1,authAttempt) } }
        refresh()
    }
    func remoteTunnel(ready: Bool) {
        guard active, isRemote else { return }
        tunnelStarted = true; tunnelReady = ready; refresh()
    }
    func remoteAuthentication(rejected: Bool = false, reply: @escaping (String?) -> Void) {
        guard active, isRemote else { reply(nil); return }
        if rejected && passwordAnswers >= 3 {
            failed(L("认证失败：用户名或密码错误"),details:nil); return
        }
        askSecret(.init(passphrase:false,target:true,password:true,title:L("密码"),attempt:passwordAnswers+1),reply:reply)
    }
    func append(_ line: String, stage: Int, error: Bool) {
        guard active else { return }
        logLabel.append(line,error:error,stage:stage)
        if !error, (0...4).contains(stage) {
            networkStage = stage
            if stage >= 3 { authenticatedStage = true; authAttempt = max(1,authAttempt) }
        }
        refresh()
    }
    func failed(_ message: String, details: String?) {
        guard active else { return }
        completion = UUID(); failure = true; busy = false; phase = .failed
        pendingTrust = nil; pendingSecret = nil; stagedPassword = nil; automaticPassword = nil; saveRequested = false
        passwordBox.stringValue = ""; passwordBox.caption = L("密码"); passwordBox.hasError = false
        errorLabel.stringValue = message
        detailsLabel.stringValue = ""
        if let details, !details.isEmpty, details != message {
            detailsLabel.stringValue = "\(message) (\(details))"
        }
        logHidden = false
        refresh(); focusInitial(); animateBody()
        NSAccessibility.post(element: errorLabel, notification: .announcementRequested,
                             userInfo: [.announcement: message,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
    func askHostKey(_ challenge: ConnCtl.HostKeyChallenge, reply: @escaping (ConnCtl.HostKeyDecision) -> Void) {
        guard active else { reply(.reject); return }
        pendingTrust = reply; phase = .hostKey; busy = true; hadTofu = true; changedKey = challenge.changed
        let algorithm = challenge.line.split(separator:" ").dropFirst().first.map(String.init) ?? "SSH"
        trustTitle.stringValue = challenge.changed ? L("主机密钥已变更，已阻断连接") : L("首次连接 · 验证主机指纹")
        let description = challenge.host + " · " + algorithm + "\n" + L("请通过电话 / 控制台等带外渠道核对指纹后再信任，防止中间人攻击。")
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 20.625; paragraph.maximumLineHeight = 20.625
        paragraph.lineBreakMode = .byWordWrapping
        trustDesc.attributedStringValue = NSAttributedString(string:description,attributes:[
            .font:NSFont.systemFont(ofSize:12.5), .foregroundColor:Theme.dyn("text2"), .paragraphStyle:paragraph])
        trustText.stringValue = challenge.fingerprint.split(separator:" ").last.map(String.init) ?? challenge.fingerprint
        randomart.stringValue = challenge.randomart; randomart.isHidden = challenge.randomart.isEmpty
        trustButton.fire = { [weak self] in self?.answerTrust(.save) }
        trustOnce.fire = { [weak self] in self?.answerTrust(.once) }
        refresh(); focusInitial(); animateBody()
    }
    private func answerTrust(_ decision: ConnCtl.HostKeyDecision) {
        guard active, !changedKey, let response = pendingTrust else { return }
        pendingTrust = nil; phase = .connecting; refresh(); response(decision)
    }
    func askSecret(_ challenge: ConnCtl.SecretChallenge, reply: @escaping (String?) -> Void) {
        guard active else { reply(nil); return }
        if challenge.target && !persistence.matchesTarget(host) {
            reply(nil); failed(L("主机已更改或删除，请重新打开连接"),details:nil); return
        }
        pendingSecret = reply; busy = false
        savePassphrase = challenge.passphrase ? challenge.remember : nil
        rememberPassphrase.state = .off
        if challenge.target && (challenge.password || challenge.identitySelection) {
            authenticatedStage = true
            let retry = passwordAnswers > 0
            authAttempt = min(3,passwordAnswers+1)
            method = "password"; phase = .authentication
            if !retry, !challenge.identitySelection,
               let automaticPassword = host.proto == "ssh" ? persistence.savedSSHPassword(for: host) : automaticPassword {
                self.automaticPassword = nil; phase = .connecting; busy = true; passwordAnswers += 1
                stagedPassword = nil; pendingSecret = nil; refresh(); reply(automaticPassword); return
            }
            stagedPassword = nil; saveRequested = false
            passwordBox.caption = L("密码")
            let prompt = retry ? String(format:L("密码错误，请重试（%d/3）"),authAttempt) : L("请输入密码")
            password.placeholderString = prompt; passwordBox.revealed?.placeholderString = prompt
            passwordBox.hasError = retry
            errorLabel.stringValue = ""
            if retry { logLabel.append(L("服务器拒绝了上一次密码，等待重新输入"),error:true) }
            passwordBox.stringValue = ""; refresh(); focusInitial(); animateBody()
            if retry { shakePassword() }
        } else {
            // A jump-host/OTP/passphrase prompt is not a rejected target password.
            phase = .secret
            passwordBox.caption = challenge.passphrase ? L("私钥口令") : challenge.title
            passwordBox.hasError = false; passwordBox.stringValue = ""; refresh(); focusInitial(); animateBody()
        }
    }
    private func animateBody() {
        ViewEntrance.show(body,duration:0.20,offset:8,key:"ssh-flow-body")
    }
    private func shakePassword() {
        guard !ViewEntrance.reduceMotion, let layer = passwordBox.layer else { return }
        let shake = CAKeyframeAnimation(keyPath:"transform.translation.x")
        shake.values = [0,-6,6,-4,4,0]; shake.keyTimes = [0,0.2,0.4,0.6,0.8,1]
        shake.duration = 0.36; shake.timingFunction = CAMediaTimingFunction(controlPoints:0.36,0.07,0.19,0.97)
        ViewEntrance.add(shake,to:layer,key:"ssh-password-shake",owner:passwordBox)
    }
    private func updateProgress() {
        typealias Node = SSHOnboardingProgress.Node
        let model: [Node]; let ratio: CGFloat
        let endIcon = isRemote ? "stepDesktop" : "stepTerm"
        if phase == .username {
            model = [.init(key:"user",icon:"stepUser",done:true),.init(key:"term",icon:endIcon)]; ratio = 0
        } else if isRemote {
            var list: [Node] = [.init(key:"plug",icon:"stepPlug",done:true,pulse:phase == .connecting && !authenticatedStage && !tunnelStarted)]
            if tunnelStarted { list.append(.init(key:"tunnel",icon:"stepTunnel",done:tunnelReady,pulse:!tunnelReady && phase == .connecting)) }
            if authenticatedStage || phase == .connected {
                for attempt in 1...max(1,authAttempt) {
                    list.append(.init(key:"auth-\(attempt)",icon:"stepPass",done:true,pulse:attempt == max(1,authAttempt) && phase == .connecting))
                }
            }
            list.append(.init(key:"term",icon:phase == .failed ? "stepFail" : endIcon,done:phase == .connected))
            model = list
            ratio = phase == .failed || phase == .connected ? 1 : authenticatedStage ? CGFloat(list.count-2)/CGFloat(list.count-1) : tunnelStarted ? 0.5 : 0.18
        } else if !authenticatedStage && phase != .connected {
            var list: [Node] = [.init(key:"plug",icon:"stepPlug",done:true,pulse:phase == .connecting)]
            if hadTofu { list.append(.init(key:"tofu",icon:"stepFingerprint",done:true,pulse:phase == .hostKey)) }
            list.append(.init(key:"term",icon:phase == .failed ? "stepFail" : "stepTerm")); model = list
            ratio = phase == .failed ? 1 : hadTofu ? 0.5 : networkStage == 2 ? 0.36 : networkStage == 0 ? 0.08 : 0.18
        } else {
            var list: [Node] = [.init(key:"plug",icon:"stepPlug",done:true)]
            if hadTofu { list.append(.init(key:"tofu",icon:"stepFingerprint",done:true)) }
            for attempt in 1...max(1,authAttempt) {
                list.append(.init(key:"auth-\(attempt)",icon:method == "key" ? "stepKey" : "stepPass",done:true,pulse:attempt == max(1,authAttempt) && phase == .connecting))
            }
            list.append(.init(key:"term",icon:phase == .failed ? "stepFail" : "stepTerm",done:phase == .connected))
            model = list; ratio = phase == .failed || phase == .connected ? 1 : (CGFloat(list.count-2) + (networkStage == 4 ? 0.65 : 0))/CGFloat(list.count-1)
        }
        // Descriptions follow the real stage model on the retained node views.
        let usesJump = isRemote && ((!host.via.isEmpty && host.tunnel == "ssh") || tunnelStarted)
        let tcpConnected = tunnelStarted || hadTofu || authenticatedStage || phase == .connected || (networkStage ?? -1) >= 2
        let jumpConnected = tunnelStarted || phase == .connected
        let attempts = max(1,authAttempt)
        let described = model.map { item -> Node in
            var node = item
            switch node.key {
            case "user": node.title = L("输入用户名")
            case "plug":
                node.title = usesJump
                    ? (jumpConnected ? L("SSH 跳板已连接") : L("连接 SSH 跳板机"))
                    : (tcpConnected ? L("TCP 已连接") : L("建立 TCP 连接"))
            case "tofu":
                node.title = changedKey ? L("主机密钥已变更，已阻断连接")
                    : phase == .hostKey ? L("核验主机指纹") : L("主机指纹已确认")
            case "tunnel": node.title = tunnelReady ? L("SSH 隧道已建立") : L("建立回环转发隧道")
            case "term":
                if phase == .failed { node.title = L("连接失败") }
                else if isRemote {
                    node.title = String(format:phase == .connected ? L("%@ 远程桌面就绪") : L("%@ 远程桌面"),host.proto.uppercased())
                } else { node.title = phase == .connected ? L("SSH 终端就绪") : L("SSH 终端") }
            default:
                if node.key.hasPrefix("auth-"), let attempt = Int(node.key.dropFirst("auth-".count)) {
                    if isRemote {
                        node.title = attempts > 1 ? String(format:L("%@ 认证 #%d"),host.proto.uppercased(),attempt)
                            : String(format:L("%@ 认证"),host.proto.uppercased())
                    } else { node.title = attempts > 1 ? String(format:L("身份认证 #%d"),attempt) : L("身份认证") }
                }
            }
            return node
        }
        progress.update(described,fraction:ratio,failed:phase == .failed || changedKey,working:phase == .connecting,complete:phase == .connected)
    }
    func invalidate() {
        active = false; completion = UUID(); stagedPassword = nil; automaticPassword = nil; progress.stop(); setMenuOpen(false)
        trustButton.keyEquivalent = ""
        savePassphrase = nil; rememberPassphrase.state = .off
        let trust = pendingTrust, secret = pendingSecret; pendingTrust = nil; pendingSecret = nil
        trust?(.reject); secret?(nil); passwordBox.stringValue = ""
        if let editorWindow { editorWindow.sheetParent?.endSheet(editorWindow) }
    }
    private func requestClose() {
        // The tab owner may ask for confirmation. Only its committed removal
        // (SSHTab.kill) invalidates the flow; cancelling must leave it usable.
        onClose?()
    }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) { submit(save:!preferNoSave); return true }
        return false
    }
    override func cancelOperation(_ sender:Any?) {
        if menuOpen { setMenuOpen(false); window?.makeFirstResponder(moreButton) }
        else { requestClose() }
    }
    private func editHost() {
        guard active, phase == .username || phase == .failed, let root = window else { return }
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
                self.host = saved; self.username.stringValue = saved.user; self.savedHostID = saved.id; self.preferNoSave = saved.auth == "ask" || Self.needsUsername(saved); parent.endSheet(sheet)
                if saved.proto != "ssh" {
                    self.onAdvancedSaved?(saved,password); return
                }
                self.method = ["key","cert"].contains(saved.auth) ? "key" : "password"; self.selectedKey = saved.keyId
                self.identityFileChoice = ["key","cert"].contains(saved.auth) && saved.keyId.isEmpty && !saved.identityFile.isEmpty ? saved.identityFile : nil
                if self.identityFileChoice != nil { self.selectedKey = "$identity-file" }
                self.reloadKeys(); self.phase = .failed; self.startOver()

            }
        }
        sheet.contentView = form; sheet.initialFirstResponder = form.initialField
        sheet.fitToParent(parent) { _ in 640 }
        editorWindow = sheet; sheet.present(in:parent)
    }
    private func refresh() {
        // These states replace the form with plain actions in the prototype.
        // A rapid submit/completion must not inherit its previous form motion.
        if phase == .connecting || phase == .connected { body.layer?.removeAnimation(forKey:"ssh-flow-body") }
        nameLabel.stringValue = host.label
        connectionStatus.isHidden = isRemote || phase != .connecting || !started
        if !connectionStatus.isHidden {
            switch networkStage {
            case 0: connectionStatus.stringValue = L("正在解析主机地址…")
            case 2: connectionStatus.stringValue = L("SSH 握手…")
            case 3: connectionStatus.stringValue = L("正在验证身份…")
            case 4: connectionStatus.stringValue = L("正在启动终端…")
            default: connectionStatus.stringValue = restoring ? L("正在重新连接 SSH…") : L("正在连接…")
            }
        }
        addressLabel.stringValue = isRemote ? (host.proto.uppercased()+" · "+(host.tunnel == "ssh" && !host.via.isEmpty ? L("经由 SSH 隧道") : "\(host.address):\(host.port)")) : "SSH \(host.address):\(host.port)"
        let usernameStep = phase == .username, auth = phase == .authentication, secret = phase == .secret
        userBox.isHidden = !usernameStep; segments.isHidden = !auth || authAttempt > 1 || isRemote
        passwordBox.isHidden = !(secret || (auth && method == "password")); keyBox.isHidden = !(auth && method == "key")
        rememberPassphrase.isHidden = !secret || savePassphrase == nil
        passwordButton.selected = method == "password"; keyButton.selected = method == "key"
        logToggle.isHidden = usernameStep; logToggle.text = logHidden ? L("显示日志") : L("隐藏日志")
        editButton.isHidden = !(usernameStep || phase == .failed); editButton.text = phase == .failed ? L("编辑主机") : L("编辑"); split.isHidden = !(usernameStep || auth || secret)
        submitButton.text = secret || preferNoSave ? L("继续") : L("继续并保存")
        continueButton.text = preferNoSave ? L("继续并保存") : L("仅本次继续")
        moreButton.isHidden = secret; divider.isHidden = secret
        trustBox.isHidden = phase != .hostKey
        trustConfirmation.isHidden = phase != .hostKey || changedKey
        trustButton.isHidden = phase != .hostKey || changedKey; trustOnce.isHidden = trustButton.isHidden
        trustButton.keyEquivalent = active && phase == .hostKey && !changedKey ? "\r" : ""
        trustButton.keyEquivalentModifierMask = []
        restartButton.isHidden = phase != .failed
        remoteSettingsButton.isHidden = !isRemote || phase != .failed
        closeButton.isHidden = false
        updateProgress()
        errorLabel.isHidden = errorLabel.stringValue.isEmpty
        errorLabel.alignment = phase == .failed ? .center : .left
        detailsButton.isHidden = detailsLabel.stringValue.isEmpty
        detailsLabel.isHidden = !detailsOpen || detailsLabel.stringValue.isEmpty
        let wasLogHidden = logBox.isHidden
        logBox.isHidden = logHidden || usernameStep
        if logBox.isHidden { ViewEntrance.cancel(in:logBox) }
        else if wasLogHidden { animateLogEntrance() }
        needsLayout = true
    }
    private func textHeight(_ label:NSTextField,width:CGFloat) -> CGFloat {
        ceil(label.attributedStringValue.boundingRect(with:NSSize(width:max(1,width),height:.greatestFiniteMagnitude),options:[.usesLineFragmentOrigin,.usesFontLeading]).height)
    }
    override func layout() {
        super.layout()
        let width = max(1,contentSize.width), column = min(410,max(1,width-48)), x = (width-column)/2
        header.frame = NSRect(x:x,y:128,width:column,height:42)
        tile.frame = NSRect(x:0,y:0,width:42,height:42); glyph.frame = NSRect(x:11,y:11,width:20,height:20)
        let identityWidth = max(0,column-54-(logToggle.isHidden ? 0 : 90))
        layoutSingleLineField(nameLabel,in:NSRect(x:54,y:22,width:identityWidth,height:18))
        layoutSingleLineField(addressLabel,in:NSRect(x:54,y:3,width:identityWidth,height:16))
        logToggle.frame = NSRect(x:column-86,y:8,width:86,height:26)
        progress.frame = NSRect(x:x,y:198,width:column,height:36)
        var bottom: CGFloat = 0
        if !userBox.isHidden { userBox.frame = NSRect(x:0,y:bottom+22,width:column,height:42); bottom = userBox.frame.maxY }
        if !segments.isHidden {
            segments.frame = NSRect(x:0,y:bottom+24,width:column,height:40)
            let segmentWidth = (column-9)/2
            passwordButton.frame = NSRect(x:3,y:3,width:segmentWidth,height:34)
            keyButton.frame = NSRect(x:6+segmentWidth,y:3,width:segmentWidth,height:34)
            bottom = segments.frame.maxY
        }
        for field in [passwordBox,keyBox] where !field.isHidden { field.frame = NSRect(x:0,y:bottom+22,width:column,height:42); bottom = field.frame.maxY }
        if !rememberPassphrase.isHidden {
            rememberPassphrase.frame = NSRect(x:0,y:bottom+10,width:column,height:22); bottom = rememberPassphrase.frame.maxY
        }
        if !trustBox.isHidden {
            let descHeight = textHeight(trustDesc,width:column)
            let artHeight: CGFloat = randomart.isHidden ? 0 : ceil(randomart.intrinsicContentSize.height)+8
            let fpTextHeight = textHeight(trustText,width:column-22)
            let fpHeight = fpTextHeight+artHeight
            let titleHeight = ceil(trustTitle.intrinsicContentSize.height)
            let confirmationHeight = trustConfirmation.isHidden ? 0 : textHeight(trustConfirmation,width:column)
            let fingerprintY = trustConfirmation.isHidden ? 0 : confirmationHeight+9
            let height = titleHeight+9+descHeight+8+fpHeight+16+fingerprintY
            trustBox.frame = NSRect(x:0,y:bottom+22,width:column,height:height)
            trustTitle.frame = trustTitle.frame(forAlignmentRect:NSRect(x:0,y:height-titleHeight,width:column,height:titleHeight))
            trustDesc.frame = trustDesc.frame(forAlignmentRect:NSRect(x:0,y:fingerprintY+fpHeight+24,width:column,height:descHeight))
            fingerprintBox.frame = NSRect(x:0,y:fingerprintY,width:column,height:fpHeight+16)
            trustText.frame = trustText.frame(forAlignmentRect:NSRect(x:11,y:8+artHeight,width:column-22,height:fpTextHeight))
            randomart.frame = NSRect(x:11,y:8,width:column-22,height:max(0,artHeight-8))
            trustConfirmation.frame = trustConfirmation.frame(forAlignmentRect:NSRect(x:0,y:0,width:column,height:confirmationHeight))
            bottom = trustBox.frame.maxY
        }
        if phase == .failed && !errorLabel.isHidden {
            let height = textHeight(errorLabel,width:column)
            errorLabel.frame = errorLabel.frame(forAlignmentRect:NSRect(x:0,y:bottom+20,width:column,height:height)); bottom += 20+height
        }
        let splitWidth = submitButton.measuredWidth+(moreButton.isHidden ? 0 : 32)
        let required = closeButton.measuredWidth+10+splitWidth+(editButton.isHidden ? 0 : editButton.measuredWidth+10)
        let wrapped = !split.isHidden && required > column
        actions.frame = NSRect(x:0,y:bottom+(phase == .failed ? 16 : 24),width:column,height:wrapped ? 82 : 36)
        closeButton.frame = NSRect(x:0,y:wrapped ? 46 : 0,width:closeButton.measuredWidth,height:36)
        let statusX = closeButton.frame.maxX + 12
        layoutSingleLineField(connectionStatus,in:NSRect(x:statusX,y:8,width:max(0,column-statusX),height:20))
        split.frame = NSRect(x:max(0,column-splitWidth),y:0,width:min(column,splitWidth),height:36)
        splitSurface.frame = split.bounds
        split.layer?.shadowPath = CGPath(roundedRect:split.bounds,cornerWidth:9,cornerHeight:9,transform:nil)
        submitButton.frame = NSRect(x:0,y:0,width:submitButton.measuredWidth,height:36)
        moreButton.frame = NSRect(x:submitButton.measuredWidth,y:0,width:32,height:36)
        divider.frame = NSRect(x:submitButton.measuredWidth,y:0,width:1,height:36)
        editButton.frame = NSRect(x:wrapped ? column-editButton.measuredWidth : split.frame.minX-10-editButton.measuredWidth,
            y:wrapped ? 46 : 0,width:editButton.measuredWidth,height:36)
        if phase == .hostKey {
            let total = closeButton.measuredWidth+10+trustOnce.measuredWidth+10+trustButton.measuredWidth
            let wrap = total > column
            actions.frame.size.height = wrap ? 82 : 36
            closeButton.frame.origin.y = wrap ? 46 : 0
            trustButton.frame = NSRect(x:max(0,column-trustButton.measuredWidth),y:0,width:trustButton.measuredWidth,height:36)
            trustOnce.frame = NSRect(x:max(0,trustButton.frame.minX-10-trustOnce.measuredWidth),y:0,width:trustOnce.measuredWidth,height:36)
        } else if phase == .failed {
            let settingsWidth = remoteSettingsButton.isHidden ? 0 : remoteSettingsButton.measuredWidth+10
            let total = closeButton.measuredWidth+editButton.measuredWidth+restartButton.measuredWidth+20+settingsWidth
            let wrap = total > column
            actions.frame.size.height = wrap ? 82 : 36
            closeButton.frame.origin.y = wrap ? 46 : 0
            restartButton.frame = NSRect(x:max(0,column-restartButton.measuredWidth),y:0,width:restartButton.measuredWidth,height:36)
            editButton.frame = NSRect(x:wrap ? 0 : closeButton.measuredWidth+10,y:0,width:editButton.measuredWidth,height:36)
            if !remoteSettingsButton.isHidden {
                editButton.frame.origin.y = wrap ? 46 : 0
                editButton.frame.origin.x = closeButton.measuredWidth+10
                remoteSettingsButton.frame = NSRect(x:editButton.frame.maxX+10,y:wrap ? 46 : 0,width:remoteSettingsButton.measuredWidth,height:36)
            }
        }
        bottom = actions.frame.maxY
        for label in [errorLabel] where !label.isHidden && phase != .failed {
            let height = textHeight(label,width:column); label.frame = label.frame(forAlignmentRect:NSRect(x:0,y:bottom+12,width:column,height:height)); bottom += 12+height
        }
        body.frame = NSRect(x:x,y:234,width:column,height:bottom)
        bottom = body.frame.maxY
        if !detailsButton.isHidden { detailsButton.frame = NSRect(x:x,y:bottom+4,width:detailsButton.measuredWidth,height:28); bottom += 32 }
        if !detailsLabel.isHidden { let height = textHeight(detailsLabel,width:column); detailsLabel.frame = detailsLabel.frame(forAlignmentRect:NSRect(x:x,y:bottom+4,width:column,height:height)); bottom += height+4 }
        if !logBox.isHidden {
            let height = logLabel.contentHeight(for:column-34)
            logBox.frame = NSRect(x:x,y:bottom+26,width:column,height:height+30)
            logLabel.frame = NSRect(x:17,y:15,width:column-34,height:height); bottom = logBox.frame.maxY
        }
        let menuInset: CGFloat = 1+6 // Outer border is outside the CSS padding.
        let menuWidth = max(112,continueButton.measuredWidth+menuInset*2), menuHeight = continueButton.menuHeight
        splitMenu.frame = NSRect(x:x+column-menuWidth,y:body.frame.minY+actions.frame.maxY+6,width:menuWidth,height:menuHeight+menuInset*2)
        continueButton.frame = NSRect(x:menuInset,y:menuInset,width:menuWidth-menuInset*2,height:menuHeight)
        content.frame = NSRect(x:0,y:0,width:width,height:max(contentSize.height,max(bottom,menuOpen ? splitMenu.frame.maxY : 0)+32))
    }
}
