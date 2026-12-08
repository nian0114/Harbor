import Foundation
import CHarbor
import XCTest
@testable import HarborKit

final class CertificateStorageTests:XCTestCase {
    private func fixture(_ name:String) throws -> String {
        let root=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf:root.appendingPathComponent("core/tests/data/certificates/"+name),encoding:.utf8)
    }
    func testOpenSSHCertificateMetadataAndRejection() throws {
        let pub=try fixture("user.pub"),line=try fixture("ed25519-cert.pub")
        let details=try XCTUnwrap(CertificateStorage.inspect(line,publicKey:pub,now:Date(timeIntervalSince1970:1800000000)))
        XCTAssertEqual(details.principals,"deploy, alice");XCTAssertEqual(details.keyID,"fixture")
        XCTAssertTrue(details.caFingerprint.hasPrefix("SHA256:"))
        XCTAssertNil(CertificateStorage.inspect(try fixture("host-cert.pub"),publicKey:pub,now:Date(timeIntervalSince1970:1800000000)))
        XCTAssertNil(CertificateStorage.inspect(line,publicKey:pub,now:Date(timeIntervalSince1970:Double(details.validBefore))))
    }
    func testAttachingCertificateKeepsExistingKeyAndRejectsMismatch() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        var vault:OpaquePointer?;let dek=[UInt8](repeating:4,count:32)
        XCTAssertEqual(hb_vault_open(directory.appendingPathComponent("v.db").path,dek,&vault),HB_OK)
        let v=try XCTUnwrap(vault);defer { hb_vault_close(v) }
        let key=try XCTUnwrap(hb_obj_new("key"));defer { hb_obj_free(key) }
        hb_obj_set_str(key,"public",try fixture("user.pub"));hb_obj_set_str(key,"name","keep name")
        XCTAssertEqual(hb_vault_put(v,key),HB_OK);let id=String(cString:hb_obj_id(key))
        guard case .success=CertificateStorage.attach(vault:v,keyID:id,line:try fixture("ed25519-cert.pub")) else { return XCTFail("attach") }
        var saved:OpaquePointer?;XCTAssertEqual(hb_vault_get(v,id,&saved),HB_OK)
        let object=try XCTUnwrap(saved);defer { hb_obj_free(object) }
        XCTAssertEqual(String(cString:hb_obj_get_str(object,"name")),"keep name")
        XCTAssertTrue(CertificateStorage.isUsable(object))
        guard case .failure=CertificateStorage.attach(vault:v,keyID:id,line:try fixture("host-cert.pub")) else { return XCTFail("host certificate accepted") }
        var after:OpaquePointer?;XCTAssertEqual(hb_vault_get(v,id,&after),HB_OK)
        let unchanged=try XCTUnwrap(after);defer { hb_obj_free(unchanged) }
        XCTAssertEqual(String(cString:hb_obj_get_str(unchanged,"certificate")),String(cString:hb_obj_get_str(object,"certificate")))
    }
}
