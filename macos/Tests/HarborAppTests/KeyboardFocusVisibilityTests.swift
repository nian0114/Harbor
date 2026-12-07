import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class KeyboardFocusVisibilityTests: XCTestCase {
    override func setUp() { _ = NSApplication.shared }
    private func window() -> ModalWindow {
        let window = ModalWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 220),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 220))
        window.makeKeyAndOrderFront(nil)
        return window
    }
    private func tab(in window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
            isARepeat: false, keyCode: 48)!
    }
    private func click(in window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 390, y: 210), modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    func testAutomaticSidebarFocusHasNoRingButTabRestoresButtonFocusAndMouseClearsIt() throws {
        let window = window(); defer { window.close() }
        let row = SideItem(index: 0, icon: "grid", title: "Hosts"), button = HBtn("Save")
        row.isOn = true; row.frame = NSRect(x: 10, y: 140, width: 180, height: 38)
        button.frame = NSRect(x: 10, y: 40, width: 100, height: 34)
        window.contentView!.addSubview(row); window.contentView!.addSubview(button)
        var actions = 0; button.onTap = { actions += 1 }
        XCTAssertTrue(window.makeFirstResponder(row))
        XCTAssertEqual(row.focusRingType, .none); XCTAssertEqual(button.focusRingType, .none)
        window.sendEvent(tab(in: window))
        XCTAssertTrue(window.firstResponder === button)
        XCTAssertEqual(button.focusRingType, .exterior)
        XCTAssertTrue(row.isOn); XCTAssertEqual(actions, 0)
        window.sendEvent(click(in: window))
        XCTAssertEqual(button.focusRingType, .none); XCTAssertEqual(row.focusRingType, .none)
        XCTAssertEqual(actions, 0)
    }
    func testWindowModesStayIndependentAndExplicitlyRinglessControlsStayRingless() {
        let first = window(), second = window(); defer { first.close(); second.close() }
        let button = HBtn("First"), other = HBtn("Second"), ringless = FocusVisibleButton()
        ringless.focusRingType = .none
        first.contentView!.addSubview(button); first.contentView!.addSubview(ringless)
        second.contentView!.addSubview(other)
        KeyboardFocusVisibility.observe(tab(in: first), in: first)
        XCTAssertEqual(button.focusRingType, .exterior)
        XCTAssertEqual(other.focusRingType, .none); XCTAssertEqual(ringless.focusRingType, .none)
        KeyboardFocusVisibility.observe(click(in: first), in: first)
        XCTAssertEqual(button.focusRingType, .none)
    }
    func testSwitchHaloUsesKeyboardIntentWithoutChangingItsValue() throws {
        let window = window(); defer { window.close() }
        let control = VSwitch(frame: NSRect(x: 10, y: 20, width: 38, height: 22))
        window.contentView!.addSubview(control)
        let track = try XCTUnwrap(control.layer?.sublayers?.first { $0.name == "switch-track" })
        let halo = try XCTUnwrap(track.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        XCTAssertTrue(window.makeFirstResponder(control)); XCTAssertTrue(halo.isHidden)
        KeyboardFocusVisibility.observe(tab(in: window), in: window); XCTAssertFalse(halo.isHidden)
        KeyboardFocusVisibility.observe(click(in: window), in: window); XCTAssertTrue(halo.isHidden)
        XCTAssertFalse(control.isOn)
    }
    func testInputEditingHaloRemainsVisibleWithoutKeyboardNavigation() throws {
        let window = window(); defer { window.close() }
        let field = NSTextField(string: "editable")
        let input = formField(field); input.frame = NSRect(x: 10, y: 50, width: 240, height: 36)
        window.contentView!.addSubview(input); window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(window.makeFirstResponder(field)); input.viewWillDraw()
        XCTAssertFalse(KeyboardFocusVisibility.isVisible(in: window))
        XCTAssertTrue(input.isInputFocused); XCTAssertEqual(input.layer?.borderColor, Theme.blue.color.cgColor)
    }
}
