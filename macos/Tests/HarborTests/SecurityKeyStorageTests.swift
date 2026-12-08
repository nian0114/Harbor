import Foundation
import CHarbor
import XCTest
@testable import HarborKit

final class SecurityKeyStorageTests:XCTestCase {
    func testOpaqueHardwareHandleIsEncryptedWithoutCachingAPIN() throws {
        let root=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data=try Data(contentsOf:root.appendingPathComponent("core/tests/data/sk-key.stub"))
        var key=hb_key_info()
        XCTAssertEqual(data.withUnsafeBytes { hb_key_inspect($0.bindMemory(to:UInt8.self).baseAddress,data.count,nil,&key) },HB_OK)
        defer { hb_key_info_clear(&key) }
        XCTAssertEqual(String(cString:key.kind),"ed25519-sk")
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        var vault:OpaquePointer?;let dek=[UInt8](repeating:7,count:32)
        XCTAssertEqual(hb_vault_open(directory.appendingPathComponent("v.db").path,dek,&vault),HB_OK)
        let v=try XCTUnwrap(vault);defer { hb_vault_close(v) }
        guard case .success(let saved)=KeyStorage.saveSecurityKey(vault:v,key:key,name:"hardware",confirm:true) else { return XCTFail("save") }
        let secret=try XCTUnwrap(hb_vault_get_secret(v,saved.id,"private"));defer { hb_secret_free(secret) }
        XCTAssertEqual(String(cString:secret),String(cString:key.private_text))
        XCTAssertNil(hb_vault_get_secret(v,saved.id,"passphrase"))
        XCTAssertNil(hb_vault_get_secret(v,saved.id,"pin"))
        var object:OpaquePointer?;XCTAssertEqual(hb_vault_get(v,saved.id,&object),HB_OK)
        let k=try XCTUnwrap(object);defer { hb_obj_free(k) }
        XCTAssertTrue(hb_obj_get_bool(k,"confirm",false))
        // Metadata export must not reveal the authenticator handle.
        var exported:UnsafeMutablePointer<CChar>?
        XCTAssertEqual(hb_vault_export_json(v,"key",&exported),HB_OK)
        if let exported { XCTAssertFalse(String(cString:exported).contains("BEGIN OPENSSH"));free(exported) }
    }
    func testSoftwareKeysCannotMasqueradeAsHardwareEnrollment() throws {
        var software=hb_key_info();XCTAssertEqual(hb_key_generate(HB_KEY_ED25519,0,"software",&software),HB_OK)
        defer { hb_key_info_clear(&software) }
        var vault:OpaquePointer?;let dek=[UInt8](repeating:9,count:32)
        XCTAssertEqual(hb_vault_open(":memory:",dek,&vault),HB_OK)
        let v=try XCTUnwrap(vault);defer { hb_vault_close(v) }
        guard case .failure=KeyStorage.saveSecurityKey(vault:v,key:software,name:"fake",confirm:false) else { return XCTFail("software fallback accepted") }
    }
}
