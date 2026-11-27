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
