import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceHeaderLayoutTests: XCTestCase {
    private final class IdleLeaf: TermTab { override func startSession() {} }
    private func event() -> NSEvent {
        NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0)!
    }
    func testEmptyPaneOnlyExposesCloseAndNeverCreatesAConnection() throws {
        let a=IdleLeaf(title:"left",view:NSView()),picker=WorkspacePickerTab(),ws=Workspace(seed:a)
        ws.view.frame=NSRect(x:0,y:0,width:1000,height:700);defer { ws.killAll() }
        XCTAssertTrue(ws.insertPane(picker,beside:a.wsLeafId,zone:.right));ws.layoutNow()
        let pane=try XCTUnwrap(picker.view.superview as? WorkspacePaneView),group=try XCTUnwrap(pane.actionGroup)
        pane.mouseEntered(with:event());pane.layoutSubtreeIfNeeded()
        XCTAssertEqual(group.arrangedSubviews.filter { !$0.isHidden }.compactMap { $0.accessibilityIdentifier() },["pane-close"])
        XCTAssertNil(a.session);XCTAssertNil(picker.session);XCTAssertFalse(ws.broadcast)
        XCTAssertTrue(ws.closeLeaf(picker.wsLeafId));ws.layoutNow()
        XCTAssertEqual(ws.paneCount,1);XCTAssertTrue(ws.focusedLeaf === a);XCTAssertNil(a.session)
    }
}
