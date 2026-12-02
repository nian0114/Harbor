import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceDockingTests:XCTestCase {
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testSplitChoosesHostBeforeCreatingAnotherSessionAndCloseDemotesChrome() throws {
        let first=TermTab.local(rows:24,cols:80),tab=WsTab(leaf:first)
        XCTAssertTrue(tab.ws.splitFocused(horizontal:false))
        let picker=try XCTUnwrap(tab.ws.focusedLeaf as? WorkspacePickerTab)
        XCTAssertNil(picker.session); XCTAssertEqual(tab.ws.allTerms.count,1)
        XCTAssertTrue(all(tab.view).contains { $0.accessibilityIdentifier() == "pane-host-picker" })
        let replacement=TermTab.local(rows:24,cols:80)
        tab.ws.replacePicker(picker,with:replacement)
        defer { tab.kill() }
        XCTAssertEqual(replacement.wsLeafId,picker.wsLeafId)
        XCTAssertNotNil(replacement.session)
        XCTAssertEqual(tab.ws.paneCount,2)
        XCTAssertTrue(tab.ws.closeLeaf(replacement.wsLeafId))
        XCTAssertEqual(tab.ws.paneCount,1); XCTAssertTrue(tab.term === first.term)
        XCTAssertFalse(all(tab.view).contains { $0.accessibilityIdentifier() == "pane-host-picker" })
    }
    func testMergeDetachRetainLiveSessionAndTerminalObjects() throws {
        let leaf=TermTab.local(rows:24,cols:80),original=TermTab.local(rows:24,cols:80)
        leaf.startSession(); original.startSession()
        let source=WsTab(leaf:leaf),dest=WsTab(leaf:original)
        defer { leaf.kill(); original.kill() }
        let session=try XCTUnwrap(leaf.session),terminal=try XCTUnwrap(leaf.term)
        let taken=try XCTUnwrap(source.ws.takePane(leaf.wsLeafId))
        XCTAssertTrue(dest.ws.insertPane(taken,beside:original.wsLeafId,zone:.left))
        XCTAssertTrue(dest.ws.leavesList.first === leaf); XCTAssertTrue(leaf.session === session); XCTAssertTrue(leaf.term === terminal)
        XCTAssertTrue(session.alive); XCTAssertTrue(leaf.wsLeaf === dest.ws)
        let detached=WsTab(leaf:try XCTUnwrap(dest.ws.takePane(leaf.wsLeafId)))
        XCTAssertTrue(detached.ws.focusedLeaf === leaf); XCTAssertTrue(leaf.session === session); XCTAssertTrue(leaf.term === terminal)
        XCTAssertEqual(dest.ws.paneCount,1); XCTAssertTrue(dest.ws.focusedLeaf === original)
        XCTAssertTrue(dest.term === original.term); XCTAssertTrue(session.alive)
    }

    func testGridRetainsFifthAndSixthSessionsAndEmptyPickersDoNotSpawn() {
        let first=TermTab.local(rows:24,cols:80),ws=Workspace(seed:first)
        for _ in 1..<6 { XCTAssertTrue(ws.splitFocused(horizontal:true)) }
        let ids=Set(ws.leavesList.map(\.wsLeafId))
        ws.gridPreset()
        XCTAssertEqual(Set(ws.leavesList.map(\.wsLeafId)),ids); XCTAssertEqual(ws.paneCount,6)
        XCTAssertTrue(ws.leavesList.allSatisfy { $0.session == nil })
        XCTAssertFalse(ws.splitFocused(horizontal:true))
        XCTAssertTrue(ws.dockPane(ws.leavesList[0].wsLeafId,beside:ws.leavesList[3].wsLeafId,zone:.center))
        XCTAssertEqual(Set(ws.leavesList.map(\.wsLeafId)),ids)
    }
    func testDockGeometryUsesScreenEdgesAndCenterSwap() {
        let rect=NSRect(x:10,y:20,width:100,height:100)
        for (point,zone) in [(NSPoint(x:11,y:70),WsModel.Dock.left),(.init(x:109,y:70),.right),(.init(x:60,y:119),.top),(.init(x:60,y:21),.bottom),(.init(x:60,y:70),.center)] {
            XCTAssertEqual(MainWindow.dockZone(point:point,rect:rect,center:true),zone)
        }
        XCTAssertNotEqual(MainWindow.dockZone(point:.init(x:60,y:70),rect:rect,center:false),.center)
    }
}
