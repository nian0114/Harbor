import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class AppearanceSettingsStateTests: XCTestCase {
    private var saved: OpaquePointer?
    override func setUpWithError() throws {
        _ = NSApplication.shared
        XCTAssertEqual(hb_vault_settings(Vault.shared.vault, &saved), HB_OK)
    }
    override func tearDown() {
        if let saved { _ = hb_vault_put(Vault.shared.vault, saved); hb_obj_free(saved) }
    }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func control<T: NSView>(_ id: String, in root: NSView, as type: T.Type) throws -> T {
        try XCTUnwrap(descendants(root).first { $0.accessibilityIdentifier() == id } as? T)
    }
    func testNumericPreferencesApplyOnEndEditingAndInvalidValuesKeepTheLastSavedValue() throws {
        let page = AppearancePanel()
        for (id, key, valid, invalid) in [("appearance-sftp-concurrency", "sftp_concurrency", "8", ["9", "0", "abc"]),
                                         ("appearance-scrollback", "scrollback", "0", ["-1", "abc", "99999999999999999999999"])] {
            let input = try control(id, in: page, as: NSTextField.self)
            func finish(_ text: String) {
                input.stringValue = text
                input.delegate?.controlTextDidEndEditing?(Notification(name: NSControl.textDidEndEditingNotification, object: input))
            }
            finish(valid); XCTAssertEqual(Vault.shared.setting(key), valid)
            let error = try control(id+"-error", in: page, as: NSTextField.self)
            XCTAssertTrue(error.isHidden)
            for text in invalid {
                finish(text); XCTAssertEqual(Vault.shared.setting(key), valid)
                XCTAssertEqual(input.stringValue, valid); XCTAssertFalse(error.isHidden)
            }
            finish(valid); XCTAssertTrue(error.isHidden)
        }
    }
    func testRestyledPopupsAndSwitchesStillWriteTheirOriginalPreferences() throws {
        let page = AppearancePanel()
        for (id, key, index, value) in [("appearance-font-family", "font_family", 4, "Monaco"),
                                        ("appearance-cursor-style", "cursor_style", 2, "2")] {
            let popup = try control(id, in: page, as: NSPopUpButton.self)
            popup.selectItem(at: index); popup.sendAction(popup.action, to: popup.target)
            XCTAssertEqual(Vault.shared.setting(key), value)
        }
        let meta = try control("appearance-option-meta", in: page, as: VSwitch.self)
        let before = meta.isOn; XCTAssertTrue(meta.accessibilityPerformPress())
        XCTAssertEqual(Vault.shared.setting("option_meta"), before ? "0" : "1")
        let drop = try control("appearance-ssh-drop-mode",in:page,as:NSPopUpButton.self)
        drop.selectItem(at:1); drop.sendAction(drop.action,to:drop.target)
        XCTAssertEqual(Vault.shared.setting("ssh_drop_mode"),"upload")
        let auto = try control("appearance-ssh-drop-insert-paths",in:page,as:VSwitch.self)
        let wasAutomatic = auto.isOn; XCTAssertTrue(auto.accessibilityPerformPress())
        XCTAssertEqual(Vault.shared.setting("ssh_drop_insert_paths"),wasAutomatic ? "0" : "1")
        let exit = try control("appearance-session-exit-policy",in:page,as:NSPopUpButton.self)
        for (index,value) in ["ask","restore","clean"].enumerated() {
            exit.selectItem(at:index); exit.sendAction(exit.action,to:exit.target)
            XCTAssertEqual(Vault.shared.setting("session_exit_policy"),value)
        }
    }
    func testSystemFontSelectionPersistsItsIdentifierAndUpdatesTheUnicodePreview() throws {
        Vault.shared.setSetting("font_family","Menlo")
        let page = AppearancePanel()
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;window.contentView = page;defer { window.close() }
        for _ in 0..<5 { page.layoutSubtreeIfNeeded() }
        let fonts = try control("appearance-font-family",in:page,as:NSPopUpButton.self)
        XCTAssertEqual(fonts.titleOfSelectedItem,"Menlo","Opening settings must preserve the user's explicit font")
        XCTAssertEqual(fonts.item(at:0)?.representedObject as? String,"system")
        var changes = 0;page.onChange = { changes += 1 }
        fonts.selectItem(at:0);fonts.sendAction(fonts.action,to:fonts.target)
        XCTAssertEqual(Vault.shared.setting("font_family"),"system")
        let preview = try XCTUnwrap(descendants(page).compactMap { $0 as? TerminalView }.first)
        XCTAssertEqual(preview.fontName,"system")
        let populated = expectation(for: NSPredicate { _, _ in
            (preview.accessibilityValue() as? String)?.contains("\u{4e2d}\u{6587}") == true
        }, evaluatedWith: preview)
        wait(for: [populated], timeout: 2)
        XCTAssertTrue((preview.accessibilityValue() as? String)?.contains("\u{4e2d}\u{6587}")==true)
        XCTAssertEqual(changes,1)
        let reopened = AppearancePanel()
        XCTAssertEqual(try control("appearance-font-family",in:reopened,as:NSPopUpButton.self).selectedItem?.representedObject as? String,"system")
    }
    func testNumbersCommitFromTheRealFieldEditorOnReturnAndFocusLoss() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.makeKeyAndOrderFront(nil); defer { window.close() }
        let page = AppearancePanel(); window.contentView = page
        let input = try control("appearance-sftp-concurrency", in: page, as: NSTextField.self)
        func edit(_ value: String) throws {
            window.makeFirstResponder(input)
            let editor = try XCTUnwrap(input.currentEditor() as? NSTextView)
            editor.insertText(value, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        }
        try edit("7")
        try XCTUnwrap(input.currentEditor() as? NSTextView).keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
        XCTAssertEqual(Vault.shared.setting("sftp_concurrency"), "7")
        try edit("9")
        try XCTUnwrap(input.currentEditor() as? NSTextView).keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
        XCTAssertEqual(Vault.shared.setting("sftp_concurrency"), "7")
        XCTAssertFalse(try control("appearance-sftp-concurrency-error", in: page, as: NSTextField.self).isHidden)
        try edit("6"); window.makeFirstResponder(nil)
        XCTAssertEqual(Vault.shared.setting("sftp_concurrency"), "6")
    }
}
