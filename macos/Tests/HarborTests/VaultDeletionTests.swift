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
    private func reopen() {
        hb_vault_close(vault); vault = nil
        let key = [UInt8](repeating: 0x35, count: 32)
        XCTAssertEqual(key.withUnsafeBufferPointer {
            hb_vault_open(directory.appendingPathComponent("vault.db").path, $0.baseAddress, &vault)
        }, HB_OK)
    }
    private func strings(_ id: String, _ key: String) -> [String] {
        let value = object(id); defer { hb_obj_free(value) }
        var list: UnsafeMutablePointer<UnsafePointer<CChar>?>?
        let count = hb_obj_get_strv(value, key, &list)
        defer { free(list) }
        return (0..<count).compactMap { index in list?[index].map { String(cString: $0) } }
    }
    private func setStrings(_ id: String, _ key: String, _ values: [String]) {
        let value = object(id); defer { hb_obj_free(value) }
        let copies = values.map { strdup($0)! }
        defer { copies.forEach { free($0) } }
        hb_obj_set_strv(value, key, copies.map { UnsafePointer($0) }, copies.count)
        XCTAssertEqual(hb_vault_put(vault, value), HB_OK)
    }

    func testUndoAndReferencesSurviveVaultRestart() throws {
        let key = create("key", ["name": "restart key"])
        let jump = create("host", ["name": "restart jump", "address": "jump.invalid"])
        let snippet = create("snippet", ["title": "restart snippet", "body": "printf ok"])
        let group = "Restart Group " + UUID().uuidString
        let groupID = create("group", ["name": group])
        let host = create("host", ["name": "restart target", "address": "example.invalid",
            "proto": "ssh", "user": "deploy", "group": group, "auth": "key",
            "key_id": key, "startup_snippet": snippet])
        let value = object(host); hb_obj_set_int(value, "order", 17); hb_vault_put(vault, value); hb_obj_free(value)
        setStrings(host, "tags", ["ops", "prod"])
        setStrings(host, "jump", [jump])
        XCTAssertEqual(hb_vault_set_secret(vault, host, "password", "restart secret"), HB_OK)
        let dependent = create("host", ["name": "dependent", "address": "dependent.invalid",
            "proto": "ssh", "auth": "auto"])
        setStrings(dependent, "jump", [host])

        let deletion = try transaction(host, type: "host")
        XCTAssertTrue(deleted(host))
        try deletion.undo()
        XCTAssertFalse(deleted(host))

        reopen()
        XCTAssertEqual(field(host, "name"), "restart target")
        XCTAssertEqual(field(host, "group"), group)
        XCTAssertEqual(field(host, "key_id"), key)
        XCTAssertEqual(field(host, "startup_snippet"), snippet)
        XCTAssertEqual(strings(host, "tags"), ["ops", "prod"])
        XCTAssertEqual(strings(host, "jump"), [jump])
        XCTAssertEqual(strings(dependent, "jump"), [host])
        let restored = object(host); defer { hb_obj_free(restored) }
        XCTAssertEqual(hb_obj_get_int(restored, "order", 0), 17)
        let secretPtr = try XCTUnwrap(hb_vault_get_secret(vault, host, "password"))
        let secret = String(cString: secretPtr); hb_secret_free(secretPtr)
        XCTAssertEqual(secret, "restart secret")
        XCTAssertFalse(deleted(key)); XCTAssertFalse(deleted(jump)); XCTAssertFalse(deleted(snippet))
        XCTAssertFalse(deleted(groupID))

        // After a real delete and restart, the deleted host stays gone while
        // existing jump references remain stored and resolve as unavailable.
        let second = try transaction(host, type: "host")
        second.expire()
        reopen()
        XCTAssertTrue(deleted(host))
        var objects: UnsafeMutablePointer<OpaquePointer?>?; var count = 0
        XCTAssertEqual(hb_vault_list(vault, "host", &objects, &count), HB_OK)
        defer { hb_obj_list_free(objects, count) }
        XCTAssertFalse((0..<count).contains { index in
            objects?[index].map { String(cString: hb_obj_id($0)) } == host
        })
        XCTAssertEqual(strings(dependent, "jump"), [host])
        var target = HostRec(id: dependent)
        target.proto = "ssh"; target.address = "dependent.invalid"; target.port = 22
        target.jumps = [host]
        XCTAssertEqual(HostRoutes.validate([host], targetID: dependent, hosts: [target]), .unavailable(host))
    }

    func testKeyCascadeRestartKeepsClearedReferencesAndUndoRestoresThem() throws {
        let key = create("key", ["name": "cascade restart key"])
        XCTAssertEqual(hb_vault_set_secret(vault, key, "private", "restart private"), HB_OK)
        let cleared = create("host", ["name": "cleared", "auth": "key", "key_id": key])
        let retained = create("host", ["name": "retained", "auth": "key", "key_id": key])
        _ = try transaction(key, type: "key")
        XCTAssertTrue(deleted(key))
        XCTAssertNil(field(cleared, "key_id")); XCTAssertEqual(field(cleared, "auth"), "auto")
        XCTAssertNil(field(retained, "key_id")); XCTAssertEqual(field(retained, "auth"), "auto")

        reopen()
        XCTAssertTrue(deleted(key))
        XCTAssertNil(field(cleared, "key_id")); XCTAssertEqual(field(cleared, "auth"), "auto")
        XCTAssertNil(field(retained, "key_id")); XCTAssertEqual(field(retained, "auth"), "auto")

        let undoKey = create("key", ["name": "undo restart key"])
        XCTAssertEqual(hb_vault_set_secret(vault, undoKey, "private", "undo restart private"), HB_OK)
        let linked = create("host", ["name": "linked", "auth": "key", "key_id": undoKey])
        let undo = try transaction(undoKey, type: "key")
        try undo.undo()
        reopen()
        XCTAssertFalse(deleted(undoKey))
        XCTAssertEqual(field(linked, "key_id"), undoKey)
        XCTAssertEqual(field(linked, "auth"), "key")
        let secretPtr = try XCTUnwrap(hb_vault_get_secret(vault, undoKey, "private"))
        let secret = String(cString: secretPtr); hb_secret_free(secretPtr)
        XCTAssertEqual(secret, "undo restart private")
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
