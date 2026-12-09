import Security
import HarborKit
import XCTest
@testable import Harbor

final class VaultKeyDiagnosticTests: XCTestCase {
    func testReportsActualStatusAndOnlyClaimsALegacyFileWhenItExists() {
        let error = LocalSecretStore.Failure.keychain(errSecMissingEntitlement)
        let detail = VaultKeyDiagnostic.message(for:error,legacyExists:false)
        XCTAssertTrue(detail.contains(String(errSecMissingEntitlement)))
        XCTAssertTrue(detail.contains(L("当前应用签名缺少密钥访问所需的权限。请使用正确签名的 Harbor 版本。")))
        XCTAssertFalse(detail.contains(L("原有密钥文件已保留。")))
        XCTAssertTrue(VaultKeyDiagnostic.message(for:error,legacyExists:true).contains(L("原有密钥文件已保留。")))
    }
    func testDistinguishesConflictAndVerificationWithoutExposingNSErrorPayloads() {
        XCTAssertTrue(VaultKeyDiagnostic.message(for:LocalSecretStore.Failure.conflict,legacyExists:true)
            .contains(L("Keychain 与旧密钥文件内容不一致，已停止迁移。请保留两份密钥以便核查。")))
        XCTAssertTrue(VaultKeyDiagnostic.message(for:LocalSecretStore.Failure.verification,legacyExists:true)
            .contains(L("密钥保存后的读回验证失败，迁移尚未完成。")))
        let error = NSError(domain:"fixture",code:1,userInfo:[NSLocalizedDescriptionKey:"PRIVATE_KEY_PAYLOAD"])
        XCTAssertFalse(VaultKeyDiagnostic.message(for:error,legacyExists:false).contains("PRIVATE_KEY_PAYLOAD"))
    }
}
