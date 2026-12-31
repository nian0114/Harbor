import AppKit
import HarborKit
import CHarbor

/// 连接模式（对应 linux HB_CONN_*）。
enum ConnMode { case shell, sftp, forward }

/// 对应 linux SIG_*。
protocol ConnDelegate: AnyObject {
    func conn(_ c: ConnCtl, stage idx: Int, line: String, mark: Character)
    func connSession(_ c: ConnCtl, _ s: Session)
    func connConnected(_ c: ConnCtl)
    func connFailed(_ c: ConnCtl, code: Int, title: String, details: String?)
    func connDisconnected(_ c: ConnCtl)
    func connExited(_ c: ConnCtl, code: Int, reason: String)
    func connOSInfo(_ c: ConnCtl, id: String, pretty: String)
}

/// host_id 连接或 quick-connect（target 字符串）皆可。
final class ConnCtl {
    struct HostKeyChallenge {
        let changed: Bool, host: String, fingerprint: String, line: String
        var randomart = ""
    }
    enum HostKeyDecision { case reject, once, save }
    struct SecretChallenge {
        let passphrase: Bool, target: Bool, password: Bool
        let title: String
        let attempt: Int
        var identitySelection = false
        var remember: ((String) -> Bool)?
    }
    var inlineHostKey: ((HostKeyChallenge, @escaping (HostKeyDecision) -> Void) -> Void)?
    var inlineSecret: ((SecretChallenge, @escaping (String?) -> Void) -> Void)?
    // Trust lasts for this Tab's connection flow, including identity re-handshake.
    // It never enters the Vault/sync path and is cleared by Start over/cancel.
    private var trustedOnce: [String] = []
    func resetTemporaryTrust() { trustedOnce.removeAll() }

    private var quickHost: HostRec?
    private var quickPassword: UnsafeMutablePointer<CChar>?
    private var attempt = UUID()
    private var usernames:[String:String] = [:]
    private weak var usernameModal:HModal?
    let mode: ConnMode
    var hostId: String?
    private(set) var quickTarget: String?     // "user@host:port"
    private var hname = "", huser = ""
    /// FR-12 share meta host（对齐 hb-ssh-page 的 hname）。
    var shareHost: String { hname }
    /// term-toolbar 标题用的 ssh 用户名（对齐 prototype tt-title）。
    var sshUser: String { huser }
    private(set) var sess: Session?
    private(set) var inputTargetIdentity = ""
    private(set) var verifiedEndpointIdentity = ""
    private(set) var sftpPeer: SftpNative.Peer?
    weak var delegate: ConnDelegate?
    weak var window: NSWindow?

    private var wasConnected = false
    private(set) var reconnectPending = false
    var unattended=false
    private var awaitingReply = false
    private var reconnectTimer: Timer?
    private var retryCount = 0
    private var stopped = false
    private var reuseVt: OpaquePointer?
    private var terminalRows: Int32 = 24, terminalCols: Int32 = 80
    private var connectionLog: ConnectionLog?
    private(set) var persistentIdentity = PersistentSessionIdentity()
    private(set) var persistentEnabled = false
    private(set) var persistentReference: PersistentSessionReference?
    func restorePersistentSession(_ reference:PersistentSessionReference) {
        persistentReference = reference
    }
    private var persistentOperation = HB_PERSIST_ATTACH
    private var discoverSessions = true
    func managePersistentSession(uninstall:Bool) {
        persistentIdentity.didAttach();persistentOperation=uninstall ? HB_PERSIST_UNINSTALL : HB_PERSIST_STOP
    }
    var persistentCacheLimit: UInt64 = 512*1024*1024
    private var forceStandard = false
    private(set) var allowStartupSnippet = true
    var persistentID: String { persistentIdentity.id }
    func selectPersistentSession(_ id:String,takeover:Bool) -> Bool {
        guard persistentIdentity.select(id,takeControl:takeover) else { return false }
        persistentReference = nil; return true
    }
    func useStandardSSH() { persistentReference=nil;forceStandard=true;persistentOperation=HB_PERSIST_ATTACH; persistentEnabled=false }
    func newPersistentSession() { discoverSessions=false;persistentReference=nil;forceStandard=false;persistentOperation=HB_PERSIST_ATTACH; persistentIdentity.newSession() }


    private weak var secretModal: HModal?
    private var hopIds: [String?] = []

    // 借给 hb_ssh_opts 的分配：secrets 用完 wipe+free；allocs 仅 free
    private var secrets: [UnsafeMutablePointer<CChar>] = []
    private var allocs: [UnsafeMutableRawPointer] = []
    private var keepObjs: [OpaquePointer] = []
    private var missingJump: String?
    // FORWARD 模式规则（linux c->rule；strdup 持有，跨会话复用）
    private var fwdRule: hb_pf_rule?
    private var fwdBind: UnsafeMutablePointer<CChar>?
    private var fwdDest: UnsafeMutablePointer<CChar>?

    init(mode: ConnMode, hostId: String? = nil,
         quickTarget: String? = nil, window: NSWindow?) {
        self.mode = mode; self.hostId = hostId
        self.quickTarget = quickTarget; self.window = window
        hname = quickTarget ?? ""
    }
    private var v: Vault { Vault.shared }

    // ---------- build_ctx / host_to_hop ----------
    private func sec(_ p: UnsafeMutablePointer<CChar>?) -> UnsafePointer<CChar>? {
        if let p { secrets.append(p) }
        return UnsafePointer(p)
    }

