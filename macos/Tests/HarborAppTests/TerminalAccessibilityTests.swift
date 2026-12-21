import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalAccessibilityTests: XCTestCase {
    private func feed(_ text: String, to vt: OpaquePointer) {
        text.withCString { hb_vt_feed(vt, $0, text.utf8.count) }
    }
    func testSoftWrapRetainsScreenRowOffsetsWithoutAnExtraNewline() throws {
        let vt = try XCTUnwrap(hb_vt_new(3, 8, 0))
        defer { hb_vt_free(vt) }
        feed("12345678ab\r\nend", to: vt)
        let screen = TerminalAccessibleScreen(vt: vt, visibleRows: 3, scrollOffset: 0)
        XCTAssertEqual(screen.text, "12345678ab\nend")
        XCTAssertEqual(screen.offset(row: 0, column: 8), 8)
        XCTAssertEqual(screen.position(at: 8)?.row, 1)
        XCTAssertEqual(screen.range(forLine: 1), NSRange(location: 8, length: 3))
    }
    func testTabSpanPreservesPrintedSpacesAndOverwrites() throws {
        let vt = try XCTUnwrap(hb_vt_new(2, 16, 0))
        defer { hb_vt_free(vt) }
        feed("a\tb\r\na       b", to: vt)
        let screen = TerminalAccessibleScreen(vt: vt, visibleRows: 2, scrollOffset: 0)
        XCTAssertEqual(screen.text, "a\tb\na       b")
        XCTAssertEqual(screen.position(at: 1)?.width, 7)
        XCTAssertEqual(screen.position(at: 2)?.column, 8)
        XCTAssertEqual(screen.offset(row: 0, column: 8), 2)
        feed("\u{1b}[1;5HX", to: vt)
        XCTAssertEqual(TerminalAccessibleScreen(vt: vt, visibleRows: 2, scrollOffset: 0).text,
                       "a   X   b\na       b")
    }
    private func window() -> NSWindow {
        _ = NSApplication.shared
        let result = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 800, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        result.isReleasedWhenClosed = false
        return result
    }
    func testRealVTUnicodeRangesAndConcealedOutput() throws {
        let vt = try XCTUnwrap(hb_vt_new(3, 30, 10))
        defer { hb_vt_free(vt) }
        feed("A\u{4e2d}e\u{301}🙂\u{1b}[8mhidden\u{1b}[0m Z\r\nsecond", to: vt)
        let screen = TerminalAccessibleScreen(vt: vt, visibleRows: 3, scrollOffset: 0)
        XCTAssertTrue(screen.text.hasPrefix("A\u{4e2d}e\u{301}🙂"))
        XCTAssertFalse(screen.text.contains("hidden"))
        XCTAssertTrue(screen.text.contains(" Z\nsecond"))
        let emoji = (screen.text as NSString).range(of: "🙂")
        XCTAssertEqual(emoji.length, 2)
        XCTAssertEqual(screen.substring(emoji), "🙂")
        XCTAssertEqual(screen.position(at: emoji.location)?.column, 4)
        XCTAssertEqual(screen.position(at: emoji.location + 1)?.column, 4)
        XCTAssertEqual(screen.position(at: emoji.location)?.width, 2)
        let second = (screen.text as NSString).range(of: "second")
        XCTAssertEqual(screen.line(for: second.location), 1)
        XCTAssertTrue(screen.substring(screen.range(forLine: 1))!.hasPrefix("second"))
        XCTAssertNil(screen.substring(NSRange(location: NSNotFound, length: 0)))
        XCTAssertNil(screen.substring(NSRange(location: 1, length: Int.max)))
        XCTAssertEqual(screen.line(for: -1), NSNotFound)
    }
    func testVisibleProjectionTracksScrollbackAndAlternateScreen() throws {
        let vt = try XCTUnwrap(hb_vt_new(3, 24, 20))
        defer { hb_vt_free(vt) }
        feed("history-one\r\nhistory-two\r\nvisible-three\r\nvisible-four", to: vt)
        let current = TerminalAccessibleScreen(vt: vt, visibleRows: 2, scrollOffset: 0)
        let scrolled = TerminalAccessibleScreen(vt: vt, visibleRows: 2, scrollOffset: 1)
        XCTAssertFalse(current.text.contains("history-one"))
        XCTAssertTrue(scrolled.text.hasPrefix("history-one"))
        XCTAssertEqual(scrolled.firstRow, -1)
        feed("\u{1b}[?1049h\u{1b}[2J\u{1b}[Halternate", to: vt)
        let alternate = TerminalAccessibleScreen(vt: vt, visibleRows: 3, scrollOffset: 0)
        XCTAssertTrue(alternate.text.hasPrefix("alternate"))
        XCTAssertFalse(alternate.text.contains("history-one"))
        feed("\u{1b}[?1049l", to: vt)
        XCTAssertTrue(TerminalAccessibleScreen(vt: vt, visibleRows: 3, scrollOffset: 0).text.contains("visible-four"))
    }
    func testCachedProjectionTracksOutputAndRetiredSources() throws {
        let vt = try XCTUnwrap(hb_vt_new(3, 30, 10))
        let terminal = TerminalView()
        terminal.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        terminal.extVt = vt
        feed("first", to: vt)
        for _ in 0..<20 { XCTAssertTrue((terminal.accessibilityValue() as? String)?.hasPrefix("first") == true) }
        feed("\r\nsecond\u{1b}[8msecret\u{1b}[0m", to: vt)
        let latest = try XCTUnwrap(terminal.accessibilityValue() as? String)
        XCTAssertTrue(latest.contains("second")); XCTAssertFalse(latest.contains("secret"))
        terminal.extVt = nil; hb_vt_free(vt)
        XCTAssertEqual(terminal.accessibilityValue() as? String, "")
        let replacement = try XCTUnwrap(hb_vt_new(3, 30, 10))
        defer { terminal.extVt = nil; hb_vt_free(replacement) }
        feed("replacement", to: replacement); terminal.extVt = replacement
        XCTAssertTrue((terminal.accessibilityValue() as? String)?.hasPrefix("replacement") == true)
    }

    func testTerminalExposesLiveAXTextAndRangeFramesWithoutAnEditableDocument() throws {
        let vt = try XCTUnwrap(hb_vt_new(3, 30, 0))
        defer { hb_vt_free(vt) }
        let window = window(), terminal = TerminalView()
        defer { terminal.extVt = nil; window.close() }
        terminal.frame = NSRect(x: 10, y: 10, width: 600, height: 200)
        terminal.extVt = vt
        window.contentView!.addSubview(terminal)
        feed("screen🙂\r\nnext", to: vt)
        XCTAssertEqual(terminal.accessibilityRole(), .textArea)
        XCTAssertFalse(terminal.accessibilityLabel()!.isEmpty)
        let contents = try XCTUnwrap(terminal.accessibilityValue() as? String)
        XCTAssertTrue(contents.contains("screen🙂"))
        XCTAssertEqual(terminal.accessibilityNumberOfCharacters(), contents.utf16.count)
        let emoji = (contents as NSString).range(of: "🙂")
        let frame = terminal.accessibilityFrame(for: emoji)
        XCTAssertGreaterThan(frame.width, terminal.cellSizePx().width)
        XCTAssertGreaterThan(frame.height, 0)
        let range = terminal.accessibilityRange(for: NSPoint(x: frame.midX, y: frame.midY))
        XCTAssertEqual(terminal.accessibilityString(for: range), "🙂")
        XCTAssertFalse(terminal.isAccessibilitySelectorAllowed(#selector(terminal.setAccessibilityValue(_:))))
        XCTAssertFalse(terminal.isAccessibilitySelectorAllowed(#selector(terminal.setAccessibilitySelectedText(_:))))
        terminal.setAccessibilitySelectedTextRange(emoji)
        XCTAssertEqual(terminal.accessibilitySelectedText(), "🙂")
        XCTAssertEqual(terminal.accessibilityValue() as? String, contents)
        let readOnlyHelp = try XCTUnwrap(terminal.accessibilityHelp())
        XCTAssertFalse(readOnlyHelp.isEmpty)
        terminal.extWritable = true
        XCTAssertNotEqual(terminal.accessibilityHelp(), readOnlyHelp)
        feed("\r\nupdated", to: vt)
        XCTAssertTrue((terminal.accessibilityValue() as? String)?.contains("updated") == true)
        terminal.setAccessibilityFocused(true)
        XCTAssertTrue(window.firstResponder === terminal)
        XCTAssertTrue(terminal.isAccessibilityFocused())
    }
    func testOutputClickRestoresFocusFromFieldEditorAndFirstKeyReachesRealPTY() throws {
        let window = window(), terminal = TerminalView(), field = NSTextField(string: "find fixture")
        defer { window.close() }
        terminal.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        field.frame = NSRect(x: 0, y: 320, width: 300, height: 24)
        window.contentView!.addSubview(terminal); window.contentView!.addSubview(field)
        let session = Session(shell: "/bin/cat", rows: 10, cols: 60, scrollback: 20)
        terminal.session = session
        defer { session.onEvent = nil; terminal.session = nil; session.close() }
        window.makeFirstResponder(field)
        XCTAssertTrue(window.firstResponder is NSTextView)
        var focusRequests = 0
        terminal.onFocusRequest = { focusRequests += 1 }
        let point = terminal.convert(NSPoint(x: 50, y: 50), to: nil)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
        terminal.mouseDown(with: click)
        XCTAssertTrue(window.firstResponder === terminal)
        XCTAssertEqual(focusRequests, 1)
        let output = expectation(description: "first key echoed by real PTY")
        var received = false
        session.onEvent = { event in
            if event.type == HB_SESS_EV_OUTPUT, !received,
               (terminal.accessibilityValue() as? String)?.contains("x") == true {
                received = true; output.fulfill()
            }
        }
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "x",
            charactersIgnoringModifiers: "x", isARepeat: false, keyCode: 7))
        window.firstResponder?.keyDown(with: key)
        wait(for: [output], timeout: 5)
        XCTAssertEqual(field.stringValue, "find fixture")
    }
}
