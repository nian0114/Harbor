import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceDividerStateTests: XCTestCase {
    private final class IdleLeaf: TermTab { override func startSession() {} }
    private func all(_ v:NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
    private func mount(_ workspace:Workspace) -> NSWindow {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:700),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = workspace.view
        workspace.layoutNow(); return window
    }
    func testNativeResizeNotificationPersistsTheDividerPositionAcrossRelayout() throws {
        let first = IdleLeaf(title:"first",view:NSView()), second = IdleLeaf(title:"second",view:NSView())
        let workspace = Workspace(seed:first), window = mount(workspace)
        defer { workspace.killAll(); window.close() }
        XCTAssertTrue(workspace.insertPane(second,beside:first.wsLeafId,zone:.right))
        workspace.layoutNow(); XCTAssertFalse(window.isVisible)
        let split = try XCTUnwrap(all(workspace.view).compactMap { $0 as? NSSplitView }.first)
        let center = split.arrangedSubviews[0].frame.width + split.dividerThickness/2
        let restored = Float((center + 0.25 / window.backingScaleFactor) / split.bounds.width)
        workspace.model.root.frac = restored
        workspace.splitViewDidResizeSubviews(Notification(name:NSSplitView.didResizeSubviewsNotification,object:split))
        XCTAssertEqual(workspace.model.root.frac,restored)
        var notifications = 0
        let observer = NotificationCenter.default.addObserver(forName:NSSplitView.didResizeSubviewsNotification,object:split,queue:nil) { _ in notifications += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        split.setPosition(split.bounds.width*0.3,ofDividerAt:0)
        XCTAssertGreaterThan(notifications,0)
        let dragged = try XCTUnwrap(split.arrangedSubviews.first).frame.width
        XCTAssertEqual(workspace.model.root.frac,Float((dragged+split.dividerThickness/2)/split.bounds.width),accuracy:0.001)
        workspace.layoutNow()
        XCTAssertEqual(try XCTUnwrap(split.arrangedSubviews.first).frame.width,dragged,accuracy:1)
    }
    func testNestedDividerPositionsSurviveTheProgrammaticFractionPass() throws {
        let a = IdleLeaf(title:"a",view:NSView()), b = IdleLeaf(title:"b",view:NSView()), c = IdleLeaf(title:"c",view:NSView())
        let workspace = Workspace(seed:a), window = mount(workspace)
        defer { workspace.killAll(); window.close() }
        XCTAssertTrue(workspace.insertPane(b,beside:a.wsLeafId,zone:.right))
        XCTAssertTrue(workspace.insertPane(c,beside:a.wsLeafId,zone:.bottom))
        workspace.layoutNow()
        let splits = all(workspace.view).compactMap { $0 as? NSSplitView }
        let root = try XCTUnwrap(splits.first { $0.isVertical }), nested = try XCTUnwrap(splits.first { !$0.isVertical })
        root.setPosition(root.bounds.width*0.61,ofDividerAt:0)
        nested.setPosition(nested.bounds.height*0.33,ofDividerAt:0)
        let width = try XCTUnwrap(root.arrangedSubviews.first).frame.width
        let height = try XCTUnwrap(nested.arrangedSubviews.first).frame.height
        workspace.layoutNow()
        XCTAssertEqual(try XCTUnwrap(root.arrangedSubviews.first).frame.width,width,accuracy:1)
        XCTAssertEqual(try XCTUnwrap(nested.arrangedSubviews.first).frame.height,height,accuracy:1)
        XCTAssertEqual(workspace.model.root.frac,Float((width+root.dividerThickness/2)/root.bounds.width),accuracy:0.001)
        let child = try XCTUnwrap([workspace.model.root.a,workspace.model.root.b].compactMap { $0 }.first { !$0.isLeaf })
        XCTAssertEqual(child.frac,Float((height+nested.dividerThickness/2)/nested.bounds.height),accuracy:0.001)
        XCTAssertNil(a.session); XCTAssertNil(b.session); XCTAssertNil(c.session)
    }
    func testDividerRatioSurvivesWindowResizeAndTreeRebuild() throws {
        let a = IdleLeaf(title:"a",view:NSView()), b = IdleLeaf(title:"b",view:NSView()), c = IdleLeaf(title:"c",view:NSView())
        let workspace = Workspace(seed:a), window = mount(workspace)
        defer { workspace.killAll(); window.close() }
        XCTAssertTrue(workspace.insertPane(b,beside:a.wsLeafId,zone:.right)); workspace.layoutNow()
        let split = try XCTUnwrap(all(workspace.view).compactMap { $0 as? NSSplitView }.first)
        split.setPosition(split.bounds.width*0.25,ofDividerAt:0)
        let ratio = workspace.model.root.frac
        window.setContentSize(NSSize(width:1200,height:800)); workspace.layoutNow()
        XCTAssertEqual(workspace.model.root.frac,ratio,accuracy:0.001)
        XCTAssertEqual(try XCTUnwrap(split.arrangedSubviews.first).frame.width,split.bounds.width*CGFloat(ratio)-split.dividerThickness/2,accuracy:1)
        XCTAssertTrue(workspace.insertPane(c,beside:a.wsLeafId,zone:.right)); workspace.layoutNow()
        XCTAssertEqual(workspace.model.root.frac,ratio,accuracy:0.001)
        let root = try XCTUnwrap(all(workspace.view).compactMap { $0 as? NSSplitView }.max { $0.bounds.width < $1.bounds.width })
        XCTAssertEqual(try XCTUnwrap(root.arrangedSubviews.first).frame.width,root.bounds.width*CGFloat(ratio)-root.dividerThickness/2,accuracy:1)
    }

}
