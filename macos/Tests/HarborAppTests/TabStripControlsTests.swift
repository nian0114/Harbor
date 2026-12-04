import AppKit
import XCTest
@testable import Harbor

final class TabStripControlsTests: XCTestCase {
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    func testHoverColorReversesWithoutMovingOrReplacingTheTab() throws {
        let reduced = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = reduced }
        let strip = TabStrip(frame:NSRect(x:0,y:0,width:600,height:52))
        let tabs = [TermTab(title:"First",view:NSView()),TermTab(title:"Second",view:NSView())]
        strip.tabs = tabs; strip.selected = 1
        let window = NSWindow(contentRect:strip.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = strip; window.orderFrontRegardless()
        defer { window.close() }; strip.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.34)) // Let the separate tab entrance settle.
        let cell = try XCTUnwrap(descendants(strip).compactMap { $0 as? TabCell }.first { $0.accessibilityIdentifier()=="tab-"+tabs[0].id.uuidString })
        let frame = cell.frame
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,
            windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        cell.mouseEntered(with:event)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        let alpha = cell.displayedColors[0].alphaComponent
        XCTAssertGreaterThan(alpha,0); XCTAssertLessThan(alpha,0.06)
        cell.mouseExited(with:event)
        XCTAssertEqual(cell.displayedColors[0].alphaComponent,alpha,accuracy:0.01)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.18))
        XCTAssertEqual(cell.displayedColors[0].alphaComponent,0)
        XCTAssertEqual(cell.frame,frame); XCTAssertEqual(strip.tabs.map(\.id),tabs.map(\.id))
    }
    func testFocusedTabAcceptsReturnKeypadEnterAndSpaceOnce() throws {
        let strip = TabStrip(frame:NSRect(x:0,y:0,width:600,height:52))
        let tabs = [TermTab(title:"First",view:NSView()),TermTab(title:"Second",view:NSView())]
        strip.tabs = tabs; strip.selected = 1
        let window = NSWindow(contentRect:strip.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = strip; defer { window.close() }
        strip.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(descendants(strip).first { $0.accessibilityIdentifier()=="tab-"+tabs[0].id.uuidString })
        XCTAssertTrue(window.makeFirstResponder(cell))
        var selected:[Int] = []; strip.onSelect = { selected.append($0) }
        for (code,chars) in [(UInt16(36),"\r"),(76,"\r"),(49," ")] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
                windowNumber:window.windowNumber,context:nil,characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:code))
            cell.keyDown(with:event)
        }
        XCTAssertEqual(selected,[0,0,0])
        XCTAssertEqual(strip.tabs.map(\.id),tabs.map(\.id))
        XCTAssertTrue(window.firstResponder === cell)
    }
    func testCollapsedSftpActionGetsItsOwnSpaceOnHoverAndKeyboardFocus() throws {
        let previous = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        defer { ViewEntrance.devReduceMotion = previous }
        let strip = TabStrip(frame:NSRect(x:0,y:0,width:900,height:52))
        let vault = TermTab(title:"Vault",view:NSView()); vault.closable = false
        let sftp = SFTPTab(), session = TermTab(title:"Session",view:NSView())
        strip.tabs = [vault,sftp,session]; strip.selected = 2; strip.displayMode = .always
        let window = NSWindow(contentRect:strip.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = strip; defer { window.close() }
        strip.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(descendants(strip).first { $0.accessibilityIdentifier()=="tab-"+sftp.id.uuidString })
        let next = try XCTUnwrap(descendants(strip).first { $0.accessibilityIdentifier()=="tab-"+session.id.uuidString })
        let action = try XCTUnwrap(descendants(cell).compactMap { $0 as? NSButton }.first { $0 !== cell })
        XCTAssertEqual(cell.frame.width,34)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:cell.convert(.zero,to:nil),modifierFlags:[],timestamp:0,
            windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        cell.mouseEntered(with:event); strip.layoutSubtreeIfNeeded(); cell.layoutSubtreeIfNeeded()
        XCTAssertEqual(cell.frame.width,62)
        XCTAssertFalse(action.isHidden); XCTAssertTrue(action.isEnabled)
        XCTAssertEqual(action.frame.size,NSSize(width:24,height:24))
        XCTAssertLessThanOrEqual(action.frame.maxX,cell.bounds.maxX-10)
        XCTAssertGreaterThanOrEqual(next.convert(.zero,to:strip).x,cell.convert(NSPoint(x:cell.bounds.maxX,y:0),to:strip).x+6)
        cell.mouseExited(with:event); strip.layoutSubtreeIfNeeded(); cell.layoutSubtreeIfNeeded()
        XCTAssertFalse(action.isEnabled); XCTAssertTrue(action.isHidden)
        XCTAssertEqual(cell.frame.width,34)
        XCTAssertTrue(window.makeFirstResponder(cell)); window.update()
        NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
        strip.layoutSubtreeIfNeeded(); cell.layoutSubtreeIfNeeded()
        XCTAssertEqual(cell.frame.width,62); XCTAssertTrue(action.isEnabled)
        XCTAssertTrue(window.makeFirstResponder(action))
        NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
        XCTAssertTrue(action.isEnabled)
    }
    func testFadingTabActionsStopReceivingClicksBeforeTheirFadeCompletes() throws {
        let strip = TabStrip(frame:NSRect(x:0,y:0,width:900,height:52))
        let sftp = SFTPTab(); strip.tabs = [sftp]
        let window = NSWindow(contentRect:strip.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = strip; window.orderFrontRegardless()
        defer { window.close() }
        strip.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(descendants(strip).first { $0.accessibilityIdentifier()=="tab-"+sftp.id.uuidString })
        let action = try XCTUnwrap(descendants(cell).compactMap { $0 as? NSButton }.first { $0 !== cell })
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,
            windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        cell.mouseEntered(with:event); cell.layoutSubtreeIfNeeded()
        cell.mouseExited(with:event)
        XCTAssertFalse(action.isEnabled)
        XCTAssertFalse(action.acceptsFirstResponder)
        XCTAssertNil(action.hitTest(NSPoint(x:action.frame.midX,y:action.frame.midY)))
        let fade = try XCTUnwrap(action.layer?.animation(forKey:"harbor-actions-opacity") as? CABasicAnimation)
        XCTAssertEqual(fade.duration,0.18)
        // A rapid re-entry must cancel the delayed hide from the preceding fade.
        cell.mouseEntered(with:event)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.22))
        XCTAssertFalse(action.isHidden); XCTAssertTrue(action.isEnabled)
    }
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
        window.alphaValue=0;window.orderBack(nil)
        let state = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(strip.devState.utf8)) as? [String:Any])
        let tabs = try XCTUnwrap(state["tabs"] as? [[String:Any]])
        let rect = NSRectFromString(try XCTUnwrap(tabs[0]["rect"] as? String))
        var selected = 0, closed = 0
        strip.onSelect = { _ in selected += 1 }; strip.onClose = { _ in closed += 1 }
        func click(_ local: NSPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                location: strip.convert(local,to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            strip.mouseDown(with: event)
            let release = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp,
                location: event.locationInWindow, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
            strip.mouseUp(with: release)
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
