import AppKit
import XCTest
@testable import Harbor

final class SidebarKeyboardTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func key(_ type: NSEvent.EventType, _ code: UInt16, in window: NSWindow,
                     modifiers: NSEvent.ModifierFlags = [], repeatKey: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: 0,
                         windowNumber: window.windowNumber, context: nil,
                         characters: code == 49 ? " " : "\r", charactersIgnoringModifiers: code == 49 ? " " : "\r",
                         isARepeat: repeatKey, keyCode: code)!
    }
    private func mountedSidebar() -> (SidebarView, NSWindow) {
        let sidebar = SidebarView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = sidebar
        window.makeKeyAndOrderFront(nil); sidebar.layoutSubtreeIfNeeded(); window.recalculateKeyViewLoop()
        return (sidebar, window)
    }

    func testTabTraversalReachesNavigationAndEnterUsesItsStableRouteOnce() throws {
        let (sidebar, window) = mountedSidebar(); defer { window.close() }
        let rows = descendants(sidebar).compactMap { $0 as? SideItem }
        let hosts = try XCTUnwrap(rows.first { $0.index == 0 })
        let keychain = try XCTUnwrap(rows.first { $0.index == 1 })
        XCTAssertTrue(rows.allSatisfy(\.acceptsFirstResponder))
        XCTAssertTrue(rows.allSatisfy(\.canBecomeKeyView))
        var calls: [Int] = []; sidebar.onSelect = { calls.append($0) }
        XCTAssertTrue(window.makeFirstResponder(hosts))
        // Sessions is deliberately second in the visual navigation order.
        window.selectNextKeyView(nil)
        let sessions = try XCTUnwrap(window.firstResponder as? SideItem)
        XCTAssertEqual(sessions.title, rows.first { $0.index == 9 }?.title)
        window.selectNextKeyView(nil); XCTAssertTrue(window.firstResponder === keychain)
        keychain.keyDown(with: key(.keyDown, 36, in: window))
        keychain.keyDown(with: key(.keyDown, 36, in: window, repeatKey: true))
        keychain.keyUp(with: key(.keyUp, 36, in: window))
        XCTAssertEqual(calls, [1]); XCTAssertTrue(keychain.isOn); XCTAssertFalse(hosts.isOn)
        XCTAssertTrue(keychain.accessibilityPerformPress()); XCTAssertEqual(calls, [1, 1])
    }

    func testSpaceWaitsForReleaseAndLosingFocusCancelsPendingActivation() throws {
        let (sidebar, window) = mountedSidebar(); defer { window.close() }
        let rows = descendants(sidebar).compactMap { $0 as? SideItem }
        let target = try XCTUnwrap(rows.first { $0.index == 1 })
        let other = try XCTUnwrap(rows.first { $0.index == 0 })
        var calls: [Int] = []; sidebar.onSelect = { calls.append($0) }
        window.makeFirstResponder(target)
        target.keyDown(with: key(.keyDown, 49, in: window)); XCTAssertTrue(calls.isEmpty)
        target.keyDown(with: key(.keyDown, 49, in: window, repeatKey: true))
        target.keyUp(with: key(.keyUp, 49, in: window)); XCTAssertEqual(calls, [1])
        target.keyUp(with: key(.keyUp, 49, in: window)); XCTAssertEqual(calls, [1])
        target.keyDown(with: key(.keyDown, 49, in: window)); window.makeFirstResponder(other)
        target.keyUp(with: key(.keyUp, 49, in: window)); XCTAssertEqual(calls, [1])
        window.makeFirstResponder(target)
        target.keyDown(with: key(.keyDown, 49, in: window, modifiers: .command))
        target.keyUp(with: key(.keyUp, 49, in: window)); XCTAssertEqual(calls, [1])
        target.keyDown(with: key(.keyDown, 76, in: window)); XCTAssertEqual(calls, [1, 1])
    }

    func testPendingSpaceIsCancelledByWindowDeactivationHidingAndDetaching() throws {
        let (sidebar, window) = mountedSidebar(); defer { window.close() }
        let target = try XCTUnwrap(descendants(sidebar).compactMap { $0 as? SideItem }.first { $0.index == 1 })
        var calls: [Int] = []; sidebar.onSelect = { calls.append($0) }
        window.makeFirstResponder(target)
        target.keyDown(with: key(.keyDown, 49, in: window))
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        target.keyUp(with: key(.keyUp, 49, in: window)); XCTAssertTrue(calls.isEmpty)
        target.keyDown(with: key(.keyDown, 49, in: window))
        target.isHidden = true; target.isHidden = false
        target.keyUp(with: key(.keyUp, 49, in: window)); XCTAssertTrue(calls.isEmpty)
        target.keyDown(with: key(.keyDown, 49, in: window)); target.removeFromSuperview()
        target.keyUp(with: key(.keyUp, 49, in: window)); XCTAssertTrue(calls.isEmpty)
    }
}
