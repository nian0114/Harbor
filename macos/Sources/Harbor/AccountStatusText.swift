import HarborKit

enum AccountStatusText {
    static func totp(_ value: Bool?) -> String {
        guard let value else { return L("TOTP 两步验证状态待确认") }
        return value ? L("TOTP 两步验证已开启") : L("TOTP 两步验证未开启")
    }
    static func totpAction(_ value: Bool?) -> String {
        guard let value else { return L("两步验证（需确认状态）") }
        return value ? L("关闭两步验证") : L("开启两步验证")
    }
}
