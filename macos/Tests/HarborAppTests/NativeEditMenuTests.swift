import AppKit
import XCTest
@testable import Harbor

final class NativeEditMenuTests: XCTestCase {
    func testNewWindowHasTheNativeCommandNMenuRoute() throws {
        _ = NSApplication.shared
        let previous = NSApp.mainMenu; defer { NSApp.mainMenu = previous }
        let app = App(); app.buildMenus()
        let item = try XCTUnwrap(menuItem("new-window",in:try XCTUnwrap(NSApp.mainMenu)))
        XCTAssertEqual(item.keyEquivalent,"n")
        XCTAssertEqual(item.keyEquivalentModifierMask,.command)
        XCTAssertEqual(item.action,#selector(App.newWindow))
        XCTAssertNil(item.target) // Native responder-chain routing reaches the app delegate.
        XCTAssertTrue(app.responds(to:item.action))
    }
    private final class ClipboardEditor: NSTextView {
        var copies = 0, pastes = 0
        override func copy(_ sender: Any?) { copies += 1 }
        override func paste(_ sender: Any?) { pastes += 1 }
    }

    private func menuItem(_ id: String, in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.identifier?.rawValue == id { return item }
            if let submenu = item.submenu, let found = menuItem(id, in: submenu) { return found }
        }
        return nil
    }

    func testCopyAndPasteMenuActionsReachTheNativeEditor() throws {
        _ = NSApplication.shared
        let previous = NSApp.mainMenu
        defer { NSApp.mainMenu = previous }
        let app = App(); app.buildMenus()
        let menu = try XCTUnwrap(NSApp.mainMenu)
        let window = ModalWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let editor = ClipboardEditor(frame: window.contentView!.bounds)
        editor.string = "retained native draft"
        window.contentView = editor
        XCTAssertTrue(window.makeFirstResponder(editor))
        editor.setSelectedRange(NSRange(location: 0, length: 8))
        for (id, key) in [("copy", "c"), ("paste", "v")] {
            let item = try XCTUnwrap(menuItem(id, in: menu))
            XCTAssertNil(item.target)
            XCTAssertEqual(item.keyEquivalent, key)
            XCTAssertEqual(item.keyEquivalentModifierMask, .command)
            XCTAssertTrue(try XCTUnwrap(window.firstResponder).tryToPerform(
                try XCTUnwrap(item.action), with: item))
        }
        XCTAssertEqual(editor.copies, 1); XCTAssertEqual(editor.pastes, 1)
        XCTAssertEqual(editor.string, "retained native draft")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 8))
    }

    func testUndoAndRedoMenuActionsRestoreTheProductionCommandEditor() throws {
        _ = NSApplication.shared
        let previous = NSApp.mainMenu
        defer { NSApp.mainMenu = previous }
        let app = App(); app.buildMenus()
        let menu = try XCTUnwrap(NSApp.mainMenu)
        let scroll = SnippetBodyEditor()
        let editor = scroll.editor
        let window = ModalWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = scroll
        XCTAssertTrue(window.makeFirstResponder(editor))
        let draft = "  echo \u{4e2d}\u{6587}\n\tsecond\n"
        editor.string = draft
        editor.undoManager?.removeAllActions()
        editor.insertText("changed", replacementRange: NSRange(location: 2, length: 4))
        let changed = editor.string
        XCTAssertNotEqual(changed, draft)
        for (id, flags, expected) in [("undo", NSEvent.ModifierFlags.command, draft),
                                     ("redo", [.command, .shift], changed)] {
            let item = try XCTUnwrap(menuItem(id, in: menu))
            XCTAssertNil(item.target)
            XCTAssertEqual(item.keyEquivalent, "z")
            XCTAssertEqual(item.keyEquivalentModifierMask, flags)
            XCTAssertTrue(try XCTUnwrap(window.firstResponder).tryToPerform(
                try XCTUnwrap(item.action), with: item))
            XCTAssertEqual(editor.string, expected)
        }
    }
}
