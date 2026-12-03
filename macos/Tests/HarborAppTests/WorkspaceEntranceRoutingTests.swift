import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceEntranceRoutingTests:AppControllerTestCase {
    private final class IdleLeaf:TermTab {
        var starts=0
        override func startSession() { starts += 1 }
    }
    private func mount(visible:Bool=true) -> MainWindow {
        let window=MainWindow();window.isReleasedWhenClosed=false
        window.setContentSize(NSSize(width:1400,height:900))
        if visible { window.alphaValue=0;window.orderBack(nil) }
        return window
    }
    private func leaves(_ count:Int) -> [IdleLeaf] {
        (0..<count).map { IdleLeaf(title:"fixture-\($0)",view:NSView()) }
    }
    func testProductionCreationScalesAboutTheSettledPaneCenter() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("System Reduce Motion disables entrance") }
        for count in [2,4] {
            let window=mount();defer { window.tabs.forEach { $0.kill() };window.close() }
            if count==2 { window.newTabPage() }
            let priorID=window.tabs[window.selTab].id,panes=leaves(count)
            window.openWorkspace(leaves:panes)
            let tab=try XCTUnwrap(window.tabs[window.selTab] as? WsTab)
            if count==2 { XCTAssertEqual(tab.id,priorID) }
            XCTAssertTrue(tab.ws.focusedLeaf === panes[0])
            for (index,leaf) in panes.enumerated() {
                let box=try XCTUnwrap(leaf.view.superview as? WorkspacePaneView),layer=try XCTUnwrap(box.layer)
                let outer=try XCTUnwrap(layer.animation(forKey:"harbor-entrance") as? CAAnimationGroup)
                let phase=index==0 ? outer : try XCTUnwrap(outer.animations?.first as? CAAnimationGroup)
                let movement=try XCTUnwrap(phase.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath=="transform" })
                let transform=try XCTUnwrap(movement.fromValue as? NSValue).caTransform3DValue
                // The presentation must keep the final center fixed except for
                // the CSS8pt downwards rise. This checks the actual create route,
                // not a component mounted and laid out before starting motion.
                let anchor=layer.anchorPoint,center=CGPoint(x:box.bounds.midX,y:box.bounds.midY)
                let shownX=(center.x-anchor.x*box.bounds.width)*transform.m11+transform.m41+anchor.x*box.bounds.width
                let shownY=(center.y-anchor.y*box.bounds.height)*transform.m22+transform.m42+anchor.y*box.bounds.height
                XCTAssertEqual(shownX,center.x,accuracy:0.000001)
                XCTAssertEqual(shownY,center.y+(box.isFlipped ? 8 : -8),accuracy:0.000001)
                XCTAssertEqual(transform.m11,0.995);XCTAssertEqual(transform.m22,0.995)
                XCTAssertEqual(phase.duration,0.38)
                XCTAssertEqual(phase.beginTime,Double(index)*0.07,accuracy:0.000001)
                XCTAssertEqual(leaf.starts,1);XCTAssertNil(leaf.session)
            }
        }
    }
    func testReturningToTheCreatedTabOrEditingItsLayoutDoesNotReplayEntrance() throws {
        let window=mount();defer { window.tabs.forEach { $0.kill() };window.close() }
        let panes=leaves(2);window.openWorkspace(leaves:panes)
        let tab=try XCTUnwrap(window.tabs[window.selTab] as? WsTab),ids=panes.map(\.wsLeafId)
        ViewEntrance.cancel(in:tab.view)
        window.select(0);window.selectTab(tab)
        XCTAssertTrue(tab.ws.splitFocused(horizontal:true));tab.ws.gridPreset()
        XCTAssertTrue(Set(ids).isSubset(of:Set(tab.ws.leavesList.map(\.wsLeafId))))
        XCTAssertTrue(panes.allSatisfy { pane in tab.ws.leavesList.contains { $0 === pane } })
        for leaf in tab.ws.leavesList {
            XCTAssertNil(leaf.view.superview?.layer?.animation(forKey:"harbor-entrance"))
        }
        XCTAssertEqual(panes.map(\.starts),[1,1]);XCTAssertTrue(tab.allSessions.isEmpty)
    }
    func testHiddenAndReducedMotionCreationStillLaysOutAndStartsEachLeafOnce() throws {
        let saved=ViewEntrance.devReduceMotion
        defer { ViewEntrance.devReduceMotion=saved }
        for visible in [false,true] {
            ViewEntrance.devReduceMotion=visible
            let window=mount(visible:visible);defer { window.tabs.forEach { $0.kill() };window.close() }
            let panes=leaves(2);window.openWorkspace(leaves:panes)
            for leaf in panes {
                let box=try XCTUnwrap(leaf.view.superview as? WorkspacePaneView)
                XCTAssertEqual(box.bounds.size,NSSize(width:691,height:803))
                XCTAssertNil(box.layer?.animation(forKey:"harbor-entrance"))
                XCTAssertEqual(leaf.starts,1);XCTAssertNil(leaf.session)
            }
        }
    }
}
