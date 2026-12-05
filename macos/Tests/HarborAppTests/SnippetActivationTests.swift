import AppKit
import XCTest
@testable import Harbor

final class SnippetActivationTests: XCTestCase {
    private func mouse(_ type: NSEvent.EventType, _ point: NSPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    private func key(_ type: NSEvent.EventType, _ code: UInt16, in window: NSWindow, repeat repeating: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: code == 49 ? " " : "\r",
            charactersIgnoringModifiers: code == 49 ? " " : "\r", isARepeat: repeating, keyCode: code))
    }
    private func fixture() -> (SnippetCard, NSWindow) {
        let card = SnippetCard(title: "Send fixture", body: "echo safe", scope: "Global")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 180),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = card
        return (card, window)
    }
    func testMousePressWaitsForReleaseAndDragOrOutsideReleaseCannotSend() throws {
        let (card, window) = fixture(); defer { window.close() }
        var sent = 0; card.onSend = { sent += 1 }
        let point = NSPoint(x: 20, y: 20)
        card.mouseDown(with: try mouse(.leftMouseDown, point, in: window)); XCTAssertEqual(sent, 0)
        card.mouseUp(with: try mouse(.leftMouseUp, point, in: window)); XCTAssertEqual(sent, 1)
        card.mouseUp(with: try mouse(.leftMouseUp, point, in: window)); XCTAssertEqual(sent, 1)
        card.mouseDown(with: try mouse(.leftMouseDown, point, in: window))
        card.mouseDragged(with: try mouse(.leftMouseDragged, NSPoint(x: 40, y: 20), in: window))
        card.mouseUp(with: try mouse(.leftMouseUp, point, in: window)); XCTAssertEqual(sent, 1)
        card.mouseDown(with: try mouse(.leftMouseDown, point, in: window))
        card.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: -20, y: -20), in: window)); XCTAssertEqual(sent, 1)
    }
    func testKeyboardActivationDoesNotRepeatAndCancelsWhenFocusChanges() throws {
        let (card, window) = fixture(); defer { window.close() }
        var sent = 0; card.onSend = { sent += 1 }; XCTAssertTrue(window.makeFirstResponder(card))
        card.keyDown(with: try key(.keyDown, 36, in: window)); XCTAssertEqual(sent, 1)
        card.keyDown(with: try key(.keyDown, 36, in: window, repeat: true)); XCTAssertEqual(sent, 1)
        card.keyDown(with: try key(.keyDown, 49, in: window)); XCTAssertEqual(sent, 1)
        card.keyUp(with: try key(.keyUp, 49, in: window)); XCTAssertEqual(sent, 2)
        card.keyDown(with: try key(.keyDown, 49, in: window)); window.makeFirstResponder(nil)
        card.keyUp(with: try key(.keyUp, 49, in: window)); XCTAssertEqual(sent, 2)
    }
    func testHidingOrReparentingCancelsPressAndActionsStayIndependent() throws {
        let (card, window) = fixture(); defer { window.close() }
        var sent = 0, edited = 0, deleted = 0
        card.onSend = { sent += 1 }; card.onEdit = { edited += 1 }; card.onDelete = { deleted += 1 }
        let point = NSPoint(x: 20, y: 20)
        card.mouseDown(with: try mouse(.leftMouseDown, point, in: window))
        card.isHidden = true; card.isHidden = false
        card.mouseUp(with: try mouse(.leftMouseUp, point, in: window)); XCTAssertEqual(sent, 0)
        card.editBtn.performClick(nil); card.delBtn.performClick(nil)
        XCTAssertEqual(edited, 1); XCTAssertEqual(deleted, 1); XCTAssertEqual(sent, 0)
        card.mouseDown(with: try mouse(.leftMouseDown, point, in: window)); window.contentView = NSView()
        card.mouseUp(with: try mouse(.leftMouseUp, point, in: window)); XCTAssertEqual(sent, 0)
        XCTAssertFalse(card.accessibilityPerformPress())
    }
}
