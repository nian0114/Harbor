import XCTest
import Foundation
import SQLite3
import CHarbor
@testable import HarborKit

final class VaultDeletionTests: XCTestCase {
    private var vault: OpaquePointer!
    private var directory: URL!
    private var now: TimeInterval = 100

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hb-undo-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let key = [UInt8](repeating: 0x35, count: 32)
        XCTAssertEqual(key.withUnsafeBufferPointer {
            hb_vault_open(directory.appendingPathComponent("vault.db").path, $0.baseAddress, &vault)
        }, HB_OK)
        now = 100
    }
    override func tearDownWithError() throws {
        hb_vault_close(vault); vault = nil
        try FileManager.default.removeItem(at: directory)
    }
    private func create(_ type: String, _ fields: [String: String] = [:]) -> String {
        let object = hb_obj_new(type)!
        defer { hb_obj_free(object) }
        for (key, value) in fields { hb_obj_set_str(object, key, value) }
        XCTAssertEqual(hb_vault_put(vault, object), HB_OK)
        return String(cString: hb_obj_id(object))
    }
    private func object(_ id: String) -> OpaquePointer {
        var object: OpaquePointer?
        XCTAssertEqual(hb_vault_get(vault, id, &object), HB_OK)
        return object!
    }
    private func deleted(_ id: String) -> Bool {
        let value = object(id); defer { hb_obj_free(value) }
        return hb_obj_tombstone(value)
    }
    private func field(_ id: String, _ key: String) -> String? {
        let value = object(id); defer { hb_obj_free(value) }
        return hb_obj_get_str(value, key).map { String(cString: $0) }
    }
    private func set(_ id: String, _ fields: [String: String]) {
        let value = object(id); defer { hb_obj_free(value) }
        for (key, text) in fields { hb_obj_set_str(value, key, text) }
        XCTAssertEqual(hb_vault_put(vault, value), HB_OK)
    }
    private func sql(_ statement: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, statement, nil, nil, nil), SQLITE_OK)
    }
    private func transaction(_ id: String, type: String) throws -> VaultDeletion {
        try VaultDeletion(vault: vault, id: id, type: type, clock: { self.now })
    }

    func testUndoRestoresIdentityFieldsOrderAndEncryptedSecretExactlyOnce() throws {
        let id = create("host", ["name": "original", "address": "127.0.0.1", "group": "production"])
        let value = object(id); hb_obj_set_int(value, "order", 42)
        XCTAssertEqual(hb_vault_put(vault, value), HB_OK); hb_obj_free(value)
        XCTAssertEqual(hb_vault_set_secret(vault, id, "password", "test-secret"), HB_OK)
        let deletion = try transaction(id, type: "host")
        XCTAssertTrue(deleted(id))
        now += 8.99
        try deletion.undo()
        XCTAssertFalse(deleted(id))
        XCTAssertEqual(field(id, "group"), "production")
        let restored = object(id); defer { hb_obj_free(restored) }
        XCTAssertEqual(hb_obj_get_int(restored, "order", 0), 42)
        let secret = try XCTUnwrap(hb_vault_get_secret(vault, id, "password"))
        XCTAssertEqual(String(cString: secret), "test-secret"); hb_secret_free(secret)
        XCTAssertThrowsError(try deletion.undo())
    }

    func testKeyCascadeUndoRestoresReferencesWithoutOverwritingNewCredentials() throws {
        let key = create("key", ["name": "original key"]), other = create("key")
        let first = create("host", ["auth": "key", "key_id": key])
        let changed = create("host", ["auth": "key", "key_id": key])
        let password = create("host", ["auth": "key", "key_id": key])
        let removed = create("host", ["auth": "key", "key_id": key])
        XCTAssertEqual(hb_vault_set_secret(vault, key, "private", "private-fixture"), HB_OK)
        let deletion = try transaction(key, type: "key")
        XCTAssertTrue(deleted(key)); XCTAssertNil(field(first, "key_id"))
        XCTAssertEqual(field(first, "auth"), "auto")
        set(changed, ["key_id": other, "auth": "key"])
        set(password, ["auth": "password"])
        XCTAssertEqual(hb_vault_delete(vault, removed), HB_OK)
        try deletion.undo()
        XCTAssertFalse(deleted(key))
        XCTAssertEqual(field(first, "key_id"), key); XCTAssertEqual(field(first, "auth"), "key")
        XCTAssertEqual(field(changed, "key_id"), other)
        XCTAssertEqual(field(password, "auth"), "password"); XCTAssertNil(field(password, "key_id"))
        XCTAssertTrue(deleted(removed))
        let secret = try XCTUnwrap(hb_vault_get_secret(vault, key, "private"))
        XCTAssertEqual(String(cString: secret), "private-fixture"); hb_secret_free(secret)
    }

    func testNineSecondDeadlineAppliesEvenWithoutAToastTimer() throws {
        let id = create("snippet")
        let deletion = try transaction(id, type: "snippet")
        now += 9
        XCTAssertThrowsError(try deletion.undo())
        XCTAssertTrue(deleted(id))
    }
    func testDeferredWindowStartsAtThePresentedDeadlineAfterSlowRefresh() throws {
        let id = create("snippet", ["title": "deferred fixture"])
        let deletion = try VaultDeletion(vault: vault, id: id, type: "snippet", deferUndoWindow: true, clock: { self.now })
        now = 104
        deletion.beginUndoWindow(endingAt: 113)
        now = 112.999
        try deletion.undo()
        XCTAssertFalse(deleted(id)); XCTAssertEqual(field(id, "title"), "deferred fixture")
    }
    func testDeferredWindowCannotBeUsedUnarmedRearmedOrForMoreThanNineSeconds() throws {
        let unarmedID = create("snippet")
        let unarmed = try VaultDeletion(vault: vault, id: unarmedID, type: "snippet", deferUndoWindow: true, clock: { self.now })
        XCTAssertThrowsError(try unarmed.undo()); XCTAssertTrue(deleted(unarmedID))
        now = 200
        let id = create("snippet")
        let deletion = try VaultDeletion(vault: vault, id: id, type: "snippet", deferUndoWindow: true, clock: { self.now })
        deletion.beginUndoWindow(endingAt: 209)
        now = 204; deletion.beginUndoWindow(endingAt: 1000)
        now = 209; XCTAssertThrowsError(try deletion.undo()); XCTAssertTrue(deleted(id))
        now = 300
        let longID = create("snippet")
        let bounded = try VaultDeletion(vault: vault, id: longID, type: "snippet", deferUndoWindow: true, clock: { self.now })
        bounded.beginUndoWindow(endingAt: 1000)
        now = 309; XCTAssertThrowsError(try bounded.undo()); XCTAssertTrue(deleted(longID))
    }

    func testChangedTombstoneCannotBeRestoredByAnOlderUndo() throws {
        let id = create("host")
        let deletion = try transaction(id, type: "host")
        XCTAssertEqual(hb_vault_undelete(vault, id), HB_OK)
        XCTAssertEqual(hb_vault_delete(vault, id), HB_OK)
        XCTAssertThrowsError(try deletion.undo())
        XCTAssertTrue(deleted(id))
    }

    func testWipeInvalidatesUndoWithoutResurrectingData() throws {
        let id = create("host")
        let deletion = try transaction(id, type: "host")
        XCTAssertEqual(hb_vault_wipe(vault), HB_OK)
        XCTAssertThrowsError(try deletion.undo())
        var missing: OpaquePointer?
        XCTAssertEqual(hb_vault_get(vault, id, &missing), HB_ERR_NOT_FOUND)
    }

    func testWrongTypeAndAlreadyDeletedObjectsAreRejected() throws {
        let id = create("host")
        XCTAssertThrowsError(try transaction(id, type: "key"))
        XCTAssertFalse(deleted(id))
        let deletion = try transaction(id, type: "host")
        deletion.expire()
        XCTAssertThrowsError(try transaction(id, type: "host"))
        XCTAssertThrowsError(try deletion.undo())
    }

    func testCascadeFailureRollsBackKeyAndHostChanges() throws {
        let key = create("key"), host = create("host", ["key_id": "", "auth": "key"])
        set(host, ["key_id": key])
        sql("CREATE TRIGGER deny_update BEFORE UPDATE ON objects WHEN OLD.id='\(host)' BEGIN SELECT RAISE(ABORT,'denied'); END")
        XCTAssertThrowsError(try transaction(key, type: "key"))
        XCTAssertFalse(deleted(key)); XCTAssertEqual(field(host, "key_id"), key)
        XCTAssertEqual(field(host, "auth"), "key")
    }

    func testFailedUndoCanRetryWithinTheDeadline() throws {
        let id = create("known")
        let deletion = try transaction(id, type: "known")
        sql("CREATE TRIGGER deny_update BEFORE UPDATE ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        XCTAssertThrowsError(try deletion.undo()); XCTAssertTrue(deleted(id))
        sql("DROP TRIGGER deny_update")
        try deletion.undo(); XCTAssertFalse(deleted(id))
    }
}
