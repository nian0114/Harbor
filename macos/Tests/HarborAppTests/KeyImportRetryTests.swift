import AppKit
import CHarbor
import HarborKit
import SQLite3
import XCTest
@testable import Harbor

final class KeyImportRetryTests: XCTestCase {
    private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    private func requireIsolation() throws {
        let env = ProcessInfo.processInfo.environment
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        guard let path = env["HARBOR_DATA_DIR"], env["HARBOR_DEK_FILE"] == "1",
              URL(fileURLWithPath: path).resolvingSymlinksInPath().path.hasPrefix(
                temporary.hasSuffix("/") ? temporary : temporary + "/") else {
            throw XCTSkip("Import rejection tests require an isolated temporary Vault")
        }
    }
    private func ids() -> Set<String> {
        let rows = Vault.shared.list("key")
        defer { rows.forEach { hb_obj_free($0) } }
        return Set(rows.map { hb_obj_id($0).str })
    }
    private func sql(_ text: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(Vault.shared.dataDir.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, text, nil, nil, nil), SQLITE_OK)
    }
    private func writeKey(to url: URL) throws {
        var key = hb_key_info()
        XCTAssertEqual(hb_key_generate(HB_KEY_ED25519, 0, "import-retry-fixture", &key), HB_OK)
        defer { hb_key_info_clear(&key) }
        let text = try XCTUnwrap(key.private_text)
        let bytes = Data(bytes: text, count: strlen(text))
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: bytes,
            attributes: [.posixPermissions: 0o600]))
    }
    private func mount(_ path: String, inline: Bool = false) throws -> (NSWindow, NSWindow, NSSecureTextField, NSButton, NSButton) {
        _ = NSApplication.shared
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: .borderless, backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        if inline {
            let host = HostForm(frame: parent.contentView!.bounds)
            parent.contentView = host
            host.initialField.stringValue = "pending-import-host"
            let auth = try XCTUnwrap(views(host).first { $0.accessibilityIdentifier() == "hf-auth" } as? NSPopUpButton)
            auth.selectItem(at: 1); auth.sendAction(auth.action, to: auth.target)
            host.importKey(path: path)
        } else {
            let page = KeychainPage(frame: parent.contentView!.bounds)
            parent.contentView = page
            page.importKey(path: path)
        }
        let sheet = try XCTUnwrap(NSApp.windows.first { $0.sheetParent === parent })
        let all = views(try XCTUnwrap(sheet.contentView))
        let password = try XCTUnwrap(all.first { $0.accessibilityIdentifier() == "kimp-pass" } as? NSSecureTextField)
        let buttons = all.compactMap { $0 as? NSButton }
        return (parent, sheet, password,
            try XCTUnwrap(buttons.first { $0.title == L("导入") }),
            try XCTUnwrap(buttons.first { $0.title == L("取消") }))
    }
    private func cleanup(_ parent: NSWindow, _ sheet: NSWindow) {
        (sheet.contentView as? HModal)?.dismiss(false)
        parent.endSheet(sheet); sheet.close(); parent.close()
    }
    func testRejectedSecretWriteKeepsTheSelectedFileAndPassphraseForRetry() throws {
        try checkRejectedImport(inline: false)
    }
    func testHostInlineImportRetainsTheHostDraftAndSelectsOnlyTheCommittedKey() throws {
        try checkRejectedImport(inline: true)
    }
    private func checkRejectedImport(inline: Bool) throws {
        try requireIsolation()
        let before = ids()
        let file = Vault.shared.dataDir.appendingPathComponent("import-" + UUID().uuidString)
        try writeKey(to: file)
        let (parent, sheet, password, submit, _) = try mount(file.path, inline: inline)
        defer { cleanup(parent, sheet); try? FileManager.default.removeItem(at: file) }
        password.stringValue = "source-only-import-pass"
        sql("CREATE TRIGGER deny_import_retry BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        defer { sql("DROP TRIGGER IF EXISTS deny_import_retry") }
        submit.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(sheet.sheetParent === parent)
        XCTAssertEqual(password.stringValue, "source-only-import-pass")
        XCTAssertEqual(ids(), before)
        if let host = parent.contentView as? HostForm {
            XCTAssertEqual(host.initialField.stringValue, "pending-import-host")
        }
        sql("DROP TRIGGER deny_import_retry")
        submit.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let after = ids(), created = after.subtracting(before)
        XCTAssertEqual(created.count, 1)
        XCTAssertEqual(password.stringValue, "")
        for id in created { XCTAssertNil(Vault.shared.secret(id, "passphrase")) }
        if let host = parent.contentView as? HostForm {
            XCTAssertEqual(host.initialField.stringValue, "pending-import-host")
            let picker = try XCTUnwrap(views(host).first { $0.accessibilityIdentifier() == "hf-key" } as? NSPopUpButton)
            XCTAssertTrue(picker.title.contains("import-retry-fixture"))
        }
        submit.performClick(nil)
        XCTAssertEqual(ids(), after)
        for id in created { Vault.shared.delete(id) }
    }
    func testInvalidKeyKeepsTheFormOpenAndCancelClearsThePassphrase() throws {
        try requireIsolation()
        let before = ids()
        let file = Vault.shared.dataDir.appendingPathComponent("invalid-" + UUID().uuidString)
        try "not a private key".write(to: file, atomically: true, encoding: .utf8)
        let (parent, sheet, password, submit, cancel) = try mount(file.path)
        defer { cleanup(parent, sheet); try? FileManager.default.removeItem(at: file) }
        password.stringValue = "invalid-file-pass"
        submit.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(sheet.sheetParent === parent)
        XCTAssertEqual(password.stringValue, "invalid-file-pass")
        XCTAssertEqual(ids(), before)
        cancel.performClick(nil)
        XCTAssertEqual(password.stringValue, "")
        XCTAssertEqual(ids(), before)
    }
}
