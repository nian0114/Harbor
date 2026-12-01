import AppKit
import XCTest
@testable import Harbor

final class SwitchInteractionTests: XCTestCase {
    private final class Receiver: NSObject {
        var count = 0
        @objc func changed(_ sender: Any?) { count += 1 }
    }
    private func key() -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, characters: " ",
            charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
    }
    private func mouse() -> NSEvent {
        NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    func testDisabledSwitchRejectsMouseKeyboardAndAccessibility() {
        let control = VSwitch(frame: .zero), receiver = Receiver()
        control.target = receiver; control.action = #selector(Receiver.changed(_:))
        control.isEnabled = false
        XCTAssertFalse(control.acceptsFirstResponder)
        control.mouseDown(with: mouse()); control.mouseUp(with: mouse())
        control.keyDown(with: key())
        XCTAssertFalse(control.accessibilityPerformPress())
        XCTAssertFalse(control.isOn)
        XCTAssertEqual(receiver.count, 0)
    }
    func testEnabledSwitchAcceptsKeyboardAndAccessibility() {
        _ = NSApplication.shared
        let control = VSwitch(frame: .zero), receiver = Receiver()
        control.target = receiver; control.action = #selector(Receiver.changed(_:))
        XCTAssertTrue(control.acceptsFirstResponder)
        control.keyDown(with: key())
        XCTAssertTrue(control.isOn)
        XCTAssertEqual(receiver.count, 1)
        XCTAssertTrue(control.accessibilityPerformPress())
        XCTAssertFalse(control.isOn)
        XCTAssertEqual(receiver.count, 2)
    }
    func testRestoringPersistedValueDoesNotResubmitTheChange() {
        _ = NSApplication.shared
        let control = VSwitch(frame: .zero), receiver = Receiver()
        control.target = receiver; control.action = #selector(Receiver.changed(_:))
        control.mouseDown(with: mouse()); control.mouseUp(with: mouse())
        XCTAssertEqual(receiver.count, 1)
        control.setOn(false)
        XCTAssertFalse(control.isOn)
        XCTAssertEqual(receiver.count, 1)
    }
}