    private func hostToHop(_ h: OpaquePointer, _ hop: inout hb_ssh_hop, isTarget:Bool = false) {
        let hid = hb_obj_id(h).str
        hop.host = hb_obj_get_str(h, "address")
        hop.port = Int32(hb_obj_get_int(h, "port", 22))
        if hop.port <= 0 { hop.port = 22 }
        hop.user = hb_obj_get_str(h, "user")
        if let user = usernames[isTarget ? (hostId ?? "$target") : hid] {
            let value = strdup(user)!; allocs.append(value); hop.user = UnsafePointer(value)
        }
        hop.label = hb_obj_get_str(h, "name")
        let auth = hb_obj_get_str(h, "auth").str
        let kid = hb_obj_get_str(h, "key_id").str
        if let path = hb_obj_get_str(h,"certificate_file"), path.pointee != 0 {
            hop.certificate_file = path
        }
        hop.auth = HB_SSH_AUTH_AUTO
        switch auth {
        case "ask":
            hop.auth = HB_SSH_AUTH_PASSWORD
        case "password":
            hop.auth = HB_SSH_AUTH_PASSWORD
            hop.password = isTarget && quickHost != nil ? nil : sec(v.hostPasswordC(hid))
        case "key", "cert":
            if auth == "cert",kid.isEmpty,hb_obj_get_str(h,"certificate_file").str.isEmpty { let empty=strdup("")!;allocs.append(empty);hop.certificate=UnsafePointer(empty) }
            hop.auth = HB_SSH_AUTH_KEY
            if kid.isEmpty {
                hop.identity_file = hb_obj_get_str(h, "identity_file")
                hop.passphrase = sec(v.secretC(hid, "passphrase"))
            } else {
                hop.privkey = sec(v.secretC(kid, "private"))
                hop.passphrase = sec(v.secretC(kid, "passphrase"))
                if auth == "cert",let key=v.get(kid) {
                    let line=hb_obj_get_str(key,"certificate").str
                    let copy=strdup(line)!;allocs.append(copy);hop.certificate=UnsafePointer(copy);hb_obj_free(key)
                }
            }
        case "agent": hop.auth = HB_SSH_AUTH_AGENT
        case "none":  hop.auth = HB_SSH_AUTH_NONE
        default:
            hop.auth = HB_SSH_AUTH_AUTO
            hop.identity_file = hb_obj_get_str(h, "identity_file")
            hop.passphrase = sec(v.secretC(hid, "passphrase"))
            hop.password = sec(v.hostPasswordC(hid))
        }
    }

    private func collectKnown() -> (UnsafeMutablePointer<UnsafePointer<CChar>?>?, Int) {
        let objs = v.list("known")
        defer { objs.forEach { hb_obj_free($0) } }
        var lines = objs.compactMap { hb_obj_get_str($0, "line") }
            .filter { $0.pointee != 0 }.map { strdup($0)! }
        lines += trustedOnce.map { strdup($0)! }
        let arr = UnsafeMutablePointer<UnsafePointer<CChar>?>.allocate(
            capacity: lines.count + 1)
        for (i, l) in lines.enumerated() { arr[i] = UnsafePointer(l) }
        arr[lines.count] = nil
        for l in lines { allocs.append(l) }
        allocs.append(arr)
        return (arr, lines.count)
    }

    /// 无需 host 对象时用 quickTarget 建临时对象。
    private func targetHostObj() -> OpaquePointer? {
        if let host = quickHost {
            guard let object = host.id.isEmpty ? hb_obj_new("host") : v.get(host.id) else { return nil }
            hb_obj_set_str(object,"name",host.name); hb_obj_set_str(object,"address",host.address)
            hb_obj_set_int(object,"port",Int64(host.port)); hb_obj_set_str(object,"user",host.user)
            hb_obj_set_str(object,"proto","ssh"); hb_obj_set_str(object,"auth",host.auth)
            hb_obj_set_str(object,"key_id",host.keyId)
            hb_obj_set_str(object,"identity_file",host.identityFile)
            hb_obj_set_str(object,"certificate_file",host.certificateFile)
            hb_obj_set_str(object,"session_mode",host.sessionMode)
            hb_obj_set_int(object,"keepalive",Int64(host.keepalive))
            let jumps = host.jumps.map { strdup($0) }
            hb_obj_set_strv(object,"jump",jumps.map { UnsafePointer($0) },jumps.count)
            jumps.forEach { free($0) }
            huser = host.user
            return object
        }
        if let hid = hostId { return v.get(hid) }
        guard let qt = quickTarget else { return nil }
        var user: UnsafeMutablePointer<CChar>?
        var host: UnsafeMutablePointer<CChar>?
        var port: Int32 = 0
        guard hb_ssh_parse_target(qt, &user, &host, &port) == HB_OK,
              let host else { return nil }
        defer { free(user); free(host) }
        let h = hb_obj_new("host")!
        hb_obj_set_str(h, "address", host)
        if port > 0 { hb_obj_set_int(h, "port", Int64(port)) }
        if let user { hb_obj_set_str(h, "user", user) }
        hb_obj_set_str(h, "name", qt)
        hb_obj_set_str(h, "proto", "ssh")
        hb_obj_set_str(h, "auth", "auto")
        huser = user.map { String(cString: $0) } ?? ""
        return h
    }

    /// 连接视图头部图标用的 host os 字段（quickTarget → "" → 通用瓦片）。
    var hostOS: String {
        guard let hid = hostId, let h = v.get(hid) else { return "" }
        defer { hb_obj_free(h) }
        return hb_obj_get_str(h, "os").str
    }

    /// Address only, without account/port syntax, for authenticated peer discovery.
    var transferAddress: String {
        guard let host=targetHostObj() else { return "" }
        defer { hb_obj_free(host) }
        return hb_obj_get_str(host,"address").str
    }

    /// 连接视图头部副标题 "host:port"。
    var targetDesc: String {
        if let h = targetHostObj() {
            defer { hb_obj_free(h) }
            let addr = hb_obj_get_str(h, "address").str
            let port = hb_obj_get_int(h, "port", 22)
            return "\(addr):\(port > 0 ? port : 22)"
        }
        return quickTarget ?? ""
    }

