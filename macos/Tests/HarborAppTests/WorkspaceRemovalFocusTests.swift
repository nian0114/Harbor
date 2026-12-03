import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceRemovalFocusTests:XCTestCase {
    private final class IdleLeaf:TermTab { override func startSession() {} }
    private func leaves(_ count:Int) -> [TermTab] {
        (0..<count).map { IdleLeaf(title:"Pane \($0)",view:NSView()) }
    }

    func testCloseAndTakeUseInsertionIndexEvenAfterVisualReordering() throws {
        for take in [false,true] { for reordered in [false,true] {
            for focused in 0..<3 { for removed in 0..<3 {
                let panes=leaves(3),tab=WsTab(leaves:panes),ws=tab.ws
                if reordered {
                    XCTAssertTrue(ws.dockPane(panes[2].wsLeafId,beside:panes[0].wsLeafId,zone:.left))
                    XCTAssertEqual(ws.leavesList.map(\.wsLeafId),[panes[2],panes[0],panes[1]].map(\.wsLeafId))
                }
                ws.focus(try XCTUnwrap(ws.model.leaf(panes[focused].wsLeafId)),grab:false)
                let previous=ws.focusedLeaf,revision=ws.focusRevision
                if take {
                    XCTAssertTrue(ws.takePane(panes[removed].wsLeafId) === panes[removed])
                } else { XCTAssertTrue(ws.closeLeaf(panes[removed].wsLeafId)) }
                let remaining=panes.enumerated().filter { $0.offset != removed }.map(\.element)
                let expected=remaining[min(focused,remaining.count-1)]
                let context="take=\(take), reordered=\(reordered), focused=\(focused), removed=\(removed)"
                XCTAssertTrue(ws.focusedLeaf === expected,context)
                XCTAssertEqual(ws.focusRevision,revision+(previous === expected ? 0:1),context)
                XCTAssertNil(panes[removed].wsLeaf)
                XCTAssertEqual(Set(ws.leavesList.map(\.wsLeafId)),Set(remaining.map(\.wsLeafId)))
                XCTAssertNil(ws.view.window)
            } }
        } }
    }

    func testSplitAppendAndPickerReplacementRetainLogicalSlotThroughDocking() throws {
        let panes=leaves(2),tab=WsTab(leaves:panes),ws=tab.ws
        ws.focus(try XCTUnwrap(ws.model.leaf(panes[0].wsLeafId)),grab:false)
        XCTAssertTrue(ws.splitFocused(horizontal:false))
        let picker=try XCTUnwrap(ws.focusedLeaf as? WorkspacePickerTab)
        let replacement=IdleLeaf(title:"Replacement",view:NSView())
        ws.replacePicker(picker,with:replacement)
        XCTAssertTrue(ws.dockPane(replacement.wsLeafId,beside:panes[0].wsLeafId,zone:.left))
        XCTAssertTrue(ws.closeLeaf(replacement.wsLeafId))
        XCTAssertTrue(ws.focusedLeaf === panes[1],"Removing appended slot2 clamps to insertion slot1, not visual first")
        XCTAssertNil(picker.wsLeaf);XCTAssertEqual(ws.paneCount,2)
    }

    func testAdditionalPaneAfterRemovalAppendsToTheSurvivingLogicalOrder() throws {
        let panes=leaves(4),tab=WsTab(leaves:Array(panes.prefix(3))),ws=tab.ws
        XCTAssertTrue(ws.closeLeaf(panes[1].wsLeafId))
        XCTAssertTrue(ws.insertPane(panes[3],beside:panes[0].wsLeafId,zone:.left))
        XCTAssertTrue(ws.closeLeaf(panes[3].wsLeafId))
        XCTAssertTrue(ws.focusedLeaf === panes[2])
    }

    func testTakingFromSixPaneGridUsesLogicalOrderAndDoesNotRecreateSurvivors() throws {
        let panes=leaves(6),tab=WsTab(leaves:panes),ws=tab.ws
        XCTAssertTrue(ws.dockPane(panes[5].wsLeafId,beside:panes[0].wsLeafId,zone:.center))
        ws.gridPreset()
        ws.focus(try XCTUnwrap(ws.model.leaf(panes[4].wsLeafId)),grab:false)
        XCTAssertTrue(ws.takePane(panes[0].wsLeafId) === panes[0])
        XCTAssertTrue(ws.focusedLeaf === panes[5],"Focused index4 stays4 after removing index0")
        for leaf in panes.dropFirst() { XCTAssertTrue(ws.pages[leaf.wsLeafId] === leaf) }
        XCTAssertEqual(ws.paneCount,5)
    }
}

final class WorkspaceRemovalFocusControllerTests:AppControllerTestCase {
    func testClosingFocusedPaneRestoresKeyboardToTheRetainedLogicalIndex() throws {
        let window=MainWindow();window.isReleasedWhenClosed=false;defer { window.close() }
        let panes=(0..<3).map { _ in TermTab.local(rows:24,cols:80) },tab=WsTab(leaves:panes)
        window.appendTransferredTab(tab);tab.ws.layoutNow()
        tab.ws.focus(try XCTUnwrap(tab.ws.model.leaf(panes[2].wsLeafId)),grab:true)
        XCTAssertTrue(window.firstResponder === panes[2].term)
        let revision=tab.ws.focusRevision
        XCTAssertTrue(tab.ws.closeLeaf(panes[2].wsLeafId))
        XCTAssertTrue(tab.ws.focusedLeaf === panes[1])
        XCTAssertTrue(tab.term === panes[1].term)
        XCTAssertTrue(window.firstResponder === panes[1].term)
        XCTAssertEqual(tab.ws.focusRevision,revision+1)
        XCTAssertTrue(window.tabs[window.selTab] === tab)
        XCTAssertFalse(window.isVisible)
    }

    func testProductionDetachSelectsNewTabAndRetainsSourceFocusWhenReturning() throws {
        let window=MainWindow();window.isReleasedWhenClosed=false;defer { window.close() }
        let panes=(0..<3).map { _ in TermTab.local(rows:24,cols:80) },source=WsTab(leaves:panes)
        window.appendTransferredTab(source);source.ws.layoutNow()
        source.ws.focus(try XCTUnwrap(source.ws.model.leaf(panes[2].wsLeafId)),grab:true)
        let count=window.tabs.count
        window.detachPane(from:source.ws,id:panes[2].wsLeafId)
        let detached=try XCTUnwrap(window.tabs[window.selTab] as? WsTab)
        XCTAssertFalse(detached === source)
        XCTAssertTrue(detached.ws.focusedLeaf === panes[2])
        XCTAssertEqual(window.tabs.count,count+1)
        XCTAssertTrue(window.firstResponder === panes[2].term)
        XCTAssertTrue(source.ws.focusedLeaf === panes[1])
        XCTAssertTrue(source.term === panes[1].term)
        window.selectTab(source)
        XCTAssertTrue(window.firstResponder === panes[1].term)
        XCTAssertFalse(window.isVisible)
    }
}
