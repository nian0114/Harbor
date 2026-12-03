import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceStructuralRatioTests:XCTestCase {
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testPickerClosureSurvivesTheParentWindowLayoutPassWithoutAnExplicitWorkspaceLayout() throws {
        let canvas=NSView(frame:NSRect(x:0,y:0,width:1400,height:900)),leaf=TermTab.local(rows:24,cols:80),source=WsTab(leaf:leaf)
        let strip=TabStrip(),chrome=WindowChromeBar(strip:strip,sidebar:TitlebarIconButton(),bell:TitlebarIconButton())
        chrome.frame.origin.y=848;source.view.frame=NSRect(x:0,y:0,width:1400,height:848)
        canvas.addSubview(source.view);canvas.addSubview(chrome)
        let window=NSWindow(contentRect:canvas.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=canvas;defer { source.kill();window.close() }
        leaf.startSession();XCTAssertTrue(source.ws.splitFocused(horizontal:true));XCTAssertTrue(source.ws.splitFocused(horizontal:true))
        strip.tabs=[source];source.ws.layoutNow();canvas.layoutSubtreeIfNeeded()
        let root=source.ws.model.root,picker=try XCTUnwrap(source.ws.focusedLeaf)
        XCTAssertEqual(root.frac,0.5,accuracy:0.00001)
        XCTAssertNil(MainWindow.takeDetachedPaneTab(from:source.ws,id:picker.wsLeafId))
        strip.tabs=[source];canvas.layoutSubtreeIfNeeded()
        let rep=try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in:canvas.bounds));canvas.cacheDisplay(in:canvas.bounds,to:rep)
        XCTAssertEqual(root.frac,0.5,accuracy:0.00001)
        let split=try XCTUnwrap(all(source.view).compactMap { $0 as? NSSplitView }.first)
        XCTAssertEqual((split.arrangedSubviews[0].frame.width+3)/split.bounds.width,0.5,accuracy:0.002)
        XCTAssertFalse(window.isVisible)
    }
    func testClosingANestedPanePreservesItsSurvivingAncestorRatio() throws {
        for horizontal in [false,true] { for nested in [false,true] {
            let workspace=Workspace(seed:TermTab(title:"Retained",view:NSView()))
            workspace.view.frame=NSRect(x:0,y:0,width:1400,height:848)
            let window=NSWindow(contentRect:workspace.view.bounds,styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=workspace.view;defer { window.close() }
            XCTAssertTrue(workspace.splitFocused(horizontal:horizontal));XCTAssertTrue(workspace.splitFocused(horizontal:nested))
            let root=workspace.model.root,removed=try XCTUnwrap(workspace.focusedLeaf)
            root.frac=0.36;workspace.layoutNow();XCTAssertEqual(root.frac,0.36,accuracy:0.00001)
            XCTAssertTrue(workspace.closeLeaf(removed.wsLeafId));window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertTrue(workspace.model.root === root)
            XCTAssertEqual(root.frac,0.36,accuracy:0.00001,"root horizontal=\(horizontal), nested horizontal=\(nested)")
            let split=try XCTUnwrap(all(workspace.view).compactMap { $0 as? NSSplitView }.first)
            let dimension=horizontal ? split.bounds.width : split.bounds.height
            let first=split.arrangedSubviews[0].frame
            XCTAssertEqual(((horizontal ? first.width : first.height)+split.dividerThickness/2)/dimension,0.36,accuracy:0.002)
            XCTAssertFalse(window.isVisible)
        } }
    }
    func testTakingANestedPanePreservesItsSurvivingAncestorRatio() throws {
        for horizontal in [false,true] { for nested in [false,true] {
            let workspace=Workspace(seed:TermTab(title:"Retained",view:NSView()))
            workspace.view.frame=NSRect(x:0,y:0,width:1400,height:848)
            let window=NSWindow(contentRect:workspace.view.bounds,styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=workspace.view;defer { window.close() }
            XCTAssertTrue(workspace.splitFocused(horizontal:horizontal));XCTAssertTrue(workspace.splitFocused(horizontal:nested))
            let root=workspace.model.root,removed=try XCTUnwrap(workspace.focusedLeaf)
            root.frac=0.63;workspace.layoutNow();XCTAssertEqual(root.frac,0.63,accuracy:0.00001)
            XCTAssertTrue(workspace.takePane(removed.wsLeafId) === removed);window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertTrue(workspace.model.root === root)
            XCTAssertEqual(root.frac,0.63,accuracy:0.00001,"root horizontal=\(horizontal), nested horizontal=\(nested)")
            XCTAssertNil(removed.wsLeaf);XCTAssertNil(workspace.pages[removed.wsLeafId])
            XCTAssertFalse(window.isVisible)
        } }
    }
}
