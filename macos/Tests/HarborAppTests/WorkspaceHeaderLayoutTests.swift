import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceHeaderLayoutTests: XCTestCase {
    private final class IdleLeaf: TermTab { override var wsHeadTitle:String { title };override func startSession() {} }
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
    private func all(_ v:NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
    func testHeaderUsesThePanePaddingEdgeAndSixPointTitleIconGap() throws {
        let a=IdleLeaf(title:"left",view:NSView()),b=IdleLeaf(title:"right",view:NSView()),ws=Workspace(seed:a)
        ws.view.frame=NSRect(x:0,y:0,width:1000,height:700);defer { ws.killAll() }
        XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right));ws.layoutNow()
        let pane=try XCTUnwrap(b.view.superview as? WorkspacePaneView),head=try XCTUnwrap(pane.subviews.first),icon=try XCTUnwrap(pane.titleIcon),label=try XCTUnwrap(pane.titleLabel)
        let iconRect=pane.convert(icon.bounds,from:icon),labelRect=pane.convert(label.bounds,from:label)
        XCTAssertEqual(head.constraints.first { $0.firstAttribute == .height }?.constant,31.5)
        // AppKit aligns an Auto Layout frame to the backing pixel grid.
        XCTAssertEqual(head.bounds.height,31.5,accuracy:0.5)
        XCTAssertEqual(iconRect.minX,13.5,accuracy:0.01)
        XCTAssertEqual(pane.bounds.height-iconRect.maxY,13,accuracy:0.01)
        XCTAssertEqual(labelRect.minX-iconRect.maxX,6,accuracy:0.01)
        XCTAssertEqual(label.font?.pointSize,12)
    }
    func testNarrowHeaderKeepsBroadcastPillAfterTheTruncatedTitle() throws {
        let a=IdleLeaf(title:"left",view:NSView()),b=IdleLeaf(title:"right",view:NSView()),ws=Workspace(seed:a)
        ws.view.frame=NSRect(x:0,y:0,width:1400,height:900);defer { ws.killAll() }
        XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right));ws.model.root.frac=0.82;ws.layoutNow()
        let pane=try XCTUnwrap(b.view.superview as? WorkspacePaneView),head=try XCTUnwrap(pane.subviews.first),label=try XCTUnwrap(pane.titleLabel),actions=try XCTUnwrap(pane.actionGroup)
        let pill=try XCTUnwrap(all(head).first { $0.accessibilityIdentifier()=="pane-broadcast" } as? WorkspaceBroadcastPill)
        pill.isHidden=false;head.needsLayout=true;pane.layoutSubtreeIfNeeded()
        let p=pane.convert(pill.bounds,from:pill),t=pane.convert(label.bounds,from:label),g=pane.convert(actions.bounds,from:actions)
        XCTAssertGreaterThan(p.width,35);XCTAssertLessThan(p.width,50)
        XCTAssertEqual(p.minX-t.maxX,8,accuracy:0.01)
        XCTAssertGreaterThanOrEqual(g.minX-p.maxX,16)
        XCTAssertFalse(ws.broadcast);XCTAssertNil(a.session);XCTAssertNil(b.session)
    }

    func testLongTitlesTruncateWithoutShiftingHiddenActionsOrLosingAccessibleText() throws {
        let full="production-database-asia-east-with-a-long-host-name · ssh, root"
        let a=IdleLeaf(title:"left",view:NSView()),b=IdleLeaf(title:full,view:NSView()),ws=Workspace(seed:a)
        ws.view.frame=NSRect(x:0,y:0,width:700,height:500);defer { ws.killAll() }
        XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right));ws.layoutNow()
        let pane=try XCTUnwrap(b.view.superview as? WorkspacePaneView),head=try XCTUnwrap(pane.subviews.first),label=try XCTUnwrap(pane.titleLabel as? WorkspaceChromeLabel),group=try XCTUnwrap(pane.actionGroup)
        XCTAssertEqual(label.stringValue,full);XCTAssertGreaterThan(label.naturalWidth,label.frame.width)
        XCTAssertFalse(label.isSelectable);XCTAssertFalse(label.isEditable)
        let reserved=group.frame
        pane.mouseEntered(with:event());head.needsLayout=true;head.layoutSubtreeIfNeeded()
        XCTAssertFalse(group.isHidden);XCTAssertEqual(group.frame,reserved)
        pane.mouseExited(with:event());head.needsLayout=true;head.layoutSubtreeIfNeeded()
        XCTAssertTrue(group.isHidden);XCTAssertEqual(group.frame,reserved)
        ws.view.frame.size.width=200;ws.layoutNow()
        XCTAssertGreaterThanOrEqual(label.frame.width,0);XCTAssertGreaterThanOrEqual(label.superview!.frame.width,0)
        XCTAssertEqual(group.bounds.width,80)
        XCTAssertTrue(ws.closeLeaf(b.wsLeafId));ws.layoutNow()
        let firstPane=try XCTUnwrap(a.view.superview as? WorkspacePaneView)
        XCTAssertTrue(firstPane.subviews.first!.isHidden);XCTAssertEqual(firstPane.subviews.first!.frame.height,0)
        XCTAssertNil(a.session);XCTAssertNil(b.session)
    }

}
