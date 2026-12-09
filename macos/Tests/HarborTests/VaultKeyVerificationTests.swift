import Foundation
import SQLite3
import CHarbor
import XCTest

final class VaultKeyVerificationTests: XCTestCase {
    private var directory: URL!
    private var path: String { directory.appendingPathComponent("vault.db").path }
    private var vault: OpaquePointer!
    private let key = [UInt8](repeating:0x63,count:32)
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hb-verify-\(UUID())")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        XCTAssertEqual(key.withUnsafeBufferPointer { hb_vault_open(path,$0.baseAddress,&vault) },HB_OK)
    }
    override func tearDownWithError() throws {
        if let vault { hb_vault_close(vault) }
        try FileManager.default.removeItem(at:directory)
    }
    private func verify(_ candidate: [UInt8]? = nil) -> hb_err {
        (candidate ?? key).withUnsafeBufferPointer { hb_vault_verify_key(path,$0.baseAddress) }
    }
    private func sql(_ statement: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path,&db),SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db,statement,nil,nil,nil),SQLITE_OK)
    }
    private func credential() throws -> String {
        let object = try XCTUnwrap(hb_obj_new("cred")); defer { hb_obj_free(object) }
        XCTAssertEqual(hb_vault_create_credential(vault,object,"original-password"),HB_OK)
        return String(cString:hb_obj_id(object))
    }
    func testAuthenticatesRealSecretsAndRejectsWrongKeysWithoutChangingDatabase() throws {
        let id = try credential()
        hb_vault_close(vault); vault = nil
        let before = try Data(contentsOf:URL(fileURLWithPath:path))
        XCTAssertEqual(verify(),HB_OK)
        XCTAssertEqual(verify([UInt8](repeating:0x64,count:32)),HB_ERR_CRYPTO)
        XCTAssertEqual(try Data(contentsOf:URL(fileURLWithPath:path)),before)
        XCTAssertEqual(key.withUnsafeBufferPointer { hb_vault_open(path,$0.baseAddress,&vault) },HB_OK)
        let password = try XCTUnwrap(hb_vault_get_secret(vault,id,"password"))
        defer { hb_secret_free(password) }
        XCTAssertEqual(String(cString:password),"original-password")
    }
    func testIncludesTombstonedSecretsAndRejectsCorruption() throws {
        let id = try credential()
        XCTAssertEqual(hb_vault_delete(vault,id),HB_OK)
        XCTAssertEqual(verify(),HB_OK)
        try sql("UPDATE objects SET secret=zeroblob(length(secret)) WHERE id='\(id)'")
        XCTAssertEqual(verify(),HB_ERR_CRYPTO)
    }
    func testIncludesConflictSecretsEvenWithoutAnyLiveCiphertext() throws {
        _ = try credential()
        try sql("INSERT INTO sync_conflicts(id,type,fields,data,secret,created) SELECT id,type,'[]','{}',secret,0 FROM objects WHERE secret IS NOT NULL")
        try sql("UPDATE objects SET secret=NULL")
        XCTAssertEqual(verify(),HB_OK)
        XCTAssertEqual(verify([UInt8](repeating:0,count:32)),HB_ERR_CRYPTO)
        try sql("UPDATE sync_conflicts SET secret=X'01'")
        XCTAssertEqual(verify(),HB_ERR_CRYPTO)
    }
    func testOldSchemaWithoutConflictTableIsReadWithoutMigration() throws {
        _ = try credential()
        try sql("DROP TABLE sync_conflicts; PRAGMA user_version=1")
        hb_vault_close(vault); vault = nil
        let before = try Data(contentsOf:URL(fileURLWithPath:path))
        XCTAssertEqual(verify(),HB_OK)
        XCTAssertEqual(try Data(contentsOf:URL(fileURLWithPath:path)),before)
    }
    func testMissingOrInvalidDatabaseCannotBeCreatedOrAccepted() throws {
        let missing = directory.appendingPathComponent("missing.db")
        XCTAssertNotEqual(key.withUnsafeBufferPointer { hb_vault_verify_key(missing.path,$0.baseAddress) },HB_OK)
        XCTAssertFalse(FileManager.default.fileExists(atPath:missing.path))
        try Data("invalid database".utf8).write(to:missing)
        XCTAssertNotEqual(key.withUnsafeBufferPointer { hb_vault_verify_key(missing.path,$0.baseAddress) },HB_OK)
    }
    func testEmptyVaultHasNoCiphertextAndDoesNotRequireAnyNewKeyMaterial() {
        XCTAssertEqual(verify(),HB_OK)
    }
}
