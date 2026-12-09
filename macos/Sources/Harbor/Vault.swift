import Foundation
import AppKit
import Security
import CHarbor
import HarborKit

/// 数据目录 + vault + DEK（支持的 Mac 使用 Secure Enclave 包装，
/// 旧 Keychain / vault.key 经写入及读回验证后迁移）。
final class Vault {
    static let shared = Vault()
    let dataDir: URL
    private(set) var vault: OpaquePointer?
    private(set) var dekFallback = false

    private init() {
        let env = ProcessInfo.processInfo.environment
        if let d = env["HARBOR_DATA_DIR"], !d.isEmpty {
            dataDir = URL(fileURLWithPath: d)
        } else {
            dataDir = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Harbor")
        }
        try? FileManager.default.createDirectory(
            at: dataDir, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        var dekData = obtainDEK()
        var dek = [UInt8](dekData)
        dekData.resetBytes(in: 0..<dekData.count)
        var v: OpaquePointer?
        let db = dataDir.appendingPathComponent("vault.db").path
        let r = dek.withUnsafeMutableBytes { ptr -> hb_err in
            hb_vault_open(db, ptr.baseAddress!.assumingMemoryBound(to: UInt8.self), &v)
        }
        _ = memset_s(&dek, 32, 0, 32)
        if r != HB_OK || v == nil {
            NSLog("hb_vault_open failed: %d", r.rawValue)
        }
        vault = v
        if let v { migrateTermKeys(v) }
        // 上次运行被 kill/崩溃留下的“进行中”日志行 → 标记为中断（同 linux startup）
        if let v {
            _ = hb_vault_log_sweep(v)
            let days = settingsInt("log_retention_days", 90)
            _ = hb_vault_log_purge(v, Int32(clamping: max(0, days)))
        }
        // 变更回调（同 Linux hb-store "changed" 信号）：log/history/对象写入
        // → 通知各页 reload。回调可能发自会话线程，投递前切回主队列。
        if let v {
            hb_vault_set_change_cb(v, { _, tp, idp, _ in
                let t = tp.map { String(cString: $0) } ?? ""
                let i = idp.map { String(cString: $0) } ?? ""
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: .hbVaultChanged, object: nil,
                        userInfo: ["type": t, "id": i])
                }
            }, nil)
        }
    }

    // ---- DEK ----
    private var dekAccount: String { "vault-dek:" + dataDir.path }
    private var keyFile: URL {
        dataDir.appendingPathComponent("vault.key") }
    private var dbFile: URL {
        dataDir.appendingPathComponent("vault.db") }

    private func fileDEK() -> Data? {
        (try? Data(contentsOf: keyFile)).flatMap { $0.count == 32 ? $0 : nil }
    }
    private func fileDEKSet(_ d: Data) -> Bool {
        do {
            try d.write(to: keyFile, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
            return true
        } catch { return false }
    }
    private func genDEK() throws -> Data {
        var b = Data(count: 32)
        let status = b.withUnsafeMutableBytes {
            SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard status == errSecSuccess else { throw NSError(domain:NSOSStatusErrorDomain,code:Int(status)) }
        return b
    }

    /// 阻塞告警；调试包可在精确确认旧 Keychain 可读时显式暂缓迁移。
    private func dekAlert(_ text: String, allowDeferredMigration: Bool = false) -> NSApplication.ModalResponse {
        let a = NSAlert()
        a.messageText = L("无法读取或保存保险库密钥")
        a.informativeText = text
        a.alertStyle = .critical
        a.addButton(withTitle: L("重试"))
        a.addButton(withTitle: L("退出"))
        #if DEBUG
        if allowDeferredMigration {
            a.informativeText += "\n\n" + L("此开发版未获准创建 Secure Enclave 设备私钥。可以暂缓本次迁移，使用 Keychain 中的原密钥继续；硬件包装尚未完成。此选择仅对本次启动生效。")
            a.addButton(withTitle:L("暂缓迁移并继续"))
        }
        #endif
        return a.runModal()
    }

    /// 先安全迁移旧密钥，再取/建 DEK；不替换已有数据或落下临时密钥。
    /// 本地调试包仅在用户显式选择后，允许本次沿用已授权的原 Keychain 密钥。
    private func obtainDEK() -> Data {
        while true {
            #if DEBUG
            let fileMode = ProcessInfo.processInfo
                .environment["HARBOR_DEK_FILE"] == "1"
            #else
            let fileMode = false
            #endif
            if fileMode {
                if let data = fileDEK() { dekFallback = true; return data }
                if !FileManager.default.fileExists(atPath: dbFile.path) {
                    if let data = try? genDEK(), fileDEKSet(data) { dekFallback = true; return data }
                }
            } else {
                var events: [VaultKeyDiagnostic.Event] = []
                let secureDEK = EnclaveDEKStore.store(service:"dev.harbor.Harbor.vault",account:dekAccount) {
                    if events.count < 32 { events.append(.init(operation:$0,status:$1)) }
                }
                do {
                    if let data = try secureDEK.load(migrating: keyFile, valid: { $0.count == 32 }) {
                        VaultKeyDiagnostic.writeReport(error:nil,events:events,in:dataDir)
                        return data
                    }
                    guard !FileManager.default.fileExists(atPath: dbFile.path) else {
                        throw LocalSecretStore.Failure.invalid
                    }
                    let data = try genDEK()
                    try secureDEK.save(data)
                    VaultKeyDiagnostic.writeReport(error:nil,events:events,in:dataDir)
                    return data
                } catch {
                    VaultKeyDiagnostic.writeReport(error:error,events:events,in:dataDir)
                    let detail = VaultKeyDiagnostic.message(for:error,
                        legacyExists:FileManager.default.fileExists(atPath:keyFile.path),events:events)
                    #if DEBUG
                    let mayDefer = VaultDEKMigration.canOfferDeferral(error:error,events:events,
                        legacyFileExists:FileManager.default.fileExists(atPath:keyFile.path),
                        localAdHocSignature:VaultKeyDiagnostic.hasLocalAdHocSignature)
                    #else
                    let mayDefer = false
                    #endif
                    let response = dekAlert(detail,allowDeferredMigration:mayDefer)
                    if response == .alertFirstButtonReturn { continue }
                    #if DEBUG
                    if mayDefer && response == .alertThirdButtonReturn {
                        do {
                            let raw = LocalSecretStore(service:"dev.harbor.Harbor.vault",account:dekAccount) {
                                if events.count < 32 { events.append(.init(operation:$0,status:$1)) }
                            }
                            let existing = try VaultDEKMigration.readExistingKey(from:raw)
                            VaultKeyDiagnostic.writeReport(error:nil,events:events,in:dataDir,deferredMigration:true)
                            return existing
                        } catch {
                            VaultKeyDiagnostic.writeReport(error:error,events:events,in:dataDir)
                            let failure = VaultKeyDiagnostic.message(for:error,
                                legacyExists:FileManager.default.fileExists(atPath:keyFile.path),events:events)
                            if dekAlert(failure) == .alertFirstButtonReturn { continue }
                        }
                    }
                    #endif
                    NSApp.terminate(nil); exit(1)
                }
            }
            if dekAlert(L("无法读取保险库密钥，已保留现有数据。")) == .alertFirstButtonReturn { continue }
            NSApp.terminate(nil); exit(1)
        }
    }

    // ---- 设置（vault settings 单例对象）----
    /// M1a term_* 旧键 → 共享键一次性迁移（表见 SettingsMigration）。
    private func migrateTermKeys(_ v: OpaquePointer) {
        var o: OpaquePointer?
        guard hb_vault_settings(v, &o) == HB_OK, let o else { return }
        var dirty = false
        for (old, new) in SettingsMigration.termKeys {
            guard let ov = hb_obj_get_str(o, old) else { continue }
            hb_obj_set_str(o, old, nil)
            dirty = true
            if hb_obj_get_str(o, new) == nil {
                hb_obj_set_str(o, new, ov)
            }
        }
        if dirty { _ = hb_vault_put(v, o) }
        hb_obj_free(o)
    }
    func setting(_ k: String) -> String? {
        guard let v = vault else { return nil }
        var o: OpaquePointer?
        guard hb_vault_settings(v, &o) == HB_OK, let o else { return nil }
        defer { hb_obj_free(o) }
        return TerminalPreferences.setting(from: o, key: k)
    }
    func setSetting(_ k: String, _ val: String) {
        guard let v = vault else { return }
        var o: OpaquePointer?
        guard hb_vault_settings(v, &o) == HB_OK, let o else { return }
        if k == "font_size", let number = Int64(val) {
            hb_obj_set_int(o, k, number)
        } else if k == "line_height", let number = Double(val), number.isFinite {
            hb_obj_set_double(o, k, number)
        } else {
            hb_obj_set_str(o, k, val)
        }
        _ = hb_vault_put(v, o)
        hb_obj_free(o)
    }
    func settingsBool(_ k: String, _ def: Bool) -> Bool {
        guard let v = vault else { return def }
        var o: OpaquePointer?
        guard hb_vault_settings(v, &o) == HB_OK, let o else { return def }
        defer { hb_obj_free(o) }
        return hb_obj_get_bool(o, k, def)
    }
    func setSettingsBool(_ k: String, _ val: Bool) {
        guard let v = vault else { return }
        var o: OpaquePointer?
        guard hb_vault_settings(v, &o) == HB_OK, let o else { return }
        hb_obj_set_bool(o, k, val)
        _ = hb_vault_put(v, o)
        hb_obj_free(o)
    }
    func settingsInt(_ k: String, _ def: Int64) -> Int64 {
        guard let v = vault else { return def }
        var o: OpaquePointer?
        guard hb_vault_settings(v, &o) == HB_OK, let o else { return def }
        defer { hb_obj_free(o) }
        return hb_obj_get_int(o, k, def)
    }
    func setSettingsInt(_ k: String, _ val: Int64) {
        guard let v = vault else { return }
        var o: OpaquePointer?
        guard hb_vault_settings(v, &o) == HB_OK, let o else { return }
        hb_obj_set_int(o, k, val)
        _ = hb_vault_put(v, o)
        hb_obj_free(o)
    }
}

// ---------- vault 对象便捷层 ----------
extension Vault {
    /// A dangling or deleted shared credential must never fall back to an old
    /// host-local password. Ask at connection time instead.
    func hostPasswordC(_ hostID:String) -> UnsafeMutablePointer<CChar>? {
        guard let vault else { return nil }
        return hb_vault_get_host_password(vault,hostID)
    }
    func hostPassword(_ hostID:String) -> String? {
        guard let value = hostPasswordC(hostID) else { return nil }
        defer { hb_secret_free(value) }
        return String(cString:value)
    }
    /// 类型列表（不含 tombstone）。调用方持有 Swift 侧对象。
    func list(_ type: String) -> [OpaquePointer] {
        guard let v = vault else { return [] }
        var out: UnsafeMutablePointer<OpaquePointer?>?
        var n = 0
        guard hb_vault_list(v, type, &out, &n) == HB_OK else { return [] }
        var r: [OpaquePointer] = []
        for i in 0..<n { if let o = out?[i] { r.append(o) } }
        // 数组本身 malloc；元素归调用方 hb_obj_free（list_free 会把对象也释放）。
        free(out)
        return r
    }
    func get(_ id: String) -> OpaquePointer? {
        guard let v = vault else { return nil }
        var o: OpaquePointer?
        guard hb_vault_get(v, id, &o) == HB_OK else { return nil }
        return o
    }
    func put(_ o: OpaquePointer) {
        guard let v = vault else { return }
        _ = hb_vault_put(v, o)
    }
    func newObj(_ type: String) -> OpaquePointer? { hb_obj_new(type) }
    func delete(_ id: String) { vault.map { _ = hb_vault_delete($0, id) } }
    func undelete(_ id: String) {
        vault.map { _ = hb_vault_undelete($0, id) } }
    func secret(_ id: String, _ field: String) -> String? {
        guard let v = vault else { return nil }
        guard let s = hb_vault_get_secret(v, id, field) else { return nil }
        defer { hb_secret_free(s) }
        return String(cString: s)
    }
    func setSecret(_ id: String, _ field: String, _ value: String) {
        vault.map { _ = hb_vault_set_secret($0, id, field, value) }
    }
    /// 直接取得 secret 的 C 字符串（调用方负责 wipe + hb_secret_free）。
    func secretC(_ id: String, _ field: String) -> UnsafeMutablePointer<CChar>? {
        guard let v = vault else { return nil }
        return hb_vault_get_secret(v, id, field)
    }
}

// 可选 CChar 指针 → Swift String
extension Optional where Wrapped == UnsafePointer<CChar> {
    var str: String { map { String(cString: $0) } ?? "" }
}
extension Optional where Wrapped == UnsafeMutablePointer<CChar> {
    var str: String { map { String(cString: $0) } ?? "" }
}
extension UnsafePointer where Pointee == CChar {
    var str: String {
        guard bitPattern != 0 else { return "" }
        return String(cString: self)
    }
    private var bitPattern: UInt { UInt(bitPattern: self) }
}
extension UnsafeMutablePointer where Pointee == CChar {
    var str: String {
        guard UInt(bitPattern: self) != 0 else { return "" }
        return String(cString: self)
    }
}

extension Notification.Name {
    static let hbVaultChanged = Notification.Name("hb-vault-changed")
}
