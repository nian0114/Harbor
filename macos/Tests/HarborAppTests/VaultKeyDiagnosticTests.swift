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
    func testIdentifiesTheNativeOperationInsteadOfGuessingFromTheStatus() {
        let error = LocalSecretStore.Failure.keychain(errSecMissingEntitlement)
        let events: [VaultKeyDiagnostic.Event] = [
            .init(operation:.readSecret,status:errSecSuccess),
            .init(operation:.findDeviceKey,status:errSecItemNotFound),
            .init(operation:.decryptDEK,status:errSecMissingEntitlement)
        ]
        let message = VaultKeyDiagnostic.message(for:error,legacyExists:false,events:events)
        XCTAssertTrue(message.contains(String(format:L("失败阶段：%@"),L("解包保险库密钥"))))
        let report = VaultKeyDiagnostic.report(error:error,events:events)
        XCTAssertEqual(report["status"] as? OSStatus,errSecMissingEntitlement)
        let operations = report["operations"] as? [[String:Any]]
        XCTAssertEqual(operations?.last?["operation"] as? String,"decryptDEK")
        XCTAssertEqual(operations?.count,3)
    }
    func testDistinguishesDatabaseAuthenticationFromKeychainReadbackFailure() {
        let events: [VaultKeyDiagnostic.Event] = [.init(operation:.verifyVault,status:errSecDecode)]
        let message = VaultKeyDiagnostic.message(for:LocalSecretStore.Failure.verification,legacyExists:false,events:events)
        XCTAssertTrue(message.contains(L("密钥无法通过原保险库数据验证，原有密钥已保留。")))
        XCTAssertFalse(message.contains(L("密钥保存后的读回验证失败，迁移尚未完成。")))
    }
    func testDiagnosticFileContainsOnlySafeMetadataAndMarksLaterSuccess() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let file = directory.appendingPathComponent("vault-key-diagnostic.json")
        let error = NSError(domain:"PRIVATE_QUERY",code:1,userInfo:[NSLocalizedDescriptionKey:"PRIVATE_KEY_PAYLOAD"])
        VaultKeyDiagnostic.writeReport(error:error,events:[],in:directory)
        let failed = try Data(contentsOf:file)
        XCTAssertFalse(String(decoding:failed,as:UTF8.self).contains("PRIVATE"))
        let attributes = try FileManager.default.attributesOfItem(atPath:file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue,0o600)
        VaultKeyDiagnostic.writeReport(error:nil,events:[],in:directory)
        let ready = try JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [String:Any]
        XCTAssertEqual(ready?["state"] as? String,"ready")
        XCTAssertEqual(ready?["key_storage"] as? String,"keychain")
        XCTAssertNil(ready?["enclave_migration"])
        XCTAssertNil(ready?["status"])
    }
}
