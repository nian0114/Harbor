import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceCloseRoutingTests:AppControllerTestCase {
    private func leaf(_ title:String) -> TermTab { TermTab(title:title,view:NSView()) }

    func testUnknownPaneCannotCloseTheSelectedSingleOrMultiPaneTab() throws {
        for count in [1,2] {
            let window=MainWindow();window.isReleasedWhenClosed=false;defer { window.close() }
            let source=WsTab(leaves:(0..<count).map { leaf("Source \($0)") })
            window.appendTransferredTab(source)
            window.appendTransferredTab(WsTab(leaf:leaf("Other")))
            window.selectTab(source)
            let tabs=window.tabs.map(\.id),panes=source.ws.leavesList.map(\.wsLeafId)
            let focus=source.ws.focusedLeaf?.wsLeafId,revision=source.ws.focusRevision
            XCTAssertFalse(source.ws.closeLeaf(UUID()))
            XCTAssertEqual(window.tabs.map(\.id),tabs)
            XCTAssertEqual(source.ws.leavesList.map(\.wsLeafId),panes)
            XCTAssertEqual(source.ws.focusedLeaf?.wsLeafId,focus)
            XCTAssertEqual(source.ws.focusRevision,revision)
            XCTAssertTrue(window.tabs[window.selTab] === source)
            XCTAssertFalse(window.isVisible)
        }
    }

    func testRepeatingAClosedPaneRequestCannotCloseItsRemainingTab() throws {
        let window=MainWindow();window.isReleasedWhenClosed=false;defer { window.close() }
        let first=leaf("Retained"),removed=leaf("Removed"),source=WsTab(leaves:[first,removed])
        window.appendTransferredTab(source)
        let tabs=window.tabs.map(\.id)
        XCTAssertTrue(source.ws.closeLeaf(removed.wsLeafId))
        XCTAssertFalse(source.ws.closeLeaf(removed.wsLeafId))
        XCTAssertEqual(window.tabs.map(\.id),tabs)
        XCTAssertEqual(source.ws.leavesList.map(\.wsLeafId),[first.wsLeafId])
        XCTAssertTrue(window.tabs[window.selTab] === source)
        XCTAssertFalse(window.isVisible)
    }

    func testValidLastPaneStillUsesTheTabCloseRoute() throws {
        let window=MainWindow();window.isReleasedWhenClosed=false;defer { window.close() }
        let source=WsTab(leaf:leaf("Last")),other=WsTab(leaf:leaf("Other"))
        window.appendTransferredTab(source);window.appendTransferredTab(other)
        window.selectTab(source)
        let retained=window.tabs.filter { $0 !== source }.map(\.id)
        XCTAssertFalse(source.ws.closeLeaf(source.ws.focusedLeaf!.wsLeafId))
        XCTAssertEqual(window.tabs.map(\.id),retained)
        XCTAssertFalse(window.isVisible)
    }

    func testStaleRequestFromABackgroundWorkspaceLeavesSelectionIntact() throws {
        let window=MainWindow();window.isReleasedWhenClosed=false;defer { window.close() }
        let source=WsTab(leaf:leaf("Background")),other=WsTab(leaf:leaf("Selected"))
        window.appendTransferredTab(source);window.appendTransferredTab(other)
        let tabs=window.tabs.map(\.id)
        XCTAssertFalse(source.ws.closeLeaf(UUID()))
        XCTAssertEqual(window.tabs.map(\.id),tabs)
        XCTAssertTrue(window.tabs[window.selTab] === other)
        XCTAssertFalse(window.isVisible)
    }
}
