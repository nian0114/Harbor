import AppKit
import CryptoKit
import CHarbor
import HarborKit

/// All Vault access and authorization run on main; OpenSSH work stays off main.
final class SSHAgentService {
    static let shared = SSHAgentService()
    static let changed = Notification.Name("hb.agent.changed")
    private let queue = DispatchQueue(label:"harbor.agent.backend",qos:.userInitiated)
    private var backend: SSHAgentBackend?
    private var generation = UUID()
    private var confirmationToken = ""
    private var promptIDs: [String:String] = [:]
    private var promptAttempts: [String:Int] = [:]
    private var fingerprints: [String:String] = [:]
    private var observer: NSObjectProtocol?
    private var selectedIDs = Set<String>()
    private(set) var ready = false
    private(set) var status = L("SSH Agent 已关闭")
    var preferences: SSHAgentPreferences { SSHAgentPreferences.load(from:Vault.shared.dataDir) }
    var socketPath: String? { ready ? backend?.socketPath : nil }
    var terminalSocketPath: String? { backend?.socketPath }
    private var parent: NSWindow? { (NSApp.delegate as? App)?.mainWindows.first { $0.isKeyWindow || $0.attachedSheet != nil } ?? (NSApp.delegate as? App)?.win }
    private func notify() { NotificationCenter.default.post(name:Self.changed,object:self) }
    func startIfConfigured() {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName:.hbVaultChanged,object:nil,queue:.main) { [weak self] note in
                guard let self else { return }
                if note.userInfo?["type"] as? String == "reset" ||
                    note.userInfo?["type"] as? String == "team_access" ||
                    (note.userInfo?["type"] as? String == "key" && self.selectedIDs.contains(note.userInfo?["id"] as? String ?? "")) {
                    self.reload()
                }
            }
        }
        reload()
    }
    func configure(_ preferences: SSHAgentPreferences) throws {
        try preferences.save(in:Vault.shared.dataDir)
        reload()
    }
    func stop() {
        generation = UUID(); ready = false; promptIDs = [:]; promptAttempts = [:]; fingerprints = [:]
        backend?.stop(); backend = nil; status = L("SSH Agent 已关闭"); notify()
    }
    func reload() {
        stop()
        let selected = preferences
        guard selected.enabled else { return }
        selectedIDs = Set(selected.keyIDs)
        let account = String(SHA256.hash(data:Data(Vault.shared.dataDir.path.utf8)).map { String(format:"%02x",$0) }.joined().prefix(16))
        let folder = URL(fileURLWithPath:"/tmp/harbor-agent-\(geteuid())-\(account)")
        guard let executable = Bundle.main.executableURL else { status = L("无法启动 SSH Agent"); notify(); return }
        let engine = SSHAgentBackend(directory:folder,helperExecutable:executable)
        backend = engine; let revision = generation
        confirmationToken = UUID().uuidString + UUID().uuidString
        let token = confirmationToken
        status = L("SSH Agent 正在启动…"); notify()
        queue.async {
            do {
                try engine.start(token:token) { [weak self] token,prompt,reply in
                    DispatchQueue.main.async { self?.authorize(token:token,prompt:prompt,revision:revision,reply:reply) ?? reply(nil) }
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.generation == revision else { engine.stop(); return }
                    // A duplicate key must retain its most restrictive policy.
                    let ids = selected.keyIDs.compactMap { id -> (String,Bool)? in
                        guard let key = Vault.shared.get(id) else { return nil }
                        defer { hb_obj_free(key) }; return (id,hb_obj_get_bool(key,"confirm",false))
                    }.sorted { $0.1 && !$1.1 }.map(\.0)
                    self.loadKeys(ids,engine:engine,revision:revision)
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.generation == revision else { return }
                    self.status = L("无法启动 SSH Agent") + " · " + error.localizedDescription; self.notify()
                }
            }
        }
    }
    private func loadKeys(_ ids: [String],engine: SSHAgentBackend,revision: UUID) {
        guard generation == revision else { return }
        guard let id = ids.first else { ready = true; status = L("SSH Agent 已就绪"); notify(); return }
        guard let object = Vault.shared.get(id) else { loadKeys(Array(ids.dropFirst()),engine:engine,revision:revision); return }
        defer { hb_obj_free(object) }
        guard !hb_obj_tombstone(object),hb_obj_type(object).str == "key",KeyStorage.kind(of:object) != "ed25519-sk",
              let secret = Vault.shared.secretC(id,"private") else {
            loadKeys(Array(ids.dropFirst()),engine:engine,revision:revision); return
        }
        defer { hb_secret_free(secret) }
        let fingerprint = hb_obj_get_str(object,"fingerprint").str
        if fingerprints[fingerprint] != nil { loadKeys(Array(ids.dropFirst()),engine:engine,revision:revision); return }
        let material = Data(bytes:secret,count:strlen(secret))
        let confirm = hb_obj_get_bool(object,"confirm",false)
        if !fingerprint.isEmpty { fingerprints[fingerprint] = id }
        let token = UUID().uuidString + UUID().uuidString
        promptIDs[token] = id
        queue.async {
            var bytes = material
            defer { bytes.resetBytes(in:0..<bytes.count) }
            do {
                try engine.add(privateKey:bytes,confirmation:confirm,token:token)
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.generation == revision else { return }
                    self.promptIDs.removeValue(forKey:token)
                    self.promptAttempts.removeValue(forKey:token)
                    self.loadKeys(Array(ids.dropFirst()),engine:engine,revision:revision)
                }
            } catch {
                engine.stop()
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.generation == revision else { return }
                    self.ready = false; self.promptIDs = [:]
                    self.status = L("SSH Agent 密钥加载失败") + " · " + error.localizedDescription; self.notify()
                }
            }
        }
    }
    private func authorize(token: String,prompt: String,revision: UUID,reply: @escaping AgentAskpassSocket.Reply) {
        guard generation == revision,let parent,parent.attachedSheet == nil else { reply(nil); return }
        if let id = promptIDs[token] {
            // Only an active ssh-add job may request a passphrase, never an
            // arbitrary socket client or the signing-confirmation token.
            let attempt = promptAttempts[token,default:0]; promptAttempts[token] = attempt + 1
            guard attempt < 3 else { reply(nil); return }
            if attempt == 0,let stored = Vault.shared.secret(id,"passphrase"),!stored.isEmpty { reply(stored); return }
            let modal = HModal(title:L("SSH Agent 私钥口令"),icon:"key")
            let field = NSSecureTextField(); field.setAccessibilityIdentifier("agent-passphrase")
            modal.addBody(formLabeledGroup(L("私钥口令"),input:formField(field)))
            modal.addFootBtn(L("取消"),accept:false); modal.addFootBtn(L("继续"),style:.primary,accept:true)
            modal.present(kind:"agent-passphrase",in:parent) { [weak self] accepted in
                defer { field.stringValue = "" }
                reply(accepted && self?.generation == revision ? field.stringValue : nil)
            }
            return
        }
        guard token == confirmationToken,let fingerprint = SSHAgentPrompt.fingerprint(in:prompt),
              let id = fingerprints[fingerprint],let key = Vault.shared.get(id),!hb_obj_tombstone(key) else { reply(nil); return }
        defer { hb_obj_free(key) }
        guard hb_obj_get_bool(key,"confirm",false) else { reply(nil); return }
        let name = hb_obj_get_str(key,"name").str
        if Biometric.canEvaluate() {
            Biometric.evaluate(String(format:L("允许外部程序使用密钥 %@"),name)) { [weak self] accepted in
                reply(accepted && self?.generation == revision ? "yes" : nil)
            }
        } else {
            let modal = HModal(title:L("SSH Agent 使用确认"),icon:"key")
            modal.addBody(vWrappedLabel(name + "\n" + fingerprint,font:.systemFont(ofSize:12),token:"text2"))
            modal.addFootBtn(L("拒绝"),accept:false); modal.addFootBtn(L("允许一次"),style:.primary,accept:true)
            modal.present(kind:"agent-confirm",in:parent) { [weak self] accepted in reply(accepted && self?.generation == revision ? "yes" : nil) }
        }
    }
}
