import Foundation
import SQLite3
import CHarbor
import XCTest

final class KnownImportFailureTests: XCTestCase {
    func testPersistenceFailureAndPartialRetryReturnRealStatusAndCounts() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let path=directory.appendingPathComponent("vault.db").path
        var vault:OpaquePointer?;let key=[UInt8](repeating:1,count:32)
        XCTAssertEqual(key.withUnsafeBufferPointer { hb_vault_open(path,$0.baseAddress,&vault) },HB_OK)
        defer { hb_vault_close(vault) }
        var db:OpaquePointer?;XCTAssertEqual(sqlite3_open(path,&db),SQLITE_OK);defer { sqlite3_close(db) }
        let text="one.invalid ssh-ed25519 AQIDBA==\ntwo.invalid ssh-ed25519 BQYHCA==\n"
        XCTAssertEqual(sqlite3_exec(db,"CREATE TRIGGER deny_known BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'denied'); END",nil,nil,nil),SQLITE_OK)
        var rejected=hb_import_result();defer { hb_import_result_free(&rejected) }
        XCTAssertEqual(hb_known_import_text(vault,text,&rejected),HB_ERR_DB);XCTAssertEqual(rejected.created,0)
        XCTAssertEqual(sqlite3_exec(db,"DROP TRIGGER deny_known",nil,nil,nil),SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db,"CREATE TRIGGER deny_second BEFORE INSERT ON objects WHEN (SELECT count(*) FROM objects WHERE type='known')=1 BEGIN SELECT RAISE(ABORT,'denied'); END",nil,nil,nil),SQLITE_OK)
        var partial=hb_import_result();defer { hb_import_result_free(&partial) }
        XCTAssertEqual(hb_known_import_text(vault,text,&partial),HB_ERR_DB);XCTAssertEqual(partial.created,1)
        XCTAssertEqual(sqlite3_exec(db,"DROP TRIGGER deny_second",nil,nil,nil),SQLITE_OK)
        var retry=hb_import_result();defer { hb_import_result_free(&retry) }
        XCTAssertEqual(hb_known_import_text(vault,text,&retry),HB_OK);XCTAssertEqual(retry.created,1);XCTAssertEqual(retry.skipped,1)
    }
    func testCannotReadExistingTrustNeverImportsAsAnEmptyVault() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let path=directory.appendingPathComponent("vault.db").path
        var vault:OpaquePointer?;let key=[UInt8](repeating:2,count:32)
        XCTAssertEqual(key.withUnsafeBufferPointer { hb_vault_open(path,$0.baseAddress,&vault) },HB_OK);defer { hb_vault_close(vault) }
        var db:OpaquePointer?;XCTAssertEqual(sqlite3_open(path,&db),SQLITE_OK);defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db,"ALTER TABLE objects RENAME TO hidden_objects",nil,nil,nil),SQLITE_OK)
        defer { sqlite3_exec(db,"ALTER TABLE hidden_objects RENAME TO objects",nil,nil,nil) }
        var result=hb_import_result();defer { hb_import_result_free(&result) }
        XCTAssertEqual(hb_known_import_text(vault,"host.invalid ssh-ed25519 AQIDBA==",&result),HB_ERR_DB)
        XCTAssertEqual(result.created,0)
    }
}
