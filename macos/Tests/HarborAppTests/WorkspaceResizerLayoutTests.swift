import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceResizerLayoutTests: XCTestCase {
    private final class IdleLeaf: TermTab { override func startSession() {} }
    private func all(_ v:NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
    func testWorkspaceUsesOneOuterPaddingAndSixPointSeparatorsInBothAxes() throws {
        for horizontal in [true,false] {
            let a = IdleLeaf(title:"a",view:NSView()), b = IdleLeaf(title:"b",view:NSView()), workspace = Workspace(seed:a)
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:700),styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false; window.contentView = workspace.view
            defer { workspace.killAll(); window.close() }
            XCTAssertTrue(workspace.insertPane(b,beside:a.wsLeafId,zone:horizontal ? .right : .bottom)); workspace.layoutNow()
            let split = try XCTUnwrap(all(workspace.view).compactMap { $0 as? NSSplitView }.first)
            let parent = try XCTUnwrap(split.superview)
            XCTAssertEqual(split.frame,parent.bounds.insetBy(dx:6,dy:6))
            XCTAssertEqual(split.dividerThickness,6)
            let panes = all(workspace.view).compactMap { $0 as? WorkspacePaneView }.map { split.convert($0.bounds,from:$0) }
            XCTAssertEqual(panes.count,2)
            let sorted = panes.sorted { horizontal ? $0.minX < $1.minX : $0.minY < $1.minY }
            XCTAssertEqual(horizontal ? sorted[1].minX-sorted[0].maxX : sorted[1].minY-sorted[0].maxY,6,accuracy:0.01)
            let first = try XCTUnwrap(split.arrangedSubviews.first)
            let drawn = horizontal ? NSRect(x:first.frame.maxX,y:0,width:6,height:split.bounds.height) : NSRect(x:0,y:first.frame.maxY,width:split.bounds.width,height:6)
            XCTAssertEqual(workspace.splitView(split,effectiveRect:drawn,forDrawnRect:drawn,ofDividerAt:0),drawn)
            workspace.model.root.frac = 0.3; workspace.layoutNow()
            let dim = horizontal ? split.bounds.width : split.bounds.height
            XCTAssertEqual(horizontal ? first.frame.width : first.frame.height,dim*0.3-3,accuracy:1)
            XCTAssertFalse(window.isVisible); XCTAssertNil(a.session); XCTAssertNil(b.session)
        }
    }
    func testBothDividerAxesHonorTheLimitsAndDoubleClickRestoresHalf() throws {
        for horizontal in [true,false] {
            let a = IdleLeaf(title:"a",view:NSView()), b = IdleLeaf(title:"b",view:NSView()), workspace = Workspace(seed:a)
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:700),styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false; window.contentView = workspace.view
            defer { workspace.killAll(); window.close() }
            XCTAssertTrue(workspace.insertPane(b,beside:a.wsLeafId,zone:horizontal ? .right : .bottom)); workspace.layoutNow()
            let split = try XCTUnwrap(all(workspace.view).compactMap { $0 as? NSSplitView }.first)
            let dim = horizontal ? split.bounds.width : split.bounds.height
            for ratio: Float in [0.18,0.82] {
                workspace.model.root.frac = ratio; workspace.layoutNow()
                let first = try XCTUnwrap(split.arrangedSubviews.first)
                XCTAssertEqual(horizontal ? first.frame.width : first.frame.height,dim*CGFloat(ratio)-3,accuracy:1)
                let point = horizontal ? NSPoint(x:first.frame.maxX+3,y:split.bounds.midY) : NSPoint(x:split.bounds.midX,y:first.frame.maxY+3)
                let event = try XCTUnwrap(NSEvent.mouseEvent(with:.leftMouseDown,location:split.convert(point,to:nil),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:2,pressure:1))
                split.mouseDown(with:event)
                XCTAssertEqual(workspace.model.root.frac,0.5)
                XCTAssertEqual(horizontal ? first.frame.width : first.frame.height,(dim-6)/2,accuracy:1)
            }
            XCTAssertFalse(window.isVisible); XCTAssertNil(a.session); XCTAssertNil(b.session)
        }
    }

}
