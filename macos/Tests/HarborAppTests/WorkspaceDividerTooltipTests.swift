import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceDividerTooltipTests:XCTestCase {
    private final class IdleLeaf:TermTab { override func startSession() {} }
    private final class VisibleWindow:NSWindow {
        var pointer:NSPoint = .zero
        override var isVisible:Bool { true }
        override var mouseLocationOutsideOfEventStream:NSPoint { pointer }
    }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture(horizontal:Bool,_ body:(Workspace,NSWindow,WsSplitView)throws->Void) throws {
        let a = IdleLeaf(title:"First",view:NSView()), b = IdleLeaf(title:"Second",view:NSView())
        let workspace = Workspace(seed:a)
        let window = VisibleWindow(contentRect:NSRect(x:0,y:0,width:1000,height:700),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = workspace.view
        defer { workspace.killAll(); window.close() }
        XCTAssertTrue(workspace.insertPane(b,beside:a.wsLeafId,zone:horizontal ? .right : .bottom))
        workspace.layoutNow()
        let split = try XCTUnwrap(all(workspace.view).compactMap { $0 as? WsSplitView }.first)
        split.updateTrackingAreas()
        try body(workspace,window,split)
    }
    private func divider(_ split:WsSplitView) throws -> NSRect {
        let first = try XCTUnwrap(split.arrangedSubviews.first)
        return split.isVertical ? NSRect(x:first.frame.maxX,y:0,width:6,height:split.bounds.height)
            : NSRect(x:0,y:first.frame.maxY,width:split.bounds.width,height:6)
    }
    private func text(_ split:WsSplitView,at point:NSPoint,tag:NSView.ToolTipTag? = nil) throws -> String {
        let tag = try XCTUnwrap(tag ?? split.dividerToolTipTag)
        (split.window as? VisibleWindow)?.pointer = split.convert(point,to:nil)
        return split.view(split,stringForToolTip:tag,point:point,userData:nil)
    }
    func testDelayedDividerCallbackRejectsAPointerWhichAlreadyMovedIntoTheTerminal() throws {
        try fixture(horizontal:true) { _,window,split in
            let rect = try divider(split),point = NSPoint(x:rect.midX,y:rect.midY)
            let tag = try XCTUnwrap(split.dividerToolTipTag),pane = try XCTUnwrap(split.arrangedSubviews.first)
            (window as? VisibleWindow)?.pointer = pane.convert(NSPoint(x:pane.bounds.midX,y:pane.bounds.midY),to:nil)
            XCTAssertEqual(split.view(split,stringForToolTip:tag,point:point,userData:nil),"")
        }
    }
    func testTooltipAndTrackingCoverOnlyTheSixPointDividerInBothAxes() throws {
        for horizontal in [true,false] {
            try fixture(horizontal:horizontal) { _,_,split in
                XCTAssertNil(split.toolTip,"An ancestor-wide tooltip leaks into terminal bodies")
                let rect = try divider(split)
                XCTAssertEqual(try text(split,at:NSPoint(x:rect.midX,y:rect.midY)),L("拖动调整分屏比例 · 双击恢复 50%"))
                for pane in split.arrangedSubviews {
                    let point = split.convert(NSPoint(x:pane.bounds.midX,y:pane.bounds.midY),from:pane)
                    XCTAssertEqual(try text(split,at:point),"")
                }
                let areas = split.trackingAreas.filter { ($0.owner as? WsSplitView) === split }
                XCTAssertEqual(areas.count,1); XCTAssertEqual(areas.first?.rect,rect.intersection(split.visibleRect))
            }
        }
    }
    func testMovingTheDividerAndResizingTheWindowReplaceItsOldTooltipRegion() throws {
        for horizontal in [true,false] {
            try fixture(horizontal:horizontal) { workspace,window,split in
                let before = try divider(split), oldTag = try XCTUnwrap(split.dividerToolTipTag)
                let dimension = horizontal ? split.bounds.width : split.bounds.height
                split.setPosition(dimension*0.3,ofDividerAt:0)
                let current = try divider(split)
                XCTAssertNotEqual(current,before)
                XCTAssertEqual(try text(split,at:NSPoint(x:before.midX,y:before.midY)),"")
                XCTAssertEqual(try text(split,at:NSPoint(x:before.midX,y:before.midY),tag:oldTag),"")
                XCTAssertFalse(try text(split,at:NSPoint(x:current.midX,y:current.midY)).isEmpty)
                window.setContentSize(NSSize(width:1200,height:800)); workspace.layoutNow()
                let resized = try divider(split)
                XCTAssertFalse(try text(split,at:NSPoint(x:resized.midX,y:resized.midY)).isEmpty)
                let tag = split.dividerToolTipTag
                for _ in 0..<10 { split.updateTrackingAreas() }
                XCTAssertEqual(split.dividerToolTipTag,tag)
                XCTAssertEqual(split.trackingAreas.filter { ($0.owner as? WsSplitView) === split }.count,1)
            }
        }
    }
    func testHiddenAndDetachedWorkspacesRemoveTooltipRegionsAndRejectLateCallbacks() throws {
        try fixture(horizontal:true) { workspace,window,split in
            let rect = try divider(split), point = NSPoint(x:rect.midX,y:rect.midY)
            let tag = try XCTUnwrap(split.dividerToolTipTag)
            workspace.view.isHidden = true
            XCTAssertNil(split.dividerToolTipTag); XCTAssertEqual(try text(split,at:point,tag:tag),"")
            workspace.view.isHidden = false; workspace.layoutNow(); split.updateTrackingAreas()
            XCTAssertNotNil(split.dividerToolTipTag)
            let restoredTag = try XCTUnwrap(split.dividerToolTipTag)
            window.contentView = NSView()
            XCTAssertNil(split.window); XCTAssertNil(split.dividerToolTipTag)
            XCTAssertEqual(try text(split,at:point,tag:restoredTag),"")
        }
    }
    func testAnAncestorDoesNotShowItsTooltipInsideANestedSplit() throws {
        try fixture(horizontal:true) { workspace,_,root in
            let leaf = try XCTUnwrap(workspace.leavesList.first)
            XCTAssertTrue(workspace.insertPane(IdleLeaf(title:"Nested",view:NSView()),beside:leaf.wsLeafId,zone:.bottom))
            workspace.layoutNow()
            let splits = all(workspace.view).compactMap { $0 as? WsSplitView }
            let root = try XCTUnwrap(splits.first { $0.isVertical })
            let nested = try XCTUnwrap(splits.first { !$0.isVertical })
            for split in splits { split.updateTrackingAreas(); XCTAssertNil(split.toolTip) }
            let rect = try divider(nested), point = NSPoint(x:rect.midX,y:rect.midY)
            XCTAssertFalse(try text(nested,at:point).isEmpty)
            XCTAssertEqual(try text(root,at:root.convert(point,from:nested)),"")
        }
    }
}
