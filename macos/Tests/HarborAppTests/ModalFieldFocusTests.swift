import AppKit
import XCTest
@testable import Harbor

final class ModalFieldFocusTests: XCTestCase {
    private final class Delegate: NSObject, NSTextFieldDelegate {}
    func testFocusTracksTheControlBehindTheSharedFieldEditorWithoutReplacingDelegates() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let first = ModalFieldBox(frame: NSRect(x: 10, y: 20, width: 200, height: 36))
        let second = ModalFieldBox(frame: NSRect(x: 10, y: 80, width: 200, height: 36))
        let a = NSTextField(string: "keep first value"), b = NSSecureTextField(string: "keep second value")
        a.frame = NSRect(x: 12, y: 9, width: 176, height: 18)
        b.frame = a.frame
        let delegate = Delegate()
        a.delegate = delegate
        first.addSubview(a); second.addSubview(b)
        window.contentView!.addSubview(first); window.contentView!.addSubview(second)
        window.makeFirstResponder(a)
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        XCTAssertTrue(first.isInputFocused); XCTAssertFalse(second.isInputFocused)
        window.makeFirstResponder(b)
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        XCTAssertFalse(first.isInputFocused); XCTAssertTrue(second.isInputFocused)
        // A late end-editing notification must not extinguish the actual
        // owner's outline. Its shared editor can already belong to this field.
        NotificationCenter.default.post(name: NSControl.textDidEndEditingNotification, object: b)
        XCTAssertTrue(second.isInputFocused)
        window.makeFirstResponder(a)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertTrue(first.isInputFocused); XCTAssertFalse(second.isInputFocused)
        XCTAssertEqual(a.stringValue, "keep first value")
        XCTAssertEqual(b.stringValue, "keep second value")
        XCTAssertTrue(a.delegate === delegate)
        second.removeFromSuperview()
        XCTAssertFalse(second.isInputFocused)
    }
}
