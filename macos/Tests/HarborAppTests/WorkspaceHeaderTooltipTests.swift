import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceHeaderTooltipTests:XCTestCase {
    private final class IdleLeaf:TermTab { override func startSession() {} }
    private final class PointerWindow:NSWindow {
        var pointer:NSPoint = .zero
        override var isVisible:Bool { true }
        override var mouseLocationOutsideOfEventStream:NSPoint { pointer }
    }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture(horizontal:Bool = true,_ body:(Workspace,PointerWindow,WorkspacePaneHeader,IdleLeaf)throws->Void) throws {
        let first = IdleLeaf(title:"First",view:NSView()),second = IdleLeaf(title:"Second",view:NSView())
        let workspace = Workspace(seed:first)
        let window = PointerWindow(contentRect:NSRect(x:0,y:0,width:1000,height:700),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;window.contentView = workspace.view
        defer { workspace.killAll();window.close() }
        XCTAssertTrue(workspace.insertPane(second,beside:first.wsLeafId,zone:horizontal ? .right : .bottom))
        workspace.layoutNow()
        let header = try XCTUnwrap(first.view.superview?.subviews.compactMap { $0 as? WorkspacePaneHeader }.first)
        header.updateTrackingAreas()
        try body(workspace,window,header,first)
    }
    private func center(_ view:NSView) -> NSPoint { view.convert(NSPoint(x:view.bounds.midX,y:view.bounds.midY),to:nil) }
    private func hint(_ header:WorkspacePaneHeader,_ window:PointerWindow,at point:NSPoint,tag:NSView.ToolTipTag? = nil) throws -> String {
        window.pointer = point
        let tag = try XCTUnwrap(tag ?? header.dragToolTipTag)
        return header.view(header,stringForToolTip:tag,point:header.convert(point,from:nil),userData:nil)
    }
    func testHintOnlyAppearsOverTheVisibleHeaderInBothSplitDirections() throws {
        for horizontal in [true,false] {
            try fixture(horizontal:horizontal) { workspace,window,header,_ in
                XCTAssertNil(header.toolTip)
                XCTAssertEqual(try hint(header,window,at:center(header)),L("拖动标题栏可调整分屏位置，拖到顶部标签栏可移出为独立 Tab"))
                for leaf in workspace.leavesList {
                    XCTAssertEqual(try hint(header,window,at:center(leaf.view)),"")
                }
                let split = try XCTUnwrap(all(workspace.view).compactMap { $0 as? WsSplitView }.first)
                let pane = try XCTUnwrap(split.arrangedSubviews.first)
                let divider = split.isVertical ? NSPoint(x:pane.frame.maxX+3,y:split.bounds.midY)
                    : NSPoint(x:split.bounds.midX,y:pane.frame.maxY+3)
                XCTAssertEqual(try hint(header,window,at:split.convert(divider,to:nil)),"")
                let tag = header.dragToolTipTag
                for _ in 0..<10 { header.updateTrackingAreas() }
                XCTAssertEqual(header.dragToolTipTag,tag)
            }
        }
    }
    func testDelayedCallbackCannotShowAfterPointerMovesToBodyOrAction() throws {
        try fixture { _,window,header,leaf in
            let tag = try XCTUnwrap(header.dragToolTipTag),point = header.convert(center(header),from:nil)
            window.pointer = center(leaf.view)
            XCTAssertEqual(header.view(header,stringForToolTip:tag,point:point,userData:nil),"")
            let pane = try XCTUnwrap(leaf.view.superview as? WorkspacePaneView)
            pane.mouseEntered(with:NSEvent.otherEvent(with:.applicationDefined,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,subtype:0,data1:0,data2:0)!)
            let action = try XCTUnwrap(all(header).compactMap { $0 as? NSButton }.first { !$0.isHiddenOrHasHiddenAncestor })
            window.pointer = center(action)
            XCTAssertEqual(header.view(header,stringForToolTip:tag,point:point,userData:nil),"")
            XCTAssertEqual(try hint(header,window,at:center(action)),"")
            XCTAssertNotNil(action.toolTip)
        }
    }
    func testResizeAndRelocationRejectOldRegistrations() throws {
        try fixture { workspace,window,header,_ in
            let oldTag = try XCTUnwrap(header.dragToolTipTag),oldPoint = center(header)
            workspace.model.root.frac = 0.3;workspace.layoutNow();header.updateTrackingAreas()
            XCTAssertEqual(try hint(header,window,at:oldPoint,tag:oldTag),"")
            XCTAssertFalse(try hint(header,window,at:center(header)).isEmpty)
            window.setContentSize(NSSize(width:1200,height:800));workspace.layoutNow();header.updateTrackingAreas()
            XCTAssertFalse(try hint(header,window,at:center(header)).isEmpty)
            let tag = try XCTUnwrap(header.dragToolTipTag)
            header.setFrameOrigin(NSPoint(x:header.frame.origin.x+20,y:header.frame.origin.y))
            XCTAssertEqual(try hint(header,window,at:center(header),tag:tag),"")
            header.updateTrackingAreas()
            XCTAssertFalse(try hint(header,window,at:center(header)).isEmpty)
        }
    }
    func testHideDetachAndDemotionRemoveHintAndRejectLateCallbacks() throws {
        try fixture { workspace,window,header,leaf in
            var tag = try XCTUnwrap(header.dragToolTipTag)
            workspace.view.isHidden = true
            XCTAssertNil(header.dragToolTipTag)
            XCTAssertEqual(try hint(header,window,at:center(header),tag:tag),"")
            workspace.view.isHidden = false;workspace.layoutNow();header.updateTrackingAreas()
            tag = try XCTUnwrap(header.dragToolTipTag)
            let root = window.contentView
            window.contentView = NSView()
            XCTAssertNil(header.dragToolTipTag)
            XCTAssertEqual(try hint(header,window,at:.zero,tag:tag),"")
            window.contentView = root;workspace.layoutNow();header.updateTrackingAreas()
            tag = try XCTUnwrap(header.dragToolTipTag)
            let other = try XCTUnwrap(workspace.leavesList.first { $0 !== leaf })
            XCTAssertTrue(workspace.closeLeaf(other.wsLeafId));workspace.layoutNow()
            XCTAssertFalse(workspace.isWorkspace);XCTAssertTrue(header.isHidden)
            XCTAssertNil(header.dragToolTipTag)
            XCTAssertEqual(try hint(header,window,at:center(leaf.view),tag:tag),"")
        }
    }
    func testPressSuppressesHintUntilReleaseOrCancellation() throws {
        try fixture { _,window,header,_ in
            // Pointer gesture identity is covered by WorkspaceDragSourceTests.
            header.permitsPointerTracking = nil
            let point = center(header),tag = try XCTUnwrap(header.dragToolTipTag)
            let down = try XCTUnwrap(NSEvent.mouseEvent(with:.leftMouseDown,location:point,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
            header.mouseDown(with:down)
            XCTAssertNil(header.dragToolTipTag)
            XCTAssertEqual(try hint(header,window,at:point,tag:tag),"")
            header.cancelDragTracking()
            XCTAssertFalse(try hint(header,window,at:point).isEmpty)
            header.mouseDown(with:down)
            let up = try XCTUnwrap(NSEvent.mouseEvent(with:.leftMouseUp,location:point,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:0))
            header.mouseUp(with:up)
            XCTAssertFalse(try hint(header,window,at:point).isEmpty)
        }
    }
}
