import XCTest
import SQLite3
import CHarbor
import HarborKit
@testable import Harbor

final class SnippetWriteTests: XCTestCase {
    private var vault: OpaquePointer!
    private var directory: URL!
    override func setUpWithError() throws {
        directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let key=[UInt8](repeating:0x39,count:32)
        XCTAssertEqual(key.withUnsafeBufferPointer { hb_vault_open(directory.appendingPathComponent("vault.db").path,$0.baseAddress,&vault) },HB_OK)
    }
    override func tearDownWithError() throws { hb_vault_close(vault);try FileManager.default.removeItem(at:directory) }
    private func sql(_ text:String) { var db:OpaquePointer?;XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("vault.db").path,&db),SQLITE_OK);defer { sqlite3_close(db) };XCTAssertEqual(sqlite3_exec(db,text,nil,nil,nil),SQLITE_OK) }
    private func object() throws -> OpaquePointer {
        var objects:UnsafeMutablePointer<OpaquePointer?>?;var count=0
        XCTAssertEqual(hb_vault_list(vault,"snippet",&objects,&count),HB_OK);defer { free(objects) }
        XCTAssertEqual(count,1);return try XCTUnwrap(objects?[0])
    }
    func testDefaultsAndExactCommandWhitespaceSurviveSave() throws {
        XCTAssertTrue(SnippetWrite.save(in:vault,id:nil,title:"",body:"",scope:"global",run:false))
        let original=try object();defer { hb_obj_free(original) };let id=String(cString:hb_obj_id(original))
        XCTAssertEqual(String(cString:hb_obj_get_str(original,"title")),L("未命名"));XCTAssertEqual(String(cString:hb_obj_get_str(original,"body")),"echo hello")
        let body="  printf 'x'\n\n  echo {{name=world}}"
        XCTAssertTrue(SnippetWrite.save(in:vault,id:id,title:"Changed",body:body,scope:"group:prod",run:true))
        let saved=try object();defer { hb_obj_free(saved) }
        XCTAssertEqual(String(cString:hb_obj_id(saved)),id);XCTAssertEqual(String(cString:hb_obj_get_str(saved,"body")),body)
        XCTAssertTrue(hb_obj_get_bool(saved,"run",false));XCTAssertEqual(String(cString:hb_obj_get_str(saved,"scope")),"group:prod")
    }
    func testRejectedInsertAndUpdateReturnFailureAndAllowRetry() throws {
        sql("CREATE TRIGGER deny_insert BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        XCTAssertFalse(SnippetWrite.save(in:vault,id:nil,title:"Draft",body:"echo one",scope:"global",run:false))
        sql("DROP TRIGGER deny_insert")
        XCTAssertTrue(SnippetWrite.save(in:vault,id:nil,title:"Draft",body:"echo one",scope:"global",run:false))
        let original=try object();defer { hb_obj_free(original) };let id=String(cString:hb_obj_id(original))
        sql("CREATE TRIGGER deny_update BEFORE UPDATE ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        XCTAssertFalse(SnippetWrite.save(in:vault,id:id,title:"Changed",body:"echo two",scope:"host:real",run:true))
        let unchanged=try object();defer { hb_obj_free(unchanged) };XCTAssertEqual(String(cString:hb_obj_get_str(unchanged,"title")),"Draft")
        sql("DROP TRIGGER deny_update")
        XCTAssertTrue(SnippetWrite.save(in:vault,id:id,title:"Changed",body:"echo two",scope:"host:real",run:true))
    }
    func testMissingOrDeletedEditorTargetCannotBeRecreated() throws {
        XCTAssertFalse(SnippetWrite.save(in:vault,id:"missing",title:"x",body:"echo x",scope:"global",run:false))
        XCTAssertTrue(SnippetWrite.save(in:vault,id:nil,title:"Original",body:"echo x",scope:"global",run:false))
        let original=try object();defer { hb_obj_free(original) };let id=String(cString:hb_obj_id(original));XCTAssertEqual(hb_vault_delete(vault,id),HB_OK)
        XCTAssertFalse(SnippetWrite.save(in:vault,id:id,title:"restored",body:"echo y",scope:"global",run:false))
    }
}
