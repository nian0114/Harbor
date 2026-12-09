import Foundation
import Security
import HarborKit

/// Show only the safe failure category and OSStatus, never key bytes or an
/// arbitrary NSError payload containing Security-framework query attributes.
enum VaultKeyDiagnostic {
    struct Event {
        let operation: KeyStorageOperation
        let status: OSStatus
    }

    private static func name(_ operation: KeyStorageOperation) -> String {
        switch operation {
        case .readSecret: return L("读取 Keychain 密钥")
        case .updateSecret: return L("更新 Keychain 密钥")
        case .insertSecret: return L("保存 Keychain 密钥")
        case .findDeviceKey: return L("查找设备私钥")
        case .createAccessControl: return L("创建设备私钥访问控制")
        case .createDeviceKey: return L("创建设备私钥")
        case .encryptDEK: return L("包装保险库密钥")
        case .decryptDEK: return L("解包保险库密钥")
        }
    }

    static func message(for error: Error, legacyExists: Bool, events: [Event] = []) -> String {
        var lines = [L("无法访问保险库密钥，现有保险库数据已保留。")]
        if legacyExists { lines.append(L("原有密钥文件已保留。")) }
        switch error {
        case LocalSecretStore.Failure.keychain(let status):
            let description = SecCopyErrorMessageString(status,nil) as String? ?? L("未知系统错误")
            lines.append(String(format:L("系统错误：%@（%d）"),description,status))
            if let event = events.last(where: { $0.status == status }) {
                lines.append(String(format:L("失败阶段：%@"),name(event.operation)))
            }
            switch status {
            case errSecInteractionNotAllowed,errSecAuthFailed,errSecUserCanceled:
                lines.append(L("请将 Harbor 切到前台，检查系统授权窗口；必要时解锁登录钥匙串后重试。应用更新后可能需要重新允许访问。"))
            case errSecMissingEntitlement:
                lines.append(L("当前应用签名缺少密钥访问所需的权限。请使用正确签名的 Harbor 版本。"))
            case errSecItemNotFound:
                lines.append(L("未找到现有保险库的密钥或对应的设备私钥。请确认正在使用原来的 macOS 账号和设备。"))
            case errSecNotAvailable:
                lines.append(L("系统密钥服务或 Secure Enclave 当前不可用，请稍后重试。"))
            default: break
            }
        case LocalSecretStore.Failure.conflict:
            lines.append(L("Keychain 与旧密钥文件内容不一致，已停止迁移。请保留两份密钥以便核查。"))
        case LocalSecretStore.Failure.verification:
            lines.append(L("密钥保存后的读回验证失败，迁移尚未完成。"))
        default:
            lines.append(L("密钥缺失或格式无法验证，未创建替代密钥。"))
        }
        return lines.joined(separator:"\n\n")
    }

    /// Whitelisted status metadata only. Never serialize Error/userInfo, queries,
    /// accounts, tags, key values, ciphertext or arbitrary entitlement dictionaries.
    static func report(error: Error?, events: [Event], deferredMigration: Bool = false) -> [String: Any] {
        var result: [String: Any] = [
            "schema": 1, "time": ISO8601DateFormatter().string(from:Date()),
            "pid": ProcessInfo.processInfo.processIdentifier,
            "state": error == nil ? "ready" : "failed",
            "operations": events.map { ["operation":$0.operation.rawValue,"status":$0.status] as [String:Any] },
            "signature": signatureSnapshot()
        ]
        if deferredMigration { result["enclave_migration"] = "deferred" }
        if let error, case LocalSecretStore.Failure.keychain(let status) = error {
            result["status"] = status
        }
        return result
    }

    static func writeReport(error: Error?, events: [Event], in directory: URL, deferredMigration: Bool = false) {
        let file = directory.appendingPathComponent("vault-key-diagnostic.json")
        guard let data = try? JSONSerialization.data(withJSONObject:report(error:error,events:events,deferredMigration:deferredMigration),
                                                     options:[.prettyPrinted,.sortedKeys]) else { return }
        do {
            try data.write(to:file,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        } catch { /* Reporting must not affect key access or recovery. */ }
    }

    #if DEBUG
    static var hasLocalAdHocSignature: Bool {
        let snapshot = signatureSnapshot()
        return snapshot["status"] as? OSStatus == errSecSuccess
            && snapshot["validity_status"] as? OSStatus == errSecSuccess
            && snapshot["adhoc"] as? Bool == true
            && snapshot["harbor_application_identifier"] as? Bool == true
            && snapshot["team_identifier"] as? String == ""
    }
    #endif

    private static func signatureSnapshot() -> [String: Any] {
        var code: SecCode?
        let status = SecCodeCopySelf([], &code)
        guard status == errSecSuccess, let code else { return ["status":status] }
        let validityStatus = SecCodeCheckValidity(code,[],nil)
        var staticCode: SecStaticCode?
        let staticStatus = SecCodeCopyStaticCode(code,[],&staticCode)
        guard staticStatus == errSecSuccess, let staticCode else { return ["status":staticStatus] }
        var info: CFDictionary?
        let infoStatus = SecCodeCopySigningInformation(staticCode,SecCSFlags(rawValue:kSecCSSigningInformation),&info)
        guard infoStatus == errSecSuccess, let info = info as? [String:Any] else { return ["status":infoStatus] }
        let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String:Any] ?? [:]
        let flags = info[kSecCodeInfoFlags as String] as? UInt32 ?? 0
        let hash = info[kSecCodeInfoUnique as String] as? Data ?? Data()
        return ["status":infoStatus,"validity_status":validityStatus,"adhoc":flags & 2 != 0,
                "harbor_application_identifier":entitlements["com.apple.application-identifier"] as? String == "dev.harbor.Harbor",
                "team_identifier":info[kSecCodeInfoTeamIdentifier as String] as? String ?? "",
                "cdhash":hash.map { String(format:"%02x",$0) }.joined()]
    }
}
