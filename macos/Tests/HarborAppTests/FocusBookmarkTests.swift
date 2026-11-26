import AppKit
import XCTest
@testable import Harbor

final class FocusBookmarkTests: XCTestCase {
    private final class InputView: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private func window() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    func testRestoresTheControlBehindTheSharedFieldEditor() throws {
        let window = window()
        let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
        window.contentView!.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        let bookmark = FocusBookmark(window: window)
        XCTAssertTrue(bookmark.belongs(to: field))
        window.makeFirstResponder(nil)
        XCTAssertTrue(bookmark.restore(in: window))
        XCTAssertTrue(window.firstResponder === field.currentEditor())
        window.close()
    }

    func testRestoresUTF16SelectionAfterAnotherFieldUsesTheSharedEditor() throws {
        let window = window()
        let original = NSTextField(string: "a🙂bcd"), overlay = NSTextField(string: "other input")
        original.frame = NSRect(x: 0, y: 0, width: 200, height: 24)
        overlay.frame = NSRect(x: 0, y: 30, width: 200, height: 24)
        window.contentView!.addSubview(original); window.contentView!.addSubview(overlay)
        window.makeFirstResponder(original)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.setSelectedRange(NSRange(location: 1, length: 2))
        let bookmark = FocusBookmark(window: window)
        window.makeFirstResponder(overlay)
        (window.firstResponder as? NSTextView)?.selectAll(nil)
        XCTAssertTrue(bookmark.restore(in: window))
        XCTAssertEqual((window.firstResponder as? NSTextView)?.selectedRange(), NSRange(location: 1, length: 2))
        window.close()
    }

    func testSavedSelectionIsClampedIfTheOriginalValueShortens() throws {
        let window = window()
        let field = NSTextField(string: "abcdef")
        field.frame = NSRect(x: 0, y: 0, width: 200, height: 24)
        window.contentView!.addSubview(field)
        window.makeFirstResponder(field)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.setSelectedRange(NSRange(location: 4, length: 2))
        let bookmark = FocusBookmark(window: window)
        window.makeFirstResponder(nil)
        field.stringValue = "a"
        XCTAssertTrue(bookmark.restore(in: window))
        XCTAssertEqual((window.firstResponder as? NSTextView)?.selectedRange(), NSRange(location: 1, length: 0))
        window.close()
    }

    func testDetachedHiddenAndMovedControlsCannotStealFocus() {
        let window = window(), other = self.window()
        let parent = NSView(), input = InputView()
        window.contentView!.addSubview(parent); parent.addSubview(input)
        window.makeFirstResponder(input)
        let bookmark = FocusBookmark(window: window)
        parent.isHidden = true
        XCTAssertFalse(bookmark.restore(in: window))
        parent.isHidden = false
        input.removeFromSuperview()
        XCTAssertFalse(bookmark.restore(in: window))
        other.contentView!.addSubview(input)
        XCTAssertFalse(bookmark.restore(in: window))
        XCTAssertFalse(bookmark.restore(in: other))
        window.close(); other.close()
    }

    func testTabScopePreventsRestoringAnotherPagesControl() {
        let window = window(), first = NSView(), second = NSView(), input = InputView()
        window.contentView!.addSubview(first); window.contentView!.addSubview(second)
        first.addSubview(input); window.makeFirstResponder(input)
        let bookmark = FocusBookmark(window: window)
        XCTAssertFalse(bookmark.restore(in: window, within: second))
        XCTAssertTrue(bookmark.restore(in: window, within: first))
        window.close()
    }
}
