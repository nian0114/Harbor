import AppKit
import XCTest
@testable import Harbor

final class AssistViewportTests: XCTestCase {
    func testAssistPreservesLeafIdentityAndFocusOnResize() {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let first = TermTab(title:"first",view:NSView()), second = TermTab(title:"second",view:NSView())
        let workspace = Workspace(seed:first); workspace.addPane(second)
        workspace.view.frame = window.contentView!.bounds; workspace.view.autoresizingMask = [.width,.height]
        window.contentView!.addSubview(workspace.view)
        let focused = workspace.focusedLeaf
        for width:CGFloat in [900,901,640,1400] {
            workspace.setAssist(true)
            window.setContentSize(NSSize(width:width,height:480)); workspace.layoutNow()
            XCTAssertTrue(workspace.assistOn); XCTAssertTrue(workspace.assistVisible)
            XCTAssertEqual(workspace.view.subviews.compactMap { $0 as? AssistPanel }.count,1)
            XCTAssertEqual(workspace.view.bounds.width,width,accuracy:0.5)
            XCTAssertTrue(workspace.pages[first.wsLeafId] === first)
            XCTAssertTrue(workspace.pages[second.wsLeafId] === second)
            XCTAssertTrue(workspace.focusedLeaf === focused)
        }
    }
}
