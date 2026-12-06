import AppKit
import CHarbor
import HarborKit
import SQLite3
import XCTest
@testable import Harbor

final class PasswordCredentialRetryTests: XCTestCase {
    private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    private func requireIsolation() throws {
        let env = ProcessInfo.processInfo.environment
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        guard let path = env["HARBOR_DATA_DIR"], env["HARBOR_DEK_FILE"] == "1",
              URL(fileURLWithPath: path).resolvingSymlinksInPath().path.hasPrefix(
                temporary.hasSuffix("/") ? temporary : temporary + "/") else {
            throw XCTSkip("Credential failure injection requires a temporary isolated Vault")
        }
    }
    private func sql(_ statement: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(Vault.shared.dataDir.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, statement, nil, nil, nil), SQLITE_OK)
    }
    private func ids() -> Set<String> {
        let rows = Vault.shared.list("cred")
        defer { rows.forEach { hb_obj_free($0) } }
        return Set(rows.map { hb_obj_id($0).str })
    }
    private func mount() throws -> (NSWindow, NSWindow, NSTextField, NSSecureTextField, NSButton, NSButton) {
        _ = NSApplication.shared
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: .borderless, backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        parent.contentView = KeychainPage(frame: parent.contentView!.bounds)
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("newCred"), to: parent.contentView, from: nil))
        let sheet = try XCTUnwrap(NSApp.windows.first { $0.sheetParent === parent })
        let all = views(try XCTUnwrap(sheet.contentView))
        let name = try XCTUnwrap(all.first { $0.accessibilityIdentifier() == "cred-name" } as? NSTextField)
        let password = try XCTUnwrap(all.first { $0.accessibilityIdentifier() == "cred-pass" } as? NSSecureTextField)
        let buttons = all.compactMap { $0 as? NSButton }
        return (parent, sheet, name, password,
                try XCTUnwrap(buttons.first { $0.title == L("保存") }),
                try XCTUnwrap(buttons.first { $0.title == L("取消") }))
    }
    private func cleanup(_ parent: NSWindow, _ sheet: NSWindow) {
        (sheet.contentView as? HModal)?.dismiss(false)
        parent.endSheet(sheet); sheet.close(); parent.close()
    }
    func testRejectedPasswordWriteCannotPublishAPartialCredentialAndCanRetry() throws {
        try requireIsolation()
        let before = ids()
        let (parent, sheet, name, password, save, _) = try mount()
        defer { cleanup(parent, sheet) }
        name.stringValue = "credential-retry-" + UUID().uuidString
        password.stringValue = "isolated-credential-secret"
        let draftName = name.stringValue
        sql("CREATE TRIGGER deny_credential_secret BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        defer { sql("DROP TRIGGER IF EXISTS deny_credential_secret") }
        save.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(ids(), before, "Failure must roll back the metadata, not publish a passwordless credential")
        XCTAssertTrue(sheet.sheetParent === parent)
        XCTAssertEqual(name.stringValue, draftName)
        XCTAssertEqual(password.stringValue, "isolated-credential-secret")
        sql("DROP TRIGGER deny_credential_secret")
        save.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let after = ids(), created = after.subtracting(before)
        XCTAssertEqual(created.count, 1)
        for id in created {
            XCTAssertEqual(Vault.shared.secret(id, "password"), "isolated-credential-secret")
        }
        XCTAssertEqual(password.stringValue, "")
        save.performClick(nil)
        XCTAssertEqual(ids(), after)
        for id in created { Vault.shared.delete(id) }
    }
    func testEmptyPasswordStaysOpenAndCancelClearsTheDraftWithoutSaving() throws {
        try requireIsolation()
        let before = ids()
        let (parent, sheet, _, password, save, cancel) = try mount()
        defer { cleanup(parent, sheet) }
        save.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(sheet.sheetParent === parent)
        XCTAssertEqual(ids(), before)
        password.stringValue = "cancel-only-credential-secret"
        cancel.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(password.stringValue, "")
        XCTAssertEqual(ids(), before)
    }
}
