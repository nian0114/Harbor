import Foundation
import Security
import HarborKit

/// Show only the safe failure category and OSStatus, never key bytes or an
/// arbitrary NSError payload containing Security-framework query attributes.
enum VaultKeyDiagnostic {
    static func message(for error: Error, legacyExists: Bool) -> String {
        var lines = [L("无法访问保险库密钥，现有保险库数据已保留。")]
        if legacyExists { lines.append(L("原有密钥文件已保留。")) }
        switch error {
        case LocalSecretStore.Failure.keychain(let status):
            let description = SecCopyErrorMessageString(status,nil) as String? ?? L("未知系统错误")
            lines.append(String(format:L("系统错误：%@（%d）"),description,status))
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
}
