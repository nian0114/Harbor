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
        for (id, key, index, value) in [("appearance-font-family", "font_family", 1, "Monaco"),
                                        ("appearance-cursor-style", "cursor_style", 2, "2")] {
            let popup = try control(id, in: page, as: NSPopUpButton.self)
            popup.selectItem(at: index); popup.sendAction(popup.action, to: popup.target)
            XCTAssertEqual(Vault.shared.setting(key), value)
        }
        let meta = try control("appearance-option-meta", in: page, as: VSwitch.self)
        let before = meta.isOn; XCTAssertTrue(meta.accessibilityPerformPress())
        XCTAssertEqual(Vault.shared.setting("option_meta"), before ? "0" : "1")
        let tray = try control("appearance-close-to-tray", in: page, as: VSwitch.self)
        let previous = tray.isOn; XCTAssertTrue(tray.accessibilityPerformPress())
        XCTAssertEqual(Vault.shared.settingsBool("close_to_tray", true), !previous)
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
