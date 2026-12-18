import AppKit
import CHarbor
import HarborKit
import SQLite3
import XCTest
@testable import Harbor

@MainActor
final class HostChangeNotificationTests: XCTestCase {
    private var received: [String] = []
    func testBatchThenSingleWrite() throws {
        let vault = try XCTUnwrap(Vault.shared.vault)
        var ids: [String] = []
        defer { for id in ids { _ = hb_vault_delete(vault, id) } }
        func writeHost() throws {
            let host = try XCTUnwrap(hb_obj_new("host"))
            defer { hb_obj_free(host) }
            hb_obj_set_str(host, "name", UUID().uuidString)
            XCTAssertEqual(hb_vault_put(vault, host), HB_OK)
            ids.append(hb_obj_id(host).str)
        }
        func drain() {
            let done = expectation(description: "main queue drained")
            DispatchQueue.main.async { done.fulfill() }
            wait(for: [done], timeout: 2)
        }
        drain()
        let observer = NotificationCenter.default.addObserver(forName: .hbVaultChanged,
            object: nil, queue: .main) { note in
            if note.userInfo?["type"] as? String == "host" {
                let id = note.userInfo?["id"] as? String ?? "missing"
                MainActor.assumeIsolated { self.received.append(id) }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        for _ in 0..<50 { try writeHost() }
        drain()
        XCTAssertEqual(received, [""])
        try writeHost()
        drain()
        XCTAssertEqual(received, ["", try XCTUnwrap(ids.last)])
    }
}

final class HostArrangementTests:XCTestCase {
    private var directory:URL!,vault:OpaquePointer!,ids:[String] = []
    override func setUpWithError() throws {
        directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let key=[UInt8](repeating:0x61,count:32)
        XCTAssertEqual(key.withUnsafeBufferPointer { hb_vault_open(directory.appendingPathComponent("vault.db").path,$0.baseAddress,&vault) },HB_OK)
        for name in ["A","B","C","D"] {
            let object=try XCTUnwrap(hb_obj_new("host"));defer { hb_obj_free(object) }
            hb_obj_set_str(object,"name",name);hb_obj_set_str(object,"user","retained")
            XCTAssertEqual(hb_vault_put(vault,object),HB_OK);ids.append(hb_obj_id(object).str)
        }
    }
    override func tearDownWithError() throws { hb_vault_close(vault);try FileManager.default.removeItem(at:directory) }
    private func reorder(_ ids:[String]) -> hb_err {
        let strings=ids.map { strdup($0) };defer { strings.forEach { free($0) } }
        return hb_vault_reorder_hosts(vault,strings.map { UnsafePointer($0) },strings.count)
    }
    private func order() -> [String] { let store=HostStore(vault:vault);store.reload();return store.hosts.map(\.id) }
    func testFilteredReorderRetainsHiddenSlotsSecretsAndOtherFieldsAndPersistsSort() throws {
        XCTAssertEqual(hb_vault_set_secret(vault,ids[0],"password","isolated protected value"),HB_OK)
        XCTAssertEqual(reorder([ids[2],ids[0]]),HB_OK)
        XCTAssertEqual(order(),[ids[2],ids[1],ids[0],ids[3]])
        let secret=try XCTUnwrap(hb_vault_get_secret(vault,ids[0],"password"));defer { hb_secret_free(secret) }
        XCTAssertEqual(secret.str,"isolated protected value")
        let store=HostStore(vault:vault);store.reload();XCTAssertTrue(store.hosts.allSatisfy { $0.user == "retained" })
        var settings:OpaquePointer?;XCTAssertEqual(hb_vault_settings(vault,&settings),HB_OK);defer { hb_obj_free(settings) }
        XCTAssertEqual(hb_obj_get_str(settings,"hosts_sort").str,"manual")
    }
    func testRejectedMidBatchWriteRollsBackAllPositionsAndSortPreference() throws {
        var db:OpaquePointer?;XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("vault.db").path,&db),SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db,"CREATE TRIGGER deny_reorder BEFORE UPDATE ON objects WHEN NEW.id='\(ids[0])' BEGIN SELECT RAISE(ABORT,'denied'); END",nil,nil,nil),SQLITE_OK)
        XCTAssertNotEqual(reorder([ids[2],ids[0]]),HB_OK);XCTAssertEqual(order(),ids)
        var settings:OpaquePointer?;XCTAssertEqual(hb_vault_settings(vault,&settings),HB_OK);defer { hb_obj_free(settings) }
        XCTAssertNotEqual(hb_obj_get_str(settings,"hosts_sort").str,"manual")
    }
    func testDeletedAndDuplicateIDsCannotPartiallyReorderOrResurrect() {
        XCTAssertNotEqual(reorder([ids[0],ids[0]]),HB_OK);XCTAssertEqual(order(),ids)
        XCTAssertEqual(hb_vault_delete(vault,ids[2]),HB_OK)
        XCTAssertNotEqual(reorder([ids[2],ids[0]]),HB_OK);XCTAssertEqual(order(),[ids[0],ids[1],ids[3]])
    }
}
