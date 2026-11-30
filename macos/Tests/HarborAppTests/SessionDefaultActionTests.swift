import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SessionDefaultActionTests: XCTestCase {
    private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    private func key(in window: NSWindow, code: UInt16 = 36, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: code))
    }
    private func mount(_ tab: TermTab) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = tab.view
        return window
    }
    func testEndedShareReturnRespectsFocusModifiersAndOverlays() throws {
        var tab: ShareTab?
        XCTAssertTrue(ShareService.shared.devLocalEndedPeer(reason: "locked") { tab = ShareTab(ctx: $0, title: "Ended fixture") })
        let viewer = try XCTUnwrap(tab), window = mount(viewer)
        defer { viewer.kill(); window.close() }
        let button = try XCTUnwrap(viewer.stateDefaultAction as? HBtn)
        var clicks = 0; button.onTap = { clicks += 1 }
        let field = NSTextField(string: "Editable draft")
        field.frame = NSRect(x: 20, y: 100, width: 240, height: 24)
        viewer.view.addSubview(field); window.makeFirstResponder(field)
        XCTAssertFalse(SessionStateAction.handle(try key(in: window), in: window, tab: viewer, overlaysOpen: false))
        field.removeFromSuperview(); window.makeFirstResponder(viewer.term)
        XCTAssertFalse(SessionStateAction.handle(try key(in: window, flags: .shift), in: window, tab: viewer, overlaysOpen: false))
        XCTAssertFalse(SessionStateAction.handle(try key(in: window, flags: .command), in: window, tab: viewer, overlaysOpen: false))
        XCTAssertFalse(SessionStateAction.handle(try key(in: window), in: window, tab: viewer, overlaysOpen: true))
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        window.beginSheet(sheet)
        XCTAssertFalse(SessionStateAction.handle(try key(in: window), in: window, tab: viewer, overlaysOpen: false))
        window.endSheet(sheet); sheet.orderOut(nil)
        let other = NSTextField(string: "Outside session"); window.contentView!.superview?.addSubview(other)
        window.makeFirstResponder(other)
        XCTAssertFalse(SessionStateAction.handle(try key(in: window), in: window, tab: viewer, overlaysOpen: false))
        other.removeFromSuperview(); window.makeFirstResponder(viewer.term)
        viewer.term?.setMarkedText("composition", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(viewer.term?.hasMarkedText() ?? false)
        XCTAssertFalse(SessionStateAction.handle(try key(in: window), in: window, tab: viewer, overlaysOpen: false))
        viewer.term?.unmarkText()
        XCTAssertEqual(clicks, 0)
        XCTAssertTrue(SessionStateAction.handle(try key(in: window), in: window, tab: viewer, overlaysOpen: false))
        XCTAssertTrue(SessionStateAction.handle(try key(in: window, code: 76), in: window, tab: viewer, overlaysOpen: false))
        XCTAssertEqual(clicks, 2)
    }
    func testDesktopReturnActivatesOnlyTheVisibleDisconnectedAction() throws {
        let tab = DesktopTab(hostId: UUID().uuidString, title: "Missing host fixture")
        let window = mount(tab)
        defer { tab.kill(); window.close() }
        XCTAssertNil(tab.stateDefaultAction)
        let label = try XCTUnwrap(views(tab.view).first { $0.accessibilityIdentifier() == "rd-disc" })
        let overlay = try XCTUnwrap(label.superview)
        overlay.isHidden = false; overlay.superview?.superview?.isHidden = false
        let canvas = try XCTUnwrap(views(tab.view).first { $0 is RdCanvasView })
        window.makeFirstResponder(canvas)
        let button = try XCTUnwrap(tab.stateDefaultAction as? HBtn)
        var clicks = 0; button.onTap = { clicks += 1 }
        XCTAssertTrue(SessionStateAction.handle(try key(in: window), in: window, tab: tab, overlaysOpen: false))
        button.isEnabled = false
        XCTAssertFalse(SessionStateAction.handle(try key(in: window), in: window, tab: tab, overlaysOpen: false))
        button.isEnabled = true; overlay.isHidden = true
        XCTAssertNil(tab.stateDefaultAction)
        XCTAssertFalse(SessionStateAction.handle(try key(in: window), in: window, tab: tab, overlaysOpen: false))
        XCTAssertEqual(clicks, 1)
    }
    func testLiveTerminalReturnHasNoStateAction() throws {
        let tab = TermTab.local(rows: 24, cols: 80), window = mount(tab)
        defer { tab.kill(); window.close() }
        window.makeFirstResponder(tab.term)
        XCTAssertNil(tab.stateDefaultAction)
        XCTAssertFalse(SessionStateAction.handle(try key(in: window), in: window, tab: tab, overlaysOpen: false))
    }
}
