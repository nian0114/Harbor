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
        XCTAssertTrue(right.isHidden)
        XCTAssertTrue(window.makeFirstResponder(right.superview))
        NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
        XCTAssertFalse(right.isHidden)
        XCTAssertTrue(window.makeFirstResponder(watch)); window.update()
        NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
        XCTAssertEqual(right.alphaValue,1); XCTAssertEqual(left.alphaValue,0)
        XCTAssertEqual(descendants(tab.view).filter { $0.accessibilityIdentifier() == "pane-close" }.count,2)
        XCTAssertFalse(descendants(tab.view).contains { ["ws-watch","ws-broadcast","ws-find"].contains($0.accessibilityIdentifier()) })
    }
    func testPaneActionsBlockInputDuringFadeAndRapidReentryCancelsDelayedHide() throws {
        let tab = WsTab(leaves:[TermTab(title:"left",view:NSView()),TermTab(title:"right",view:NSView())])
        let window = mount(tab.view); window.orderFrontRegardless(); defer { window.close() }
        let pane = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? WorkspacePaneView }.first)
        let group = try XCTUnwrap(pane.actionGroup)
        let watch = try XCTUnwrap(descendants(group).first { $0.accessibilityIdentifier() == "pane-watch" } as? NSButton)
        func waitForHide() {
            let deadline = Date(timeIntervalSinceNow:1)
            while !group.isHidden && Date() < deadline {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
            }
        }
        window.makeFirstResponder(nil); pane.mouseExited(with:event(window))
        waitForHide()
        XCTAssertFalse(watch.isEnabled); XCTAssertTrue(group.isHidden)
        pane.mouseEntered(with:event(window)); XCTAssertTrue(watch.isEnabled)
        pane.mouseExited(with:event(window)); XCTAssertFalse(watch.isEnabled)
        XCTAssertNil(group.hitTest(group.frame.origin))
        XCTAssertFalse(group.isHidden)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))
        pane.mouseEntered(with:event(window))
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.18))
        XCTAssertFalse(group.isHidden); XCTAssertTrue(watch.isEnabled)
        pane.mouseExited(with:event(window))
        waitForHide()
        XCTAssertTrue(group.isHidden); XCTAssertFalse(watch.isEnabled)
        XCTAssertTrue(window.makeFirstResponder(group.superview))
        NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
        XCTAssertFalse(group.isHidden); XCTAssertTrue(watch.isEnabled)
    }
    func testPaneFocusPulseIsRemovedWhenItsWindowDisappears() throws {
        let pane = WorkspacePaneView(frame:NSRect(x:0,y:0,width:300,height:200))
        let window = mount(pane); window.orderFrontRegardless(); defer { window.close() }
        pane.layoutSubtreeIfNeeded(); pane.pulseFocus()
        let pulse = try XCTUnwrap(pane.layer?.sublayers?.first { $0.animation(forKey:"harbor-focus") != nil })
        window.orderOut(nil)
        NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
        XCTAssertNil(pulse.animation(forKey:"harbor-focus"))
    }
    func testActiveSingleTabControlsRevealOnKeyboardFocusAndRemainAbsentForWorkspaces() throws {
        let session = Session(shell:"/bin/sh",rows:24,cols:80,scrollback:100); defer { session.close() }
        let leaf = TermTab(title:"local",view:NSView()); leaf.session = session
        let tab = WsTab(leaf:leaf)
        let strip = TabStrip(); strip.tabs = [tab]
        let window = mount(strip); defer { window.close() }; strip.layoutSubtreeIfNeeded()
        let share = try XCTUnwrap(descendants(strip).first { $0.accessibilityIdentifier() == "tab-share-"+tab.id.uuidString } as? NSButton)
        XCTAssertEqual(share.alphaValue,0)
        let cell = try XCTUnwrap(descendants(strip).first { $0.accessibilityIdentifier() == "tab-"+tab.id.uuidString })
        XCTAssertTrue(window.makeFirstResponder(cell))
        NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
        XCTAssertEqual(share.alphaValue,1)
        tab.ws.addPane(TermTab(title:"second",view:NSView())); strip.reloadMetadata(); strip.layoutSubtreeIfNeeded()
        XCTAssertFalse(descendants(strip).contains { $0.accessibilityIdentifier() == "tab-share-"+tab.id.uuidString })
    }
    func testActualSessionTabButtonsUseTheirOwnEaseTimingWithoutMovingHitRects() throws {
        let reduced = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = reduced; TactileFeedback.finishAll() }
        let session = Session(shell:"/bin/sh",rows:24,cols:80,scrollback:100)
        defer { session.close() }
        let leaf = TermTab(title:"timing fixture",view:NSView()); leaf.session = session
        let tab = WsTab(leaf:leaf), strip = TabStrip(); strip.tabs = [tab]
        let window = mount(strip); window.orderFrontRegardless(); defer { window.close() }
        strip.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(descendants(strip).first { $0.accessibilityIdentifier()=="tab-"+tab.id.uuidString })
        XCTAssertTrue(window.makeFirstResponder(cell))
        NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
        let share = try XCTUnwrap(descendants(strip).first { $0.accessibilityIdentifier()=="tab-share-"+tab.id.uuidString } as? NSButton)
        let feedback = try XCTUnwrap(TactileFeedback.forView(share)), original = share.frame
        for pressed in [true,false] {
            feedback.update(hovered:true,pressed:pressed)
            let animation = try XCTUnwrap(share.layer?.animation(forKey:"harbor-tactile-transform"))
            XCTAssertEqual(animation.duration,0.12)
            var first:[Float] = [0,0], second:[Float] = [0,0]
            animation.timingFunction?.getControlPoint(at:1,values:&first)
            animation.timingFunction?.getControlPoint(at:2,values:&second)
            XCTAssertEqual(first,[0.25,0.1]); XCTAssertEqual(second,[0.25,1])
            XCTAssertEqual(share.layer?.transform.m11 ?? 0,pressed ? 0.9 : 1,accuracy:0.0001)
            XCTAssertEqual(share.frame,original); XCTAssertTrue(share.isEnabled)
        }
        ViewEntrance.devReduceMotion = true
        feedback.update(hovered:true,pressed:true)
        XCTAssertNil(share.layer?.animation(forKey:"harbor-tactile-transform"))
        XCTAssertEqual(share.layer?.transform.m11 ?? 0,0.9,accuracy:0.0001)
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
