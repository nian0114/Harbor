import AppKit
import CHarbor
import HarborKit
import SQLite3
import XCTest
@testable import Harbor

final class KeyEditPersistenceTests: XCTestCase {
    private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    private func requireIsolation() throws {
        let env = ProcessInfo.processInfo.environment
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        guard let path = env["HARBOR_DATA_DIR"], env["HARBOR_DEK_FILE"] == "1",
              URL(fileURLWithPath: path).resolvingSymlinksInPath().path.hasPrefix(
                temporary.hasSuffix("/") ? temporary : temporary + "/") else {
            throw XCTSkip("Key edit failure tests require a temporary isolated Vault")
        }
    }
    private func sql(_ statement: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(Vault.shared.dataDir.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, statement, nil, nil, nil), SQLITE_OK)
    }
    private func mount() throws -> (String, NSWindow, NSWindow, NSTextField, NSButton) {
        _ = NSApplication.shared
        let vault = try XCTUnwrap(Vault.shared.vault)
        let saved = try KeyStorage.generate(vault: vault, type: HB_KEY_ED25519, bits: 0,
            name: "edit-fixture", pass: "", confirm: true).get()
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: .borderless, backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let page = KeychainPage(frame: parent.contentView!.bounds)
        parent.contentView = page
        let table = try XCTUnwrap(views(page).compactMap { $0 as? NSTableView }.first)
        var edit: NSButton?
        for row in 0..<table.numberOfRows {
            guard let cell = page.tableView(table, viewFor: table.tableColumns.last, row: row) else { continue }
            edit = views(cell).compactMap { $0 as? NSButton }.first {
                $0.accessibilityIdentifier() == "kc-edit-" + saved.id
            }
            if edit != nil { break }
        }
        try XCTUnwrap(edit).performClick(nil)
        let sheet = try XCTUnwrap(NSApp.windows.first { $0.sheetParent === parent })
        let all = views(try XCTUnwrap(sheet.contentView))
        return (saved.id, parent, sheet,
            try XCTUnwrap(all.first { $0.accessibilityIdentifier() == "kedit-name" } as? NSTextField),
            try XCTUnwrap(all.compactMap { $0 as? NSButton }.first { $0.title == L("保存") }))
    }
    private func cleanup(_ id: String, _ parent: NSWindow, _ sheet: NSWindow) {
        (sheet.contentView as? HModal)?.dismiss(false)
        parent.endSheet(sheet); sheet.close(); parent.close(); Vault.shared.delete(id)
    }
    func testRejectedEditCanRetryWithoutOverwritingOtherCurrentMetadataOrSecrets() throws {
        try requireIsolation()
        let capability = Biometric.canEvaluate
        Biometric.canEvaluate = { false }
        defer { Biometric.canEvaluate = capability }
        let (id, parent, sheet, name, save) = try mount()
        defer { cleanup(id, parent, sheet) }
        name.stringValue = "retained-edit-draft"
        let vault = try XCTUnwrap(Vault.shared.vault)
        let current = try XCTUnwrap(Vault.shared.get(id))
        hb_obj_set_str(current, "comment", "concurrent-note")
        XCTAssertEqual(hb_vault_put(vault, current), HB_OK)
        hb_obj_free(current)
        let privateBefore = try XCTUnwrap(Vault.shared.secret(id, "private"))
        sql("CREATE TRIGGER deny_key_edit BEFORE UPDATE OF data ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        defer { sql("DROP TRIGGER IF EXISTS deny_key_edit") }
        save.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(sheet.sheetParent === parent)
        XCTAssertEqual(name.stringValue, "retained-edit-draft")
        sql("DROP TRIGGER deny_key_edit")
        save.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let stored = try XCTUnwrap(Vault.shared.get(id)); defer { hb_obj_free(stored) }
        XCTAssertEqual(hb_obj_get_str(stored, "name").str, "retained-edit-draft")
        XCTAssertEqual(hb_obj_get_str(stored, "comment").str, "concurrent-note")
        XCTAssertTrue(hb_obj_get_bool(stored, "confirm", false))
        XCTAssertTrue(Vault.shared.secret(id, "private") == privateBefore)
    }
    func testDeletedKeyCannotBeResurrectedByAnOpenEditor() throws {
        try requireIsolation()
        let (id, parent, sheet, name, save) = try mount()
        defer { cleanup(id, parent, sheet) }
        name.stringValue = "must-not-resurrect"
        XCTAssertEqual(hb_vault_delete(try XCTUnwrap(Vault.shared.vault), id), HB_OK)
        save.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let stored = try XCTUnwrap(Vault.shared.get(id)); defer { hb_obj_free(stored) }
        XCTAssertTrue(hb_obj_tombstone(stored))
        XCTAssertTrue(sheet.sheetParent === parent)
        XCTAssertEqual(name.stringValue, "must-not-resurrect")
    }
}
