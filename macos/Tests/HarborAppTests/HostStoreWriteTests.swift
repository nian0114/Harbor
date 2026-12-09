import XCTest
import Foundation
import SQLite3
import CHarbor
import HarborKit
@testable import Harbor

final class HostStoreWriteTests: XCTestCase {
    private var vault: OpaquePointer!
    private var directory: URL!
    private var store: HostStore!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hb-host-write-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let key = [UInt8](repeating: 0x42, count: 32)
        XCTAssertEqual(key.withUnsafeBufferPointer {
            hb_vault_open(directory.appendingPathComponent("vault.db").path, $0.baseAddress, &vault)
        }, HB_OK)
        store = HostStore(vault: vault)
    }
    override func tearDownWithError() throws {
        store = nil; hb_vault_close(vault)
        try FileManager.default.removeItem(at: directory)
    }
    private func sql(_ text: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, text, nil, nil, nil), SQLITE_OK)
    }
    private func host() -> HostRec {
        var host = HostRec(id: "")
        host.name = "original"; host.address = "127.0.0.1"; host.user = "fixture"
        host.os = "debian";host.osPretty = "Debian GNU/Linux 13 (trixie)"
        return host
    }
    func testSuccessfulUpdatePreservesIdentityAndEncryptedCredential() throws {
        let object = try XCTUnwrap(store.apply(host()))
        let id = String(cString: hb_obj_id(object))
        XCTAssertEqual(hb_vault_set_secret(vault, id, "password", "fixture secret"), HB_OK)
        store.reload()
        var edited = try XCTUnwrap(store.hosts.first)
        edited.name = "updated"
        let saved = try XCTUnwrap(store.apply(edited))
        XCTAssertEqual(String(cString: hb_obj_id(saved)), id)
        store.reload(); XCTAssertEqual(store.hosts.count, 1)
        XCTAssertEqual(store.hosts.first?.name, "updated")
        XCTAssertEqual(store.hosts.first?.os,"debian")
        XCTAssertEqual(store.hosts.first?.osPretty,"Debian GNU/Linux 13 (trixie)")
        let secret = try XCTUnwrap(hb_vault_get_secret(vault, id, "password"))
        XCTAssertEqual(String(cString: secret), "fixture secret"); hb_secret_free(secret)
    }
    func testPersistentPreferenceDoesNotSynchronizeATabSessionIdentity() throws {
        var value=host();value.sessionMode="persistent"
        let saved=try XCTUnwrap(store.apply(value));let id=String(cString:hb_obj_id(saved))
        store.reload();XCTAssertEqual(store.hosts.first?.sessionMode,"persistent")
        XCTAssertNil(hb_obj_get_str(store.objs[id],"session_id"))
        value=try XCTUnwrap(store.hosts.first);value.sessionMode="ssh"
        _=try XCTUnwrap(store.apply(value));store.reload();XCTAssertEqual(store.hosts.first?.sessionMode,"ssh")
    }
    func testRejectedUpdateLeavesCachedAndPersistedFieldsIntact() throws {
        _ = try XCTUnwrap(store.apply(host())); store.reload()
        var edited = try XCTUnwrap(store.hosts.first)
        let id = edited.id; edited.name = "must not appear"
        sql("CREATE TRIGGER deny_update BEFORE UPDATE ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        XCTAssertNil(store.apply(edited))
        XCTAssertEqual(String(cString: hb_obj_get_str(store.objs[id], "name")), "original")
        store.reload()
        XCTAssertEqual(store.hosts.first?.name, "original")
    }
    func testRejectedCreationDoesNotPublishACachedObject() {
        sql("CREATE TRIGGER deny_insert BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        XCTAssertNil(store.apply(host()))
        XCTAssertTrue(store.objs.isEmpty)
        store.reload(); XCTAssertTrue(store.hosts.isEmpty)
    }
    func testDeletedOrMissingEditCannotCreateADuplicateOrRestoreAHost() throws {
        let saved = try XCTUnwrap(store.apply(host()))
        let id = String(cString: hb_obj_id(saved))
        store.reload(); let edited = try XCTUnwrap(store.hosts.first)
        XCTAssertEqual(hb_vault_delete(vault, id), HB_OK)
        XCTAssertNil(store.apply(edited))
        var missing = edited; missing.id = UUID().uuidString
        XCTAssertNil(store.apply(missing))
        store.reload(); XCTAssertTrue(store.hosts.isEmpty)
    }
}
