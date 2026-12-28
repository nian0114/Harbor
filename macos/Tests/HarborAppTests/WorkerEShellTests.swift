import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkerEShellTests: XCTestCase {
    private func find<T:NSView>(_ root:NSView,_ id:String) throws -> T {
        func search(_ view:NSView) -> T? {
            if view.accessibilityIdentifier() == id { return view as? T }
            for child in view.subviews { if let result=search(child) { return result } }
            return nil
        }
        return try XCTUnwrap(search(root),id)
    }
    private func fixture(_ leaves:[TermTab],_ run:(WsTab,CollaborationWorkspace)throws->Void) throws {
        _ = NSApplication.shared
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tab=WsTab(leaves:leaves)
        defer { tab.kill(); try? FileManager.default.removeItem(at:directory) }
        tab.view.frame=NSRect(x:0,y:0,width:1250,height:750)
        let design=try tab.enableCollaboration(directory:directory)
        tab.ws.layoutNow()
        try run(tab,design)
    }
    func testHeadingAndInspectorResizeWithoutReplacingMemberSelection() throws {
        try fixture([WorkspacePickerTab()]) { tab,design in
            let heading:NSStackView=try find(tab.view,"collaboration-heading")
            let labels=heading.arrangedSubviews.compactMap { $0 as? NSTextField }
            XCTAssertEqual(labels.compactMap { $0.font?.pointSize },[14.5,11])
            XCTAssertTrue(labels.allSatisfy { $0.maximumNumberOfLines == 1 && $0.lineBreakMode == .byTruncatingTail })
            let chip:CollaborationMemberChip=try find(tab.view,"collaboration-member-"+design.editor.graph.members[0].id.uuidString)
            chip.performClick(nil)
            let inspector:NSStackView=try find(tab.view,"collaboration-inspector")
            for width:CGFloat in [1081,1080,900,1240] {
                tab.view.frame.size.width=width; tab.ws.layoutNow()
                XCTAssertFalse(inspector.isHidden)
                XCTAssertEqual(inspector.frame.width,width<=1080 ? 360 : 376,accuracy:1)
                XCTAssertEqual(design.canvas.frame.width,width<=1080 ? width : width-376,accuracy:1)
                XCTAssertLessThan(inspector.layer?.shadowOffset.width ?? 0,0)
                XCTAssertEqual(chip.style,.primary)
            }
            design.canvas.select(nil); tab.ws.layoutNow()
            XCTAssertTrue(inspector.isHidden)
            XCTAssertEqual(design.canvas.frame.width,1240,accuracy:1)
        }
    }
}