    // ---------- 入口 ----------
    func useSavedHostAfterConnect(_ id: String) {
        guard !id.isEmpty else { return }
        hostId = id; quickHost = nil
        if let quickPassword { hb_secret_free(quickPassword); self.quickPassword = nil }
    }
    func prepareQuickConnection(_ host: HostRec, password: String?) {
        quickHost = host; hostId = host.id.isEmpty ? nil : host.id
        quickTarget = (host.user.isEmpty ? "" : host.user+"@")
            + (host.address.contains(":") ? "["+host.address+"]" : host.address) + ":\(host.port)"
        if let quickPassword { hb_secret_free(quickPassword) }
        quickPassword = password.flatMap { hb_secret_strdup($0) }
    }
    func start(rows: Int32, cols: Int32) {
        guard !stopped,usernameModal == nil else { return }
        terminalRows = max(1, rows); terminalCols = max(1, cols)
        attempt = UUID()
        verifiedEndpointIdentity = ""
        sftpPeer = nil
        missingJump = nil
        hname = quickTarget ?? ""
        if let quickHost { hname = quickHost.label; huser = quickHost.user }
        else if let hid = hostId, let h = v.get(hid) {
            hname = hb_obj_get_str(h, "name").str
            huser = hb_obj_get_str(h, "user").str
            hb_obj_free(h)
        }
        if requestUsernameIfNeeded(rows:rows,cols:cols) { return }
        if let user = usernames[hostId ?? "$target"] { huser = user }
        /* 重连/重试替换旧 session：被 free 的会话其 EXIT 事件随队列
         * 排空而丢失 —— 先收尾旧日志行（linux 靠 orphan sweep 兜
         * 底，mac 在替换点直接收尾）。 */
        logFinish(wasConnected ? "ok" : "cancelled", nil)
        wasConnected = false
        logStart()
        let confirm = collectConfirmKeys()
        if unattended,!confirm.isEmpty {
            logFinish("cancelled","restored key requires confirmation")
            delegate?.connFailed(self,code:0,title:L("已恢复 · 待认证"),details:nil); return
        }
        if confirm.isEmpty { continueConnect(rows: rows, cols: cols) }
        else { confirmKeys(confirm, rows: rows, cols: cols) }
    }

