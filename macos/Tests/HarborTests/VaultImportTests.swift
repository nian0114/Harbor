import XCTest
import CHarbor
import SQLite3
@testable import HarborKit

final class VaultImportTests: XCTestCase {
    private var directory: URL!
    private var vault: OpaquePointer!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hb-import-\(UUID())")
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
    private func file(_ text: String, name: String = "import.json") throws -> URL {
        let url = directory.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
    private func text(_ object: OpaquePointer, _ key: String) -> String {
        hb_obj_get_str(object, key).map { String(cString: $0) } ?? ""
    }
    func testSSHReceiptCopiesWarningsCountsAndRealJumpIdentityMappings() throws {
        let identity = directory.appendingPathComponent("identity-file").path
        let url = try file("""
        Host bastion
          HostName 127.0.0.1
          User jump
        Host web
          HostName web.invalid
          User deploy
          IdentityFile \(identity)
          ProxyJump bastion,other@127.0.0.2:2202
          ProxyCommand ignored-command
        """, name: "ssh-config")
        let report = VaultImport(vault: vault, kind: .sshConfig, url: url)
        XCTAssertNil(report.failure)
        XCTAssertEqual(report.created, 2); XCTAssertEqual(report.jumps, 1)
        XCTAssertTrue(report.warnings.contains { $0.lowercased().contains("proxycommand") })
        let exported = try VaultExport(vault: vault, kind: .hosts)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(exported.text.utf8)) as? [String: Any])
        let hosts = try XCTUnwrap(root["hosts"] as? [[String: Any]])
        let web = try XCTUnwrap(hosts.first { $0["name"] as? String == "web" })
        XCTAssertEqual(web["identity_file"] as? String, identity)
        let jumps = try XCTUnwrap(web["jump"] as? [String])
        XCTAssertEqual(jumps.count, 2)
        XCTAssertTrue(jumps.allSatisfy { id in hosts.contains { $0["id"] as? String == id } })
        let again = VaultImport(vault: vault, kind: .sshConfig, url: url)
        XCTAssertEqual(again.created, 0); XCTAssertEqual(again.skipped, 2)
        XCTAssertEqual(try VaultExport(vault: vault, kind: .hosts).count, 3)
    }
    func testHostJSONDistinguishesSyntaxRootAndRealDuplicateCounts() throws {
        if case .invalidJSON? = VaultImport(vault: vault, kind: .hosts, url: try file("{")).failure {} else { XCTFail("syntax failure missing") }
        if case .invalidFormat? = VaultImport(vault: vault, kind: .hosts, url: try file("{}")).failure {} else { XCTFail("root failure missing") }
        let url = try file("""
        [{"name":"fixture","address":"example.invalid","proto":"ssh"}]
        """)
        let first = VaultImport(vault: vault, kind: .hosts, url: url)
        XCTAssertNil(first.failure); XCTAssertEqual(first.created, 1)
        let second = VaultImport(vault: vault, kind: .hosts, url: url)
        XCTAssertNil(second.failure); XCTAssertEqual(second.created, 0); XCTAssertEqual(second.skipped, 1)
    }
    func testSnippetsSkipInvalidEntriesAndPreserveRunBodyAndScope() throws {
        let url = try file("""
        [null,{}, {"title":"valid","body":"printf \\\"a,b\\\"\\nnext","scope":"group:prod","run":true,"id":"must-not-reuse","_fv":{}},
         {"title":"default scope","body":"printf ok"}]
        """)
        let report = VaultImport(vault: vault, kind: .snippets, url: url)
        XCTAssertNil(report.failure); XCTAssertEqual(report.created, 2); XCTAssertEqual(report.skipped, 2)
        XCTAssertEqual(report.invalidRows, [1, 2])
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try VaultExport(vault: vault, kind: .snippets).text.utf8)) as? [[String: Any]])
        let valid = try XCTUnwrap(rows.first { $0["title"] as? String == "valid" })
        XCTAssertEqual(valid["scope"] as? String, "group:prod"); XCTAssertEqual(valid["run"] as? Bool, true)
        XCTAssertEqual(valid["body"] as? String, "printf \"a,b\"\nnext")
        XCTAssertNotEqual(valid["id"] as? String, "must-not-reuse")
        XCTAssertEqual(rows.first { $0["title"] as? String == "default scope" }?["scope"] as? String, "global")
    }
    func testSingleSnippetObjectNormalizesFieldsAndKeepsCommandAndScope() throws {
        let report = VaultImport(vault: vault, kind: .snippets, url: try file("""
        {"title":"One object","body":"  printf exact\\nnext","scope":"group:ops","run":true,"unrecognized":"drop me","id":"foreign-id"}
        """))
        XCTAssertNil(report.failure); XCTAssertEqual(report.created, 1)
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try VaultExport(vault: vault, kind: .snippets).text.utf8)) as? [[String: Any]])
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row["body"] as? String, "  printf exact\nnext")
        XCTAssertEqual(row["scope"] as? String, "group:ops"); XCTAssertEqual(row["run"] as? Bool, true)
        XCTAssertNil(row["unrecognized"]); XCTAssertNotEqual(row["id"] as? String, "foreign-id")
    }
    func testSnippetImportRejectsNonBooleanRunAndNonStringScope() throws {
        let report = VaultImport(vault: vault, kind: .snippets, url: try file("""
        [{"title":"number","body":"echo one","run":1},{"title":"string","body":"echo two","run":"false"},
         {"title":"bad scope","body":"echo three","scope":42},{"title":"valid","body":"echo four","run":false}]
        """))
        XCTAssertNil(report.failure); XCTAssertEqual(report.created, 1)
        XCTAssertEqual(report.invalidRows, [1,2,3]); XCTAssertEqual(report.skipped, 3)
    }
    func testRejectedSnippetWriteReportsPartialCountAndStopsFurtherImports() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TRIGGER deny_import BEFORE INSERT ON objects WHEN json_extract(NEW.data,'$.title')='deny' BEGIN SELECT RAISE(ABORT,'denied'); END", nil, nil, nil), SQLITE_OK)
        let report = VaultImport(vault: vault, kind: .snippets, url: try file("""
        [{"title":"first","body":"printf first"},null,{"title":"deny","body":"printf deny"},{"title":"later","body":"printf later"}]
        """))
        XCTAssertEqual(report.created, 1); XCTAssertEqual(report.skipped, 1)
        if case .persistence? = report.failure {} else { XCTFail("must not report full success") }
        XCTAssertEqual(try VaultExport(vault: vault, kind: .snippets).count, 1)
    }
    func testKnownHostsReportsDuplicatesAndWarningsWithoutReadingUserSSHFiles() throws {
        var key = hb_key_info()
        XCTAssertEqual(hb_key_generate(HB_KEY_ED25519, 0, "import-fixture", &key), HB_OK)
        defer { hb_key_info_clear(&key) }
        let line = "import.invalid " + String(cString: try XCTUnwrap(key.public_line))
        let url = try file(line + "\nnot-a-valid-key-line\n", name: "known-fixture")
        let report = VaultImport(vault: vault, kind: .knownHosts, url: url)
        XCTAssertNil(report.failure); XCTAssertEqual(report.created, 1); XCTAssertFalse(report.warnings.isEmpty)
        let again = VaultImport(vault: vault, kind: .knownHosts, url: url)
        XCTAssertNil(again.failure); XCTAssertEqual(again.created, 0); XCTAssertEqual(again.skipped, 1)
    }
    func testExportedHostJSONRestoresFieldsGroupsAndJumpReferencesInAFreshVault() throws {
        let jump = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(jump) }
        hb_obj_set_str(jump, "name", "export jump"); hb_obj_set_str(jump, "address", "jump.invalid")
        hb_obj_set_str(jump, "proto", "ssh"); hb_obj_set_str(jump, "auth", "auto")
        XCTAssertEqual(hb_vault_put(vault, jump), HB_OK)
        let jumpID = String(cString: hb_obj_id(jump))
        let target = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(target) }
        hb_obj_set_str(target, "name", "export target"); hb_obj_set_str(target, "address", "target.invalid")
        hb_obj_set_str(target, "proto", "ssh"); hb_obj_set_str(target, "user", "deploy")
        hb_obj_set_int(target, "port", 2222); hb_obj_set_str(target, "group", "Prod")
        hb_obj_set_int(target, "order", 5); hb_obj_set_str(target, "auth", "ask")
        let jumps = [strdup(jumpID)!]; defer { jumps.forEach { free($0) } }
        hb_obj_set_strv(target, "jump", jumps.map { UnsafePointer($0) }, 1)
        let tags = [strdup("ops")!, strdup("prod")!]; defer { tags.forEach { free($0) } }
        hb_obj_set_strv(target, "tags", tags.map { UnsafePointer($0) }, 2)
        XCTAssertEqual(hb_vault_put(vault, target), HB_OK)
        let targetID = String(cString: hb_obj_id(target))
        let local = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(local) }
        hb_obj_set_str(local, "name", "export local"); hb_obj_set_str(local, "proto", "local")
        XCTAssertEqual(hb_vault_put(vault, local), HB_OK)
        let group = try XCTUnwrap(hb_obj_new("group")); defer { hb_obj_free(group) }
        hb_obj_set_str(group, "name", "Prod"); hb_obj_set_int(group, "order", 2)
        XCTAssertEqual(hb_vault_put(vault, group), HB_OK)

        let exported = try VaultExport(vault: vault, kind: .hosts)
        XCTAssertEqual(exported.count, 2)
        let url = try file(exported.text, name: "roundtrip-hosts.json")
        let otherDirectory = directory.appendingPathComponent("fresh")
        try FileManager.default.createDirectory(at: otherDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: otherDirectory) }
        var otherVault: OpaquePointer?
        let rawKey = [UInt8](repeating: 0x42, count: 32)
        XCTAssertEqual(rawKey.withUnsafeBufferPointer {
            hb_vault_open(otherDirectory.appendingPathComponent("vault.db").path, $0.baseAddress, &otherVault)
        }, HB_OK)
        let fresh = try XCTUnwrap(otherVault); defer { hb_vault_close(fresh) }

        let report = VaultImport(vault: fresh, kind: .hosts, url: url)
        XCTAssertNil(report.failure)
        XCTAssertEqual(report.created, 2); XCTAssertEqual(report.skipped, 0)
        var objects: UnsafeMutablePointer<OpaquePointer?>?; var count = 0
        XCTAssertEqual(hb_vault_list(fresh, "host", &objects, &count), HB_OK)
        let hosts = (0..<count).compactMap { objects?[$0] }.map { object -> (OpaquePointer, String, String) in
            (object, String(cString: hb_obj_id(object)), text(object, "name"))
        }
        defer { hosts.forEach { hb_obj_free($0.0) }; free(objects) }
        XCTAssertEqual(Set(hosts.map(\.2)), ["export jump", "export target"])
        let newJump = try XCTUnwrap(hosts.first { $0.2 == "export jump" })
        let newTarget = try XCTUnwrap(hosts.first { $0.2 == "export target" })
        XCTAssertNotEqual(newJump.1, jumpID); XCTAssertNotEqual(newTarget.1, targetID)
        XCTAssertEqual(text(newTarget.0, "address"), "target.invalid")
        XCTAssertEqual(text(newTarget.0, "user"), "deploy")
        XCTAssertEqual(hb_obj_get_int(newTarget.0, "port", 0), 2222)
        XCTAssertEqual(hb_obj_get_int(newTarget.0, "order", 0), 5)
        XCTAssertEqual(text(newTarget.0, "group"), "Prod")
        var jumpList: UnsafeMutablePointer<UnsafePointer<CChar>?>?
        let jumpCount = hb_obj_get_strv(newTarget.0, "jump", &jumpList)
        let restoredJumps = (0..<jumpCount).compactMap { jumpList?[$0].map { String(cString: $0) } }
        free(jumpList)
        XCTAssertEqual(restoredJumps, [newJump.1])
        var tagList: UnsafeMutablePointer<UnsafePointer<CChar>?>?
        let tagCount = hb_obj_get_strv(newTarget.0, "tags", &tagList)
        let restoredTags = (0..<tagCount).compactMap { tagList?[$0].map { String(cString: $0) } }
        free(tagList)
        XCTAssertEqual(restoredTags, ["ops", "prod"])
        var groups: UnsafeMutablePointer<OpaquePointer?>?; var groupCount = 0
        XCTAssertEqual(hb_vault_list(fresh, "group", &groups, &groupCount), HB_OK)
        defer { hb_obj_list_free(groups, groupCount) }
        XCTAssertTrue((0..<groupCount).contains { index in
            groups?[index].map { text($0, "name") == "Prod" } == true
        })

        let again = VaultImport(vault: fresh, kind: .hosts, url: url)
        XCTAssertNil(again.failure); XCTAssertEqual(again.created, 0); XCTAssertEqual(again.skipped, 2)
    }
    func testUnreadableAndNonUTF8JSONCannotSilentlySucceed() throws {
        let missing = directory.appendingPathComponent("absent.json")
        XCTAssertNotNil(VaultImport(vault: vault, kind: .sshConfig, url: missing).failure)
        XCTAssertNotNil(VaultImport(vault: vault, kind: .knownHosts, url: missing).failure)
        if case .unreadable? = VaultImport(vault: vault, kind: .snippets, url: missing).failure {} else { XCTFail("read failure missing") }
        let bad = directory.appendingPathComponent("non-utf8.json")
        try Data([0xff, 0xfe, 0x00]).write(to: bad)
        if case .unreadable? = VaultImport(vault: vault, kind: .snippets, url: bad).failure {} else { XCTFail("encoding failure missing") }
        let empty = VaultImport(vault: vault, kind: .snippets, url: try file("[null,{}]"))
        XCTAssertNil(empty.failure); XCTAssertEqual(empty.created, 0); XCTAssertEqual(empty.invalidRows, [1, 2])
    }
}
