import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkerEShellTests: XCTestCase {
    override func setUpWithError() throws {
        let env=ProcessInfo.processInfo.environment
        guard env["HARBOR_DEK_FILE"] == "1",env["HARBOR_DATA_DIR"]?.isEmpty == false else {
            throw XCTSkip("Requires an isolated test Vault")
        }
        _ = NSApplication.shared
    }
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
    func testMinimizeRetainsSessionsAndRestoresTheSameSplitTree() throws {
        let leaves=[TermTab.local(rows:24,cols:80),TermTab.local(rows:24,cols:80)]
        try fixture(leaves) { tab,design in
            leaves.forEach { $0.startSession() }
            let sessions=try leaves.map { try XCTUnwrap($0.session) }
            let tree=tab.ws.model.root
            tree.frac=0.36; design.showTerminal(); tab.ws.layoutNow()
            for leaf in leaves {
                let pane=try XCTUnwrap(leaf.view.superview as? WorkspacePaneView)
                let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0))
                pane.mouseEntered(with:event); pane.layoutSubtreeIfNeeded()
                let button:WorkspacePaneAction=try find(pane,"pane-minimize")
                XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
                let group=try XCTUnwrap(pane.actionGroup)
                let gradient=try XCTUnwrap(group.layer?.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
                XCTAssertEqual(gradient.locations,[0,0.28]); XCTAssertLessThan(gradient.frame.minX,0)
                XCTAssertEqual(group.spacing,10)
                button.performClick(nil)
                XCTAssertTrue(sessions.allSatisfy { $0.alive })
                XCTAssertFalse(tab.ws.focusedLeaf === leaf)
            }
            XCTAssertNil(tab.ws.focusedLeaf)
            let stage:CollaborationEmptyStage=try find(tab.view,"collaboration-empty-stage")
            XCTAssertEqual(stage.frame.minX,8,accuracy:0.5)
            XCTAssertEqual(stage.primary.titleText,L("恢复成员"))
            stage.primary.performClick(nil)
            XCTAssertTrue(tree === tab.ws.model.root); XCTAssertEqual(tree.frac,0.36)
            XCTAssertNotNil(tab.ws.focusedLeaf)
            for (leaf,session) in zip(leaves,sessions) {
                XCTAssertTrue(leaf.session === session && session.alive)
                XCTAssertTrue(leaf.view.isDescendant(of:tab.view))
            }
        }
    }
    func testEmptyCollaborationOffersAddWithoutStartingPicker() throws {
        let picker=WorkspacePickerTab()
        try fixture([picker]) { tab,design in
            design.showTerminal(); tab.ws.layoutNow()
            let stage:CollaborationEmptyStage=try find(tab.view,"collaboration-empty-stage")
            XCTAssertTrue(picker.view.isHiddenOrHasHiddenAncestor)
            let before=design.editor.graph.members.count
            stage.primary.performClick(nil)
            XCTAssertEqual(design.editor.graph.members.count,before+1)
            XCTAssertFalse(design.view.isHidden); XCTAssertNil(picker.session)
        }
    }
}
