import XCTest
import CHarbor
import SQLite3
@testable import HarborKit

final class VaultExportTests: XCTestCase {
    private var directory: URL!
    private var vault: OpaquePointer!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hb-export-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let key = [UInt8](repeating: 0x42, count: 32)
        XCTAssertEqual(key.withUnsafeBufferPointer {
            hb_vault_open(directory.appendingPathComponent("vault.db").path, $0.baseAddress, &vault)
        }, HB_OK)
    }
    override func tearDownWithError() throws {
        hb_vault_close(vault)
        try FileManager.default.removeItem(at: directory)
    }
    @discardableResult
    private func object(_ type: String, _ fields: [String: String]) throws -> String {
        let o = try XCTUnwrap(hb_obj_new(type)); defer { hb_obj_free(o) }
        for (key, value) in fields { hb_obj_set_str(o, key, value) }
        XCTAssertEqual(hb_vault_put(vault, o), HB_OK)
        return String(cString: hb_obj_id(o))
    }
    func testHostReceiptCountsOnlyExportedRemoteHostsAndNeverSecrets() throws {
        let id = try object("host", ["name": "remote", "address": "example.invalid", "proto": "ssh"])
        try object("host", ["name": "local", "proto": "local"])
        XCTAssertEqual(hb_vault_set_secret(vault, id, "password", "must-not-export-password"), HB_OK)
        let file = try VaultExport(vault: vault, kind: .hosts)
        XCTAssertEqual(file.filename, "harbor-hosts.json"); XCTAssertEqual(file.count, 1)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.text.utf8)) as? [String: Any])
        let hosts = try XCTUnwrap(root["hosts"] as? [[String: Any]])
        XCTAssertEqual(hosts.count, file.count); XCTAssertEqual(hosts[0]["name"] as? String, "remote")
        XCTAssertFalse(file.text.contains("must-not-export-password"))
        XCTAssertFalse(file.text.contains("_fv"))
    }
    func testPublicExportUsesOnlyLivePublicKeysAndSafeNameComments() throws {
        let id = try object("key", ["name": "first\nsecond", "public": "ssh-ed25519 AAAA public-fixture"])
        XCTAssertEqual(hb_vault_set_secret(vault, id, "private", "must-not-export-private"), HB_OK)
        try object("key", ["name": "missing-public"])
        try object("credential", ["name": "credential", "public": "must-not-export-credential"])
        let deleted = try object("key", ["name": "deleted", "public": "must-not-export-deleted"])
        XCTAssertEqual(hb_vault_delete(vault, deleted), HB_OK)
        let file = try VaultExport(vault: vault, kind: .publicKeys)
        XCTAssertEqual(file.count, 1)
        XCTAssertEqual(file.text, "# first second\nssh-ed25519 AAAA public-fixture\n")
        XCTAssertFalse(file.text.contains("must-not-export"))
    }
    func testCSVCountsRecordsWithQuotedMultilineReasonsAndPreservesProtocolColumns() throws {
        let log = ConnectionLog(vault: vault, user: "fixture,\"user\"", host: "host\nname", hostID: "h", proto: "SSH")
        log.finish("error", reason: "first\nsecond,\"quoted\"")
        let second = ConnectionLog(vault: vault, user: "u", host: "h2", hostID: "h2", proto: "RDP")
        second.finish("ok", reason: nil)
        let csv = try VaultExport(vault: vault, kind: .logsCSV)
        let json = try VaultExport(vault: vault, kind: .logsJSON)
        XCTAssertEqual(csv.count, 2); XCTAssertEqual(json.count, 2)
        XCTAssertTrue(csv.text.hasPrefix("\u{feff}Date,User,Host,Protocol,Result,Reason,Duration\r\n"))
        XCTAssertTrue(csv.text.contains("\"first\nsecond,\"\"quoted\"\"\""))
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.text.utf8)) as? [[String: Any]])
        XCTAssertEqual(rows.count, csv.count)
        XCTAssertFalse(csv.text.components(separatedBy: "\r\n")[0].contains("Saved"))
        XCTAssertTrue(rows.allSatisfy { $0["saved"] == nil })
        XCTAssertTrue(rows.contains { $0["reason"] as? String == "first\nsecond,\"quoted\"" })
    }
    func testSnippetExchangeRetainsRunScopeAndEscapedBody() throws {
        let id = try object("snippet", ["title": "quoted \"title\"", "body": "printf 'a,b'\nprintf end", "scope": "group:prod"])
        var o: OpaquePointer?; XCTAssertEqual(hb_vault_get(vault, id, &o), HB_OK)
        hb_obj_set_bool(o, "run", true); XCTAssertEqual(hb_vault_put(vault, o), HB_OK); hb_obj_free(o)
        let file = try VaultExport(vault: vault, kind: .snippets)
        var n = 0
        XCTAssertEqual(hb_vault_import_json(vault, "snippet", file.text, &n), HB_OK)
        XCTAssertEqual(n, 1)
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try VaultExport(vault: vault, kind: .snippets).text.utf8)) as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { $0["run"] as? Bool == true && $0["scope"] as? String == "group:prod" })
        XCTAssertFalse(file.text.contains("_fv"))
    }
    func testSnapshotAndCountDoNotChangeWhileASavePanelIsOpen() throws {
        try object("forward", ["name": "first"])
        let file = try VaultExport(vault: vault, kind: .forwards)
        try object("forward", ["name": "second"])
        XCTAssertEqual(file.count, 1)
        XCTAssertFalse(file.text.contains("second"))
        XCTAssertEqual(try VaultExport(vault: vault, kind: .forwards).count, 2)
        XCTAssertEqual(try VaultExport(vault: vault, kind: .publicKeys).count, 0)
    }
    func testDatabaseReadFailureCannotProduceAnEmptySuccessfulExport() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "ALTER TABLE logs RENAME TO unavailable_logs", nil, nil, nil), SQLITE_OK)
        XCTAssertThrowsError(try VaultExport(vault: vault, kind: .logsCSV))
        XCTAssertThrowsError(try VaultExport(vault: vault, kind: .logsJSON))
    }
}