    /// SFTP, forward and jump-host flows also collect a missing username,
    /// without writing it into a saved object or substituting the local account.
    private func requestUsernameIfNeeded(rows:Int32,cols:Int32) -> Bool {
        guard let target = targetHostObj() else { return false }
        defer { hb_obj_free(target) }
        var candidates:[(String,String,String)] = []
        var ids:UnsafeMutablePointer<UnsafePointer<CChar>?>?
        let count = hb_obj_get_strv(target,"jump",&ids)
        defer { free(ids) }
        for index in 0..<count {
            if let id = ids?[index].str,let object = v.get(id) {
                candidates.append((id,hb_obj_get_str(object,"name").str,hb_obj_get_str(object,"user").str)); hb_obj_free(object)
            }
        }
        candidates.append((hostId ?? "$target",hb_obj_get_str(target,"name").str,hb_obj_get_str(target,"user").str))
        guard let missing = candidates.first(where: { $0.2.isEmpty && usernames[$0.0] == nil }) else { return false }
        if unattended { delegate?.connFailed(self,code:0,title:L("请输入用户名"),details:missing.1); return true }
        guard let window else {
            delegate?.connFailed(self,code:0,title:L("请输入用户名"),details:missing.1); return true
        }
        let generation = attempt
        let modal = HModal(title:L("连接时输入用户名"),icon:"user",width:440)
        modal.addBody(vWrappedLabel(missing.1,font:.systemFont(ofSize:13),token:"text"))
        let field = NSTextField(); field.setAccessibilityIdentifier("ssh-prompt-username")
        modal.addBody(formField(field,placeholder:L("用户名")))
        let error = vWrappedLabel(L("请输入用户名"),font:.systemFont(ofSize:12),token:"red"); error.isHidden = true; error.hbText = "red"; modal.addBody(error)
        modal.addFootBtn(L("取消"),accept:false); modal.addFootBtn(L("继续"),style:.primary,accept:true)
        modal.permitsDismissal = { [weak modal] accepting in
            guard accepting else { return true }
            let valid = HostCredentialPolicy.validUsername(field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines))
            if !valid { error.isHidden = false; modal?.refitToContent() }
            return valid
        }
        usernameModal = modal
        modal.present(kind:"ssh-username",in:window) { [weak self] accepted in
            guard let self,!self.stopped,self.attempt == generation else { return }
            self.usernameModal = nil
            guard accepted else { self.delegate?.connFailed(self,code:0,title:L("连接已取消"),details:nil); return }
            self.usernames[missing.0] = field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
            self.start(rows:rows,cols:cols)
        }
        return true
    }

    private func collectConfirmKeys() -> [String] {
        guard let h = targetHostObj() else { return [] }
        defer { hb_obj_free(h) }
        var jv: UnsafeMutablePointer<UnsafePointer<CChar>?>?
        let nj = hb_obj_get_strv(h, "jump", &jv)
        defer { free(jv) }
        var out: [String] = []
        for i in 0...nj {
            var hh: OpaquePointer?
            if i < nj {
                if let j = jv?[i] { hh = v.get(j.str) }
            } else { hh = h }
            guard let hh else { continue }
            let auth = hb_obj_get_str(hh, "auth").str
            let kid = hb_obj_get_str(hh, "key_id").str
            if ["key","cert"].contains(auth), !kid.isEmpty, let k = v.get(kid) {
                if hb_obj_get_bool(k, "confirm", false) {
                    out.append("\(hb_obj_get_str(k, "name").str) → "
                        + "\(hb_obj_get_str(hh, "user").str)@\(hb_obj_get_str(hh, "name").str)")
                }
                hb_obj_free(k)
            }
            if i < nj { hb_obj_free(hh) }
        }
        return out
    }

    private func confirmKeys(_ lines: [String], rows: Int32, cols: Int32) {
        let generation = attempt
        // FR-02：有生物识别 → 签名需 Touch ID（LAContext 评估，拒绝即
        // 中止、secret 不出 Vault）；无 → 回退确认对话框（同 Linux）。
        if Biometric.canEvaluate() {
            Biometric.evaluate(lines.joined(separator: "\n")) {
                [weak self] ok in
                guard let self, !self.stopped, self.attempt == generation else { return }
                if ok { self.continueConnect(rows: rows, cols: cols) }
                else {
                    self.logFinish("cancelled", "key confirm denied")
                    self.delegate?.connFailed(self, code: 0,
                        title: L("已拒绝使用密钥，连接已取消"), details: nil)
                }
            }
            return
        }
        let a = NSAlert()
        a.messageText = L("确认使用密钥")
        a.informativeText = lines.joined(separator: "\n")
        a.addButton(withTitle: L("继续连接"))
        a.addButton(withTitle: L("取消"))
        DialogRegistry.shared.present(alert: a, kind: "key-confirm",
                                      in: window) { [weak self] ok in
            guard let self, !self.stopped, self.attempt == generation else { return }
            if ok { self.continueConnect(rows: rows, cols: cols) }
            else {
                self.logFinish("cancelled", "key confirm denied")
                self.delegate?.connFailed(self, code: 0,
                    title: L("已拒绝使用密钥，连接已取消"), details: nil)
            }
        }
    }

    private func continueConnect(rows: Int32, cols: Int32) {
        if let old = sess { old.free_(); sess = nil }
        cleanupCtx()
        var o = hb_ssh_opts()
        var target = hb_ssh_hop()
        var jumps: [hb_ssh_hop] = []
        hopIds = []
        guard let h = targetHostObj() else {
            logFinish("error", "no target")
            delegate?.connFailed(self, code: 0, title: L("无法解析目标主机"),
                                 details: quickTarget)
            return
        }
        keepObjs.append(h)
        hostToHop(h, &target, isTarget:true)
        target.prompt_identity = mode == .shell && inlineSecret != nil
        if quickHost?.auth == "password" {
            target.password = quickPassword.map { UnsafePointer($0) }
        }
        var jv: UnsafeMutablePointer<UnsafePointer<CChar>?>?
        let nj = hb_obj_get_strv(h, "jump", &jv)
        for i in 0..<nj {
            let jid = jv?[i].str ?? ""
            guard let jh = v.get(jid) else { missingJump = jid; break }
            var jhop = hb_ssh_hop()
            hostToHop(jh, &jhop)
            jumps.append(jhop)
            keepObjs.append(jh)
            hopIds.append(jid)
        }
        free(jv)
        inputTargetIdentity = (jumps + [target]).map { hop in
            [hop.host.str, String(hop.port), hop.user.str].joined(separator: "\u{0}")
        }.joined(separator: "\u{1}")
        persistentIdentity.bind(to:inputTargetIdentity)
        persistentEnabled = mode == .shell && !forceStandard && hb_obj_get_str(h,"session_mode").str == "persistent"
        if let reference = persistentReference {
            guard persistentEnabled,reference.matches(inputTargetIdentity),
                  persistentIdentity.resume(reference.id) else {
                logFinish("error","restored persistent target changed")
                delegate?.connFailed(self,code:Int(HB_SSH_ERR_PERSISTENT.rawValue),
                    title:L("持久会话不可用；可选择以标准 SSH 新建连接"),details:"RESTORE_TARGET_CHANGED")
                cleanupCtx(); return
            }
        }
        allowStartupSnippet = !unattended && (!persistentEnabled || persistentIdentity.create)
        if persistentEnabled,let old=reuseVt { hb_vt_free(old);reuseVt=nil }
        if missingJump != nil { jumps.removeAll() }
        hopIds.append(hostId)
        if let mj = missingJump {
            logFinish("error", "missing jump host")
            delegate?.connFailed(self, code: 0,
                title: String(format: L("跳板主机不存在：%@"), mj), details: nil)
            cleanupCtx(); return
        }
        o.target = target
        let jp = UnsafeMutablePointer<hb_ssh_hop>.allocate(
            capacity: max(1, jumps.count))
        for (i, j) in jumps.enumerated() { jp[i] = j }
        defer { jp.deallocate() }
        o.jumps = jumps.isEmpty ? nil : UnsafePointer(jp)
        o.njumps = jumps.count
        let (kl, nk) = collectKnown()
        o.known_lines = UnsafePointer(kl)
        o.nknown = nk
        o.connect_timeout_s = 15
        let ka = hb_obj_get_int(h, "keepalive", -1)
        o.keepalive_s = ka < 0 ? 30 : Int32(ka)
        let termC = strdup("xterm-256color")!
        allocs.append(termC)
        o.term = UnsafePointer(termC)
        // New hosts use "generic", and cached distributions can be upgraded.
        // Probe shell targets after authentication on every connection.
        o.detect_os = mode == .shell
        o.command_hints = mode == .shell && v.settingsBool("autocomplete",false)
        o.noninteractive=unattended
        o.mode = mode == .sftp ? HB_SSH_MODE_SFTP :
                 mode == .forward ? HB_SSH_MODE_FORWARD : HB_SSH_MODE_SHELL
        if mode == .forward {
            /* 断开检测靠 keepalive：host 显式关掉时也兜底 30s
             *（linux hb-conn.c FORWARD 分支同）。 */
            if o.keepalive_s <= 0 { o.keepalive_s = 30 }
            guard var rule = fwdRule else {
                logFinish("error", "no forward rule")
                delegate?.connFailed(self, code: 0,
                                     title: L("未设置转发规则"),
                                     details: nil)
                cleanupCtx(); return
            }
            let s = Session(forwardOpts: &o, rule: &rule)
            if s.sess == nil {
                /* 绑定冲突等（code=0：不可重试，由 owner 置 FAILED） */
                let a = fwdBind.map { String(cString: $0) } ?? ""
                let t = L("无法监听 %@:%d").fmt(
                    a.isEmpty ? "127.0.0.1" : a, Int(rule.bind_port))
                logFinish("error", s.forwardErr ?? "bind failed")
                delegate?.connFailed(self, code: 0, title: t,
                                     details: s.forwardErr)
                cleanupCtx(); return
            }
            sess = s
            delegate?.connSession(self, s)
            cleanupCtx(); return
        }
        let scrollback=Int32(Vault.shared.setting("scrollback") ?? "10000") ?? 10000
        let s:Session
        o.reuse_vt = reuseVt
        if persistentEnabled {
            func copy(_ value:String) -> UnsafePointer<CChar> {
                let pointer=strdup(value)!;allocs.append(pointer);return UnsafePointer(pointer)
            }
            var persistent=hb_persist_opts()
            persistentIdentity.bindController(key:v.sessionControllerKey,restoring:persistentReference?.tabNonce)
            persistent.operation=persistentOperation
            persistent.device=copy(persistentIdentity.deviceAlias)
            persistent.discover=discoverSessions && !unattended
            persistent.id=copy(persistentIdentity.id);persistent.controller=copy(persistentIdentity.controller)
            persistent.create=persistentIdentity.create;persistent.takeover=persistentIdentity.takeover
            persistent.cache_limit=persistentCacheLimit
            if let reference = persistentReference { persistent.expected_endpoint = copy(reference.endpoint) }
            if let bundle=PersistentSessionPanel.componentDirectory { persistent.bundle_directory=copy(bundle.path) }
            s=withUnsafePointer(to:&persistent) { pointer in
                o.persistent=pointer;return Session(sshOpts:&o,rows:rows,cols:cols,scrollback:scrollback)
            }
        } else { s=Session(sshOpts:&o,rows:rows,cols:cols,scrollback:scrollback) }
        // A successful constructor takes ownership. A later quick start frees
        // that session before creating its replacement.
        if s.sess != nil { reuseVt = nil }
        sess = s
        // onEvent 由 delegate（SSHTab）设置：先 handleEvent，再终端事件
        delegate?.connSession(self, s)
        cleanupCtx()
    }

    /// FORWARD 规则（linux hb_conn_ctl_set_forward）：strdup 持有
    /// bind/dest，跨会话复用；rule 字段在会话创建时才消费。
    func setForward(_ kind: hb_pf_kind, bindAddr: String?,
                    bindPort: Int32, destAddr: String?,
                    destPort: Int32) {
        if let p = fwdBind { free(p) }
        if let p = fwdDest { free(p) }
        fwdBind = bindAddr.map { strdup($0) }
        fwdDest = destAddr.map { strdup($0) }
        var r = hb_pf_rule()
        r.kind = kind
        r.bind_port = bindPort
        r.dest_port = destPort
        r.bind_addr = UnsafePointer(fwdBind)
        r.dest_addr = UnsafePointer(fwdDest)
        fwdRule = r
    }

    private func cleanupCtx() {
        for p in secrets { memset(p, 0, strlen(p)); hb_secret_free(p) }
        secrets.removeAll()
        for p in allocs { free(p) }
        allocs.removeAll()
        keepObjs.forEach { hb_obj_free($0) }
        keepObjs.removeAll()
    }

    // ---------- 事件（镜像 ctl_handle_event；返回是否已消费） ----------
    @discardableResult
    func handleEvent(_ ev: UnsafePointer<hb_sess_event>) -> Bool {
        switch ev.pointee.type {
        case HB_SESS_EV_ENDPOINT:
            sftpPeer = SftpNative.Peer(ev.pointee.text2.str, port: Int(ev.pointee.code))
            verifiedEndpointIdentity = ev.pointee.text.map { String(cString:$0) } ?? ""
            return true
        case HB_SESS_EV_PERSISTENT:
            if ev.pointee.code == 5, let session = sess {
                awaitingReply = true
                PersistentSessionPanel.choose(ev.pointee.text.str,local:persistentIdentity.deviceAlias,in:window) {
                    [weak self,weak session] choice in
                    guard let self,let session,self.sess === session else { return }
                    self.awaitingReply = false
                    if let choice,choice.hasPrefix("take:") {
                        self.allowStartupSnippet = false
                        self.persistentIdentity.choseExisting(String(choice.dropFirst(5)))
                    }
                    hb_session_prompt_reply(session.sess,choice)
                }
            }
            if ev.pointee.code == 1 {
                persistentIdentity.didAttach()
                let reference = PersistentSessionReference(id:persistentID,targetIdentity:inputTargetIdentity,endpoint:verifiedEndpointIdentity,tabNonce:persistentIdentity.tabNonce)
                if reference.isValid { persistentReference = reference }
                SessionLayoutEvents.changed()
            }
            if ev.pointee.code == 3 || ev.pointee.code == 4 {
                persistentReference = nil
                persistentOperation=HB_PERSIST_ATTACH
                if ev.pointee.code == 4 {
                    forceStandard=true;persistentEnabled=false
                    quickHost?.sessionMode="ssh"
                    if let hostId,let host=v.get(hostId) {
                        hb_obj_set_str(host,"session_mode","ssh");let saved=v.vault.map { hb_vault_put($0,host) == HB_OK } ?? false;hb_obj_free(host)
                        if !saved { delegate?.conn(self,stage:-1,line:L("组件已卸载，但主机会话模式保存失败，请手动改为标准 SSH。"),mark:"e") }
                    }
                }
                if let view=window?.contentView { OperationFeedback.info(ev.pointee.code == 4 ? L("已卸载远端组件并清理所有持久会话") : L("已终止远端会话并清理输出"),in:view,kind:.ok) }
            }
            return true
        case HB_SESS_EV_STAGE:
            delegate?.conn(self, stage: Int(ev.pointee.code),
                           line: ev.pointee.text.str, mark: " ")
            return true
        case HB_SESS_EV_HOSTKEY: onHostKey(ev); return true
        case HB_SESS_EV_PROMPT:  onPrompt(ev);  return true
        case HB_SESS_EV_CONNECTED: onConnected(); return true
        case HB_SESS_EV_OSINFO:
            let id = ev.pointee.text.str
            let pretty = id == "windows" ? "Windows" : ev.pointee.text2.str
            quickHost?.os = id; quickHost?.osPretty = pretty
            if let hid = hostId, let h = v.get(hid), !id.isEmpty {
                if !hb_obj_tombstone(h),hb_obj_get_str(h,"os").str != id || hb_obj_get_str(h,"os_pretty").str != pretty {
                    hb_obj_set_str(h, "os", id); hb_obj_set_str(h,"os_pretty",pretty); v.put(h)
                }
                hb_obj_free(h)
            }
            delegate?.connOSInfo(self, id: id, pretty: pretty)
            return true
        case HB_SESS_EV_ERROR: onError(ev); return true
        case HB_SESS_EV_EXIT:  onExit(ev);  return true
        default: return false
        }
    }

    // ---------- HOSTKEY ----------
    private func onHostKey(_ ev: UnsafePointer<hb_sess_event>) {
        awaitingReply = true
        let changed = ev.pointee.code == 1
        let hostPort = ev.pointee.text.str
        let fp = ev.pointee.text2.str
        let parts = ev.pointee.extra.str.split(separator: "\n",
                                               maxSplits: 1,
                                               omittingEmptySubsequences: false)
        let line = parts.first.map(String.init) ?? ""
        if let inlineHostKey, let session = sess {
            let generation = attempt
            var answered = false
            inlineHostKey(.init(changed:changed,host:hostPort,fingerprint:fp,line:line,randomart:parts.count > 1 ? String(parts[1]) : "")) { [weak self, weak session] decision in
                guard let self, let session, !self.stopped, self.attempt == generation,
                      self.sess === session, !answered else { return }
                answered = true; self.awaitingReply = false
                // A changed key never inherits a one-time or implicit trust action.
                let accepted = !changed && decision != .reject
                var persisted = true
                if accepted && decision == .save {
                    persisted = self.v.vault.map { KnownHostTrust.save(vault:$0,line:line,fingerprint:fp) } == HB_OK
                } else if accepted && !line.isEmpty && !self.trustedOnce.contains(line) {
                    self.trustedOnce.append(line)
                }
                hb_session_hostkey_reply(session.sess, accepted && persisted)
                if accepted && !persisted {
                    self.logFinish("hostkey_save_failed","could not persist trusted host key")
                    self.delegate?.connFailed(self,code:0,title:L("指纹保存失败，连接已取消；请修复后重试"),details:nil)
                }
            }
            return
        }
        let art = parts.count > 1 ? String(parts[1]) : ""
        let lineParts = line.split(separator: " ")
        let keytype = lineParts.count >= 2 ? String(lineParts[1]) : "ssh-ed25519"
        let fpOnly = fp.split(separator: " ").last.map(String.init) ?? fp
        let m = HModal(
            title: changed ? L("主机密钥已变更") : L("首次连接 · 验证主机指纹"),
            icon: "shield",
            iconTint: changed ? Theme.dyn("red") : Theme.dyn("text"))
        if changed {
            m.addBody(vHintBox(String(format:
                L("主机 %@ 的密钥与记录不符，可能遭遇中间人攻击！"), hostPort),
                style: .red))
        } else {
            m.addBody(vHintBox(
                L("该主机不在 known_hosts 中。请通过电话 / 控制台等带外渠道核对指纹后再信任，防止中间人攻击。"),
                style: .amber))
        }
        let ktTag = hbTagLabel(keytype)
        ktTag.translatesAutoresizingMaskIntoConstraints = false
        ktTag.widthAnchor.constraint(equalToConstant: ktTag.frame.width).isActive = true
        ktTag.heightAnchor.constraint(equalToConstant: ktTag.intrinsicContentSize.height).isActive = true
        m.addBody(vCodeBox(hostPort, trailing: ktTag))

        let fpLbl = NSTextField(labelWithString: L("主机公钥指纹 (SHA256)"))
        fpLbl.font = .systemFont(ofSize: 12, weight: .semibold)
        fpLbl.hbText = "text2"
        m.addBody(fpLbl)

        let copyB = CopyButtonFeedback.button(id: "tofu-copy", height: 24)
        _ = CopyButtonFeedback(button: copyB, duration: 1.4, value: { fpOnly }) { [weak copyB] in
            guard let copyB else { return }
            OperationFeedback.info(ClipboardCopy.failureMessage, in: copyB, kind: .err)
        }
        m.addBody(vCodeBox(fpOnly, trailing: copyB))
        if !art.isEmpty { m.addBody(vCodeBox(art)) }

        if !changed {
            let cr = NSStackView()
            cr.orientation = .vertical; cr.spacing = 2; cr.alignment = .leading
            let t1 = NSTextField(labelWithString: L("信任后保存到本地已知主机；同步取决于账号与同步范围设置"))
            t1.font = .systemFont(ofSize: 13); t1.hbText = "text"
            let t2 = NSTextField(labelWithString: L("之后指纹若变更将红色告警并阻断连接"))
            t2.font = .systemFont(ofSize: 11.5); t2.hbText = "text3"
            cr.addArrangedSubview(t1); cr.addArrangedSubview(t2)
            m.addBody(cr)
            m.addFootBtn(L("取消"), style: .gray, accept: false)
            m.addFootBtn(L("信任并继续"), style: .primary, accept: true)
        } else {
            // Only the explicit trust action may accept the replacement key.
            // HModal also returns false for its close button and Escape.
            let trust = m.addFootBtn(L("仍然连接"), style: .danger, accept: true)
            trust.keyEquivalent = ""
            let reject = m.addFootBtn(L("断开"), style: .primary, accept: false)
            reject.keyEquivalent = "\r"
        }
        m.present(kind: changed ? "hk-changed" : "tofu",
                  in: window) { [weak self] ok in
            guard let self, let s = self.sess?.sess else { return }
            self.awaitingReply = false
            let accepted = ok
            let persisted = accepted ? self.v.vault.map {
                KnownHostTrust.save(vault: $0, line: line, fingerprint: fp)
            } : nil
            hb_session_hostkey_reply(s, accepted && persisted == HB_OK)
            if accepted, let root = self.window?.contentView {
                OperationFeedback.info(persisted == HB_OK
                    ? L("指纹已保存到已知主机")
                    : L("指纹保存失败，连接已取消；请修复后重试"),
                    in: root, kind: persisted == HB_OK ? .info : .err)
            }
            if accepted && persisted != HB_OK {
                self.logFinish("hostkey_save_failed", "could not persist trusted host key")
            } else if !accepted {
                self.logFinish(changed ? "hostkey_changed" : "hostkey_rejected",
                               "user rejected")
            }
        }
    }

    // ---------- PROMPT ----------
    private func onPrompt(_ ev: UnsafePointer<hb_sess_event>) {
        FileHandle.standardError.write("[conn] PROMPT code=\(ev.pointee.code)\n".data(using: .utf8)!)
        awaitingReply = true
        let isPass = ev.pointee.code == 1
        let idx = Int(ev.pointee.text2.str) ?? -1
        let hopHost = (idx >= 0 && idx < hopIds.count
                       ? hopIds[idx] : nil) ?? hostId
        var targetId = hopHost
        let promptKind=ev.pointee.extra.str.split(separator:":",maxSplits:1).first.map(String.init) ?? "challenge"
        var mayRemember = promptKind != "security-key-pin"
        var teamCredential=false
        if let hh = hopHost, let h = v.get(hh) {
            mayRemember = mayRemember && hb_obj_get_str(h,"auth").str != "ask"
            let kid = hb_obj_get_str(h, "key_id").str
            if !isPass { teamCredential=hb_obj_get_str(h,"cred_id").str.hasPrefix("team:") }
            if isPass && !kid.isEmpty { targetId = kid }
            hb_obj_free(h)
        }
        if isPass, idx == hopIds.count-1, let quickHost {
            targetId = quickHost.keyId.isEmpty ? (quickHost.id.isEmpty ? nil : quickHost.id) : quickHost.keyId
            mayRemember = targetId != nil
        }
        teamCredential = teamCredential || targetId?.hasPrefix("team:") == true
        if teamCredential { mayRemember=false }
        let title = ev.pointee.text.str.isEmpty ? "Password:" : ev.pointee.text.str
        let metadata = ev.pointee.extra.str.split(separator:":",maxSplits:1)
        let kind = metadata.first.map(String.init) ?? "challenge"
        let number = metadata.count == 2 ? Int(metadata[1]) ?? 1 : 1
        var challenge = SecretChallenge(passphrase:isPass,target:idx == hopIds.count-1,
                           password:kind == "password",title:title,attempt:number,identitySelection:kind == "identity")
        guard let session = sess else {
            secretModal = Self.presentSecret(challenge, pin: promptKind == "security-key-pin",
                                             in: window, reply: { _ in })
            return
        }
        let generation = attempt
        var answered = false
        if isPass, promptKind == "passphrase", mayRemember, let targetId {
            challenge.remember = { [weak self, weak session] value in
                guard let self, let session, !self.stopped, self.attempt == generation,
                      self.sess === session, !answered, let vault = self.v.vault,
                      let object = self.v.get(targetId) else { return false }
                defer { hb_obj_free(object) }
                guard !hb_obj_tombstone(object) else { return false }
                return hb_vault_set_secret(vault,targetId,"passphrase",value) == HB_OK
            }
        }
        let reply: (String?) -> Void = { [weak self, weak session] value in
            guard let self, let session, !self.stopped, self.attempt == generation,
                  self.sess === session, !answered else { return }
            answered = true; self.awaitingReply = false
            let secret = value.flatMap { hb_secret_strdup($0) }
            hb_session_prompt_reply(session.sess,secret)
            if let secret { hb_secret_free(secret) }
            if value == nil { self.logFinish("cancelled","prompt cancelled") }
        }
        if let inlineSecret {
            inlineSecret(challenge, reply)
        } else {
            secretModal = Self.presentSecret(challenge, pin: promptKind == "security-key-pin",
                                             in: window, reply: reply)
        }
    }

    static func presentSecret(_ challenge: SecretChallenge, pin: Bool, in window: NSWindow?,
                              reply: @escaping (String?) -> Void) -> HModal {
        let m = HModal(title: challenge.title, icon: "key", width: 440)
        let f = NSSecureTextField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 13)
        f.hbText = "text"
        f.translatesAutoresizingMaskIntoConstraints = false
        f.setAccessibilityIdentifier("prompt-secret")
        let box = formField(f)
        m.addBody(formLabeledGroup(pin ? L("安全密钥 PIN") : challenge.passphrase ? L("私钥口令") : L("密码"), input: box))

        if challenge.passphrase, !pin, let save = challenge.remember {
            let rem = VSwitch(frame: .zero)
            rem.setAccessibilityIdentifier("prompt-remember")
            rem.translatesAutoresizingMaskIntoConstraints = false
            rem.widthAnchor.constraint(equalToConstant: 38).isActive = true
            rem.heightAnchor.constraint(equalToConstant: 22).isActive = true
            let label = NSTextField(labelWithString: L("记住（加密）"))
            label.font = .systemFont(ofSize: 13); label.hbText = "text"
            let row = NSStackView(views: [label, NSView(), rem])
            row.orientation = .horizontal; row.spacing = 8; row.alignment = .centerY
            m.addBody(row)
            let error = vWrappedLabel(L("无法保存私钥口令，请重试"), font: .systemFont(ofSize: 12), token: "red")
            error.isHidden = true
            m.addBody(error)
            m.permitsDismissal = { [weak m] accepting in
                guard accepting, rem.isOn, !save(f.stringValue) else { return true }
                error.isHidden = false
                m?.refitToContent()
                return false
            }
        }

        m.addFootBtn(L("取消"), style: .gray, accept: false)
        m.addFootBtn(L("确定"), style: .primary, accept: true)
        m.present(kind: "prompt", in: window) { accepted in
            let value = accepted ? f.stringValue : nil
            f.stringValue = ""
            reply(value)
        }
        return m
    }

    // ---------- CONNECTED / ERROR / EXIT ----------
    private func onConnected() {
        wasConnected = true; retryCount = 0
        connectionLog?.connected()
        if let hid = hostId, let h = v.get(hid) {
            hb_obj_set_int(h, "last_connected",
                           Int64(Date().timeIntervalSince1970 * 1000))
            v.put(h); hb_obj_free(h)
        }
        delegate?.connConnected(self)
        /* FR-06 联动：SHELL/SFTP 连上主机 X → 拉起 via==X 且
         * autostart 的转发规则（FORWARD 自身不触发，避免互相牵扯）。 */
        if mode != .forward, let hid = hostId {
            ForwardMgr.shared.autostart(hid)
        }
    }

    private func onError(_ ev: UnsafePointer<hb_sess_event>) {
        let msg = ev.pointee.text.str
        delegate?.conn(self, stage: -1,
                       line: msg.isEmpty ? L("连接失败") : msg, mark: "e")
        secretModal?.dismiss(false)
        let code = ev.pointee.code
        let credErr = code == Int32(HB_SSH_ERR_CANCELLED.rawValue)
            || code == Int32(HB_SSH_ERR_AUTH.rawValue)
            || code == Int32(HB_SSH_ERR_HOSTKEY_CHANGED.rawValue)
            || code == Int32(HB_SSH_ERR_HOSTKEY_REJECTED.rawValue)
            || code == Int32(HB_SSH_ERR_PERSISTENT.rawValue)
        // Finalize this failed attempt before retry/EXIT can relabel it as OK.
        logFinish(hb_ssh_err_name(code).str, msg)
        // start() resets wasConnected for each handshake. Keep the existing
        // shell recovery active across transient failures of later attempts.
        let retryingShell = mode == .shell && retryCount > 0 && [
            HB_SSH_ERR_RESOLVE, HB_SSH_ERR_REFUSED, HB_SSH_ERR_UNREACHABLE,
            HB_SSH_ERR_TIMEOUT, HB_SSH_ERR_HANDSHAKE, HB_SSH_ERR_DISCONNECTED,
            HB_SSH_ERR_CHANNEL
        ].contains { Int32($0.rawValue) == code }
        if (wasConnected && !credErr) || retryingShell {
            if wasConnected { delegate?.connDisconnected(self) }
            scheduleReconnect()
            return
        }
        retryCount = 0
        /* linux SIG_FAILED(code, ev->text, ev->text2)：title = 核心
         * 面向用户的中文消息（远程拒绝含 AllowTcpForwarding/GatewayPorts
         * 说明）；details = text2（libssh2 原始诊断）。 */
        delegate?.connFailed(self, code: Int(code),
                             title: msg.isEmpty ? errTitle(code, msg)
                                                : msg,
                             details: ev.pointee.text2.str)
    }

    private func onExit(_ ev: UnsafePointer<hb_sess_event>) {
        // 对齐 linux：未连接即退出 → cancelled；已连接 → ok。
        secretModal?.dismiss(false)
        logFinish(wasConnected ? "ok" : "cancelled",
                  ev.pointee.text.str)
        delegate?.connExited(self, code: Int(ev.pointee.code),
                             reason: ev.pointee.text.str)
    }

    // ---------- 重连 ----------
    private func scheduleReconnect() {
        guard !stopped else { return }
        retryCount += 1
        let delay = min(pow(2.0, Double(retryCount - 1)), 30.0)
        delegate?.conn(self, stage: -1,
            line: String(format: L("连接已断开，%.0f 秒后重连…"), delay), mark: "e")
        reconnectPending = true
        reconnectTimer = Timer.scheduledTimer(withTimeInterval: delay,
                                              repeats: false) { [weak self] _ in
            self?.reconnectNow()
        }
    }
    func reconnectNow() {
        reconnectPending = false
        reconnectTimer?.invalidate()
        guard !stopped else { return }
        if let vt = sess?.vt ?? reuseVt {
            hb_vt_size(vt, &terminalRows, &terminalCols)
        }
        if !persistentEnabled,let s = sess, let vt = s.stealVt() { reuseVt = vt }
        if let s = sess { s.free_(); sess = nil }
        start(rows: terminalRows, cols: terminalCols)
    }

    /// 摘走当前 Session 所有权（调用方负责 free_）——desktop tab 的
    /// 后台收尾（linux hb_conn_ctl_steal_session）。
    func stealSession() -> Session? {
        let s = sess; sess = nil; return s
    }

    func cancel() {
        attempt = UUID()
        inlineHostKey = nil; inlineSecret = nil; resetTemporaryTrust()
        if let quickPassword { hb_secret_free(quickPassword); self.quickPassword = nil }
        logFinish(wasConnected ? "ok" : "cancelled", nil)
        stopped = true
        secretModal?.dismiss(false)
        usernames.removeAll(); usernameModal?.dismiss(false); usernameModal = nil
        reconnectPending = false
        reconnectTimer?.invalidate()
        if awaitingReply { awaitingReply = false }
        sess?.close()
    }
    func join() {
        reconnectTimer?.invalidate()
        // dispose 对齐：销毁时仍开着的日志行收尾（tab 关闭/退出）
        logFinish(wasConnected ? "ok" : "cancelled", nil)
        sess?.free_(); sess = nil
        if let reuseVt { hb_vt_free(reuseVt); self.reuseVt = nil }
    }

    deinit { join(); if let quickPassword { hb_secret_free(quickPassword) } }

    // ---------- vault 日志 ----------
    private func logStart() {
        guard let vault = v.vault else { return }
        connectionLog = ConnectionLog(vault: vault, user: huser, host: hname,
            hostID: hostId, proto: mode == .sftp ? "SFTP" : mode == .forward ? "SSH/Forward" : "SSH")
    }
    private func logFinish(_ result: String, _ reason: String?) {
        connectionLog?.finish(result, reason: reason)
        connectionLog = nil
    }

    private func errTitle(_ c: Int32, _ fallback: String) -> String {
        switch UInt32(bitPattern: c) {
        case HB_SSH_ERR_RESOLVE.rawValue: return L("无法解析主机名")
        case HB_SSH_ERR_REFUSED.rawValue: return L("连接被拒绝")
        case HB_SSH_ERR_UNREACHABLE.rawValue: return L("主机不可达")
        case HB_SSH_ERR_TIMEOUT.rawValue: return L("连接超时")
        case HB_SSH_ERR_HANDSHAKE.rawValue: return L("SSH 握手失败")
        case HB_SSH_ERR_HOSTKEY_REJECTED.rawValue: return L("已拒绝未知主机密钥")
        case HB_SSH_ERR_HOSTKEY_CHANGED.rawValue: return L("主机密钥已变更")
        case HB_SSH_ERR_AUTH.rawValue: return L("认证失败")
        case HB_SSH_ERR_CHANNEL.rawValue: return L("无法建立通道")
        case HB_SSH_ERR_DISCONNECTED.rawValue: return L("连接已断开")
        case HB_SSH_ERR_CANCELLED.rawValue: return L("连接已取消")
        case HB_SSH_ERR_FORWARD.rawValue: return L("端口转发建立失败")
        default: return fallback.isEmpty ? L("连接失败") : fallback
        }
    }
}
