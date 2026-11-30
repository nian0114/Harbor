import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceTabActionsTests: XCTestCase {
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func mount(_ view:NSView) -> NSWindow {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = view; view.layoutSubtreeIfNeeded(); return window
    }
    private func event(_ window:NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0)!
    }
    func testOnlyTheHoveredPaneOrItsKeyboardFocusedButtonsExposeActions() throws {
        let tab = WsTab(leaves:[TermTab(title:"left",view:NSView()),TermTab(title:"right",view:NSView())])
        let window = mount(tab.view); defer { window.close() }
        let panes = descendants(tab.view).compactMap { $0 as? WorkspacePaneView }.sorted { $0.convert(.zero,to:tab.view).x < $1.convert(.zero,to:tab.view).x }
        XCTAssertEqual(panes.count,2)
        let left = try XCTUnwrap(panes[0].actionGroup),right = try XCTUnwrap(panes[1].actionGroup)
        XCTAssertEqual(left.alphaValue,0); XCTAssertEqual(right.alphaValue,0)
        panes[0].mouseEntered(with:event(window)); XCTAssertEqual(left.alphaValue,1); XCTAssertEqual(right.alphaValue,0)
        panes[0].mouseExited(with:event(window)); XCTAssertEqual(left.alphaValue,0)
        let watch = try XCTUnwrap(descendants(right).first { $0.accessibilityIdentifier() == "pane-watch" })
        XCTAssertTrue(window.makeFirstResponder(watch)); window.update()
        NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
        XCTAssertEqual(right.alphaValue,1); XCTAssertEqual(left.alphaValue,0)
        XCTAssertFalse(descendants(tab.view).contains { ["pane-close","ws-watch","ws-broadcast","ws-find"].contains($0.accessibilityIdentifier()) })
    }
    func testActiveSingleTabControlsRevealOnKeyboardFocusAndRemainAbsentForWorkspaces() throws {
        let session = Session(shell:"/bin/sh",rows:24,cols:80,scrollback:100); defer { session.close() }
        let leaf = TermTab(title:"local",view:NSView()); leaf.session = session
        let tab = WsTab(leaf:leaf)
        let strip = TabStrip(); strip.tabs = [tab]
        let window = mount(strip); defer { window.close() }; strip.layoutSubtreeIfNeeded()
        let watch = try XCTUnwrap(descendants(strip).first { $0.accessibilityIdentifier() == "tab-watch-"+tab.id.uuidString } as? NSButton)
        XCTAssertEqual(watch.alphaValue,0)
        let cell = try XCTUnwrap(descendants(strip).first { $0.accessibilityIdentifier() == "tab-"+tab.id.uuidString })
        XCTAssertTrue(window.makeFirstResponder(cell))
        NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
        XCTAssertEqual(watch.alphaValue,1)
        tab.ws.addPane(TermTab(title:"second",view:NSView())); strip.reloadMetadata(); strip.layoutSubtreeIfNeeded()
        XCTAssertFalse(descendants(strip).contains { $0.accessibilityIdentifier() == "tab-watch-"+tab.id.uuidString })
    }
    func testReducedMotionSuppressesPaneEntranceAndFocusPulse() {
        let previous = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        defer { ViewEntrance.devReduceMotion = previous }
        let tab = WsTab(leaves:[TermTab(title:"left",view:NSView()),TermTab(title:"right",view:NSView())])
        let window = mount(tab.view); window.orderFrontRegardless(); defer { window.close() }
        tab.ws.startPaneEntrance()
        for pane in descendants(tab.view).compactMap({ $0 as? WorkspacePaneView }) {
            pane.pulseFocus()
            XCTAssertNil(pane.layer?.animation(forKey:"harbor-entrance"))
            XCTAssertTrue(pane.layer?.sublayers?.allSatisfy { $0.animation(forKey:"harbor-focus") == nil } ?? true)
        }
    }
}
