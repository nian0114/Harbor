import AppKit
import CHarbor
import HarborKit
import SQLite3
import XCTest
@testable import Harbor

final class KeyGenerationRetryTests: XCTestCase {
    private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    private func field<T: NSView>(_ id: String, in view: NSView, as type: T.Type) throws -> T {
        try XCTUnwrap(views(view).first { $0.accessibilityIdentifier() == id } as? T)
    }
    private func requireIsolatedVault() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["HARBOR_DATA_DIR"], env["HARBOR_DEK_FILE"] == "1" else {
            throw XCTSkip("Requires an isolated temporary Vault and file DEK")
        }
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        guard URL(fileURLWithPath: path).resolvingSymlinksInPath().path.hasPrefix(
            temporary.hasSuffix("/") ? temporary : temporary + "/") else {
            throw XCTSkip("Persistence failure injection must only use temporary data")
        }
    }
    private func sql(_ statement: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(Vault.shared.dataDir.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, statement, nil, nil, nil), SQLITE_OK)
    }
    private func keyIDs() -> Set<String> {
        let objects = Vault.shared.list("key")
        defer { objects.forEach { hb_obj_free($0) } }
        return Set(objects.map { hb_obj_id($0).str })
    }
    private func mount() throws -> (NSWindow, HModal) {
        _ = NSApplication.shared
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: .borderless, backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let page = KeychainPage(frame: parent.contentView!.bounds)
        parent.contentView = page
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("genKey"), to: page, from: nil))
        // An unshown parent need not expose attachedSheet. The actual child
        // still records its sheetParent, including in a non-desktop test run.
        let sheet = try XCTUnwrap(NSApp.windows.first { $0.sheetParent === parent })
        return (parent, try XCTUnwrap(sheet.contentView as? HModal))
    }

    func testRejectedSecretWriteRetainsTheSameDraftAndCanRetryOnce() throws {
        try requireIsolatedVault()
        let before = keyIDs()
        let (parent, modal) = try mount()
        defer { modal.dismiss(false); parent.close() }
        let sheet = try XCTUnwrap(modal.window)
        let name = try field("kgen-name", in: modal, as: NSTextField.self)
        let pass = try field("kgen-pass", in: modal, as: NSSecureTextField.self)
        let type = try field("kgen-type", in: modal, as: NSPopUpButton.self)
        let confirm = try field("kgen-confirm", in: modal, as: VSwitch.self)
        let button = try XCTUnwrap(modal.foot.arrangedSubviews.compactMap { $0 as? HBtn }.last)
        let draftName = "retry-" + UUID().uuidString
        name.stringValue = draftName
        pass.stringValue = "isolated-retry-secret"
        type.selectItem(at: 1)
        confirm.setOn(false)
        let selected = type.selectedItem
        XCTAssertTrue(sheet.makeFirstResponder(pass))
        let editor = try XCTUnwrap(pass.currentEditor() as? NSTextView)
        let selection = NSRange(location: 2, length: 4)
        editor.setSelectedRange(selection)
        try sql("CREATE TRIGGER deny_key_retry BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        defer { try? sql("DROP TRIGGER IF EXISTS deny_key_retry") }
        button.performClick(nil)
        XCTAssertTrue(modal.window === sheet)
        XCTAssertTrue(sheet.sheetParent === parent)
        XCTAssertEqual(name.stringValue, draftName)
        XCTAssertEqual(pass.stringValue, "isolated-retry-secret")
        XCTAssertTrue(type.selectedItem === selected)
        XCTAssertTrue(sheet.firstResponder === editor)
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertEqual(keyIDs(), before, "Rejected persistence must not publish a partial key")
        XCTAssertTrue(views(modal).contains { $0 is SftpToast }, "Failure must be visible in the open form")
        try sql("DROP TRIGGER deny_key_retry")
        button.performClick(nil)
        let after = keyIDs()
        XCTAssertEqual(after.subtracting(before).count, 1)
        XCTAssertEqual(pass.stringValue, "", "A successful close clears the transient passphrase")
        button.performClick(nil)
        XCTAssertEqual(keyIDs(), after, "A queued second action cannot generate another key")
        for id in after.subtracting(before) { Vault.shared.delete(id) }
    }

    func testCancelClearsThePassphraseWithoutGeneratingAKey() throws {
        try requireIsolatedVault()
        let before = keyIDs()
        let (parent, modal) = try mount()
        defer { modal.dismiss(false); parent.close() }
        let pass = try field("kgen-pass", in: modal, as: NSSecureTextField.self)
        pass.stringValue = "cancel-only-secret"
        modal.dismiss(false)
        XCTAssertEqual(pass.stringValue, "")
        XCTAssertEqual(keyIDs(), before)
    }

    func testHostInlineGenerationKeepsTheHostAndKeyDraftsUntilAWriteSucceeds() throws {
        try requireIsolatedVault()
        let before = keyIDs()
        let parent = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 700),
            styleMask: .borderless, backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let host = HostForm(frame: parent.contentView!.bounds)
        parent.contentView = host
        let alias = try field("hf-alias", in: host, as: NSTextField.self)
        alias.stringValue = "pending-host-draft"
        let address = try field("hf-address", in: host, as: NSTextField.self)
        address.stringValue = "127.0.0.1"
        let auth = try field("hf-auth", in: host, as: NSPopUpButton.self)
        auth.selectItem(at: 1); auth.sendAction(auth.action, to: auth.target)
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("genKeyInline"), to: host, from: nil))
        let sheet = try XCTUnwrap(NSApp.windows.first { $0.sheetParent === parent })
        let root = try XCTUnwrap(sheet.contentView)
        defer {
            (root as? HModal)?.dismiss(false)
            parent.endSheet(sheet); sheet.close(); parent.close()
        }
        let name = try field("kgen-name", in: root, as: NSTextField.self)
        let pass = try field("kgen-pass", in: root, as: NSSecureTextField.self)
        let type = try field("kgen-type", in: root, as: NSPopUpButton.self)
        let button = try XCTUnwrap(views(root).compactMap { $0 as? NSButton }.first { $0.title == L("生成密钥") })
        let draftName = "inline-retry-" + UUID().uuidString
        name.stringValue = draftName; pass.stringValue = "inline-only-secret"
        type.selectItem(at: 1)
        let selected = type.selectedItem
        try sql("CREATE TRIGGER deny_inline_key_retry BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        defer { try? sql("DROP TRIGGER IF EXISTS deny_inline_key_retry") }
        button.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(sheet.sheetParent === parent)
        XCTAssertEqual(name.stringValue, draftName)
        XCTAssertEqual(pass.stringValue, "inline-only-secret")
        XCTAssertTrue(type.selectedItem === selected)
        XCTAssertEqual(alias.stringValue, "pending-host-draft")
        XCTAssertEqual(address.stringValue, "127.0.0.1")
        XCTAssertEqual(keyIDs(), before)
        try sql("DROP TRIGGER deny_inline_key_retry")
        button.performClick(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let after = keyIDs()
        XCTAssertEqual(after.subtracting(before).count, 1)
        XCTAssertEqual(pass.stringValue, "")
        let picker = try field("hf-key", in: host, as: NSPopUpButton.self)
        XCTAssertTrue(picker.title.contains(draftName))
        XCTAssertEqual(alias.stringValue, "pending-host-draft")
        button.performClick(nil)
        XCTAssertEqual(keyIDs(), after)
        for id in after.subtracting(before) { Vault.shared.delete(id) }
    }
}
