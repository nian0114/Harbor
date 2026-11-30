import AppKit
import XCTest
@testable import Harbor

final class TabStripControlsTests: XCTestCase {
    func testPlusKeepsItsMeasuredTargetAndNativeMenuAction() {
        let strip = TabStrip(frame: NSRect(x: 0,y: 0,width: 500,height: 52))
        strip.layoutSubtreeIfNeeded()
        var called = 0; strip.onNew = { called += 1 }
        let plus = strip.newButton
        XCTAssertEqual(plus.title,"+"); XCTAssertEqual(plus.font?.pointSize,19)
        XCTAssertEqual(plus.frame.size,NSSize(width: 30,height: 30))
        XCTAssertFalse(plus.accessibilityLabel()?.isEmpty ?? true)
        XCTAssertFalse(plus.toolTip?.isEmpty ?? true)
        plus.performClick(nil); XCTAssertEqual(called,1)
    }
    func testCloseHitAreaMatchesItsArtInsteadOfTheEntireTrailingPadding() throws {
        let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 600,height: 52),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let strip = TabStrip(frame: NSRect(x: 0,y: 0,width: 600,height: 52))
        window.contentView = strip
        let tab = TermTab(title: "Target",view: NSView())
        strip.tabs = [tab]; strip.layoutSubtreeIfNeeded()
        let state = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(strip.devState.utf8)) as? [String:Any])
        let tabs = try XCTUnwrap(state["tabs"] as? [[String:Any]])
        let rect = NSRectFromString(try XCTUnwrap(tabs[0]["rect"] as? String))
        var selected = 0, closed = 0
        strip.onSelect = { _ in selected += 1 }; strip.onClose = { _ in closed += 1 }
        func click(_ local: NSPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                location: strip.convert(local,to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            strip.mouseDown(with: event); strip.mouseUp(with: event)
        }
        try click(NSPoint(x: rect.maxX-3,y: rect.midY))
        XCTAssertEqual(selected, 1); XCTAssertEqual(closed, 0)
        try click(NSPoint(x: rect.maxX-29,y: rect.midY))
        XCTAssertEqual(closed, 1)
        try click(NSPoint(x: rect.maxX-21,y: rect.minY+2))
        XCTAssertEqual(selected, 2); XCTAssertEqual(closed, 1)
    }
    func testTitleChangesRefreshOverflowAndKeepNewControlInsideTheStrip() throws {
        let strip = TabStrip(frame: NSRect(x: 0, y: 0, width: 600, height: 52))
        strip.displayMode = .never
        let pins = ["Vault", "SFTP"].map { title -> TermTab in
            let tab = TermTab(title: title, view: NSView()); tab.closable = false; return tab
        }
        let sessions = (0..<4).map { _ in TermTab(title: "Tab", view: NSView()) }
        strip.tabs = pins + sessions
        strip.selected = 5
        strip.layoutSubtreeIfNeeded()
        let overflow = try XCTUnwrap(strip.subviews.first { $0.accessibilityIdentifier() == "tab-overflow" })
        XCTAssertTrue(overflow.isHidden)
        sessions[3].onChange = { [weak strip] in strip?.reloadMetadata() }
        sessions[3].title = String(repeating: "long-session-title-", count: 20)
        strip.layoutSubtreeIfNeeded()
        XCTAssertFalse(overflow.isHidden)
        XCTAssertGreaterThanOrEqual(strip.newButton.frame.minX, 0)
        XCTAssertLessThanOrEqual(strip.newButton.frame.maxX, strip.bounds.width)
        let state = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(strip.devState.utf8)) as? [String: Any])
        let tabs = try XCTUnwrap(state["tabs"] as? [[String: Any]])
        XCTAssertEqual(tabs.last?["visible"] as? Bool, true)
        sessions[3].onChange = nil
    }
    func testReplacingEmptyTabKeepsItsCellButRefreshesTheDisplayedModel() throws {
        let strip = TabStrip(frame:NSRect(x:0,y:0,width:600,height:52))
        let empty = NewTab(); strip.tabs = [empty]; strip.layoutSubtreeIfNeeded()
        func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
        let id = "tab-"+empty.id.uuidString
        let original = try XCTUnwrap(descendants(strip).first { $0.accessibilityIdentifier() == id })
        let replacement = WsTab(leaf:TermTab(title:"Replaced local session",view:NSView()))
        replacement.adoptEmptyTabIdentity(empty.id)
        strip.tabs = [replacement]; strip.layoutSubtreeIfNeeded()
        let current = try XCTUnwrap(descendants(strip).first { $0.accessibilityIdentifier() == id })
        XCTAssertTrue(current === original)
        XCTAssertEqual(current.accessibilityLabel(),"Replaced local session")
    }

}
