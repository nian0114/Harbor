import AppKit
import CHarbor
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
            let scenes:ModalSegmentedControl=try find(tab.view,"collaboration-scenes")
            let buttons=scenes.subviews.compactMap { $0 as? HBtn }
            XCTAssertEqual(buttons.map { $0.titleText },CollaborationGraph.Scenario.allCases.map(\.localizedTitle))
            XCTAssertEqual(scenes.layer?.backgroundColor,Theme.color("surface-3").cgColor)
            XCTAssertTrue(buttons.allSatisfy { $0.style == .ghost })
            let chip:CollaborationMemberChip=try find(tab.view,"collaboration-member-"+design.editor.graph.members[0].id.uuidString)
            chip.performClick(nil)
            let inspector:NSStackView=try find(tab.view,"collaboration-inspector")
            for width:CGFloat in [1081,1080,900,1260,1400,1240] {
                tab.view.frame.size.width=width; tab.ws.layoutNow()
                for label in labels {
                    XCTAssertGreaterThanOrEqual(label.alignmentRect(forFrame:label.frame).width,
                                                ceil(label.attributedStringValue.size().width))
                }
                XCTAssertGreaterThanOrEqual(scenes.frame.width,scenes.intrinsicContentSize.width)
                let terminal=design.terminalButton
                XCTAssertEqual(terminal.convert(terminal.bounds,to:design.view).maxX,design.view.bounds.width-14,accuracy:1)
                XCTAssertEqual(heading.frame.maxX+6,scenes.frame.minX,accuracy:1)
                XCTAssertEqual(scenes.frame.maxX+6,terminal.frame.minX,accuracy:1)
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
    func testLongHeadingAndScrollingRosterKeepTheirControls() throws {
        try fixture([WorkspacePickerTab()]) { tab,design in
            design.change { graph in
                for index in 1...12 { graph.members.append(.init(name:"Roster-"+String(index))) }
            }
            let heading:NSStackView=try find(tab.view,"collaboration-heading")
            let title=try XCTUnwrap(heading.arrangedSubviews.first as? NSTextField)
            let long=String(repeating:"Plan the work ",count:30)
            title.stringValue=long
            let scenes:ModalSegmentedControl=try find(tab.view,"collaboration-scenes")
            let pool=try XCTUnwrap(tab.view.findPage(CollaborationMemberPool.self))
            let roster=try XCTUnwrap(pool.superview as? NSStackView)
            XCTAssertEqual(roster.spacing,14); XCTAssertEqual(roster.edgeInsets.left,18); XCTAssertEqual(roster.edgeInsets.top,8)
            let chip:CollaborationMemberChip=try find(pool,"collaboration-member-"+design.editor.graph.members.last!.id.uuidString)
            tab.view.frame.size.width=900
            for style in [NSScroller.Style.overlay,.legacy] {
                pool.scrollerStyle=style; tab.ws.layoutNow()
                XCTAssertEqual(title.stringValue,long)
                XCTAssertLessThan(title.frame.width,title.intrinsicContentSize.width)
                XCTAssertGreaterThan(title.frame.width,20); XCTAssertLessThanOrEqual(heading.frame.maxX,scenes.frame.minX)
                XCTAssertGreaterThan(pool.documentView!.bounds.width,pool.contentSize.width)
                XCTAssertGreaterThanOrEqual(pool.contentSize.height,34)
                chip.scrollToVisible(chip.bounds)
                XCTAssertFalse(chip.visibleRect.isEmpty)
            }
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
    func testBoardDockOverlayMentionsAndPostingDoNotWriteToPTY() throws {
        let leaf=TermTab.local(rows:24,cols:80)
        try fixture([leaf]) { tab,design in
            let window=NSWindow(contentRect:tab.view.frame,styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false; window.contentView=tab.view
            defer { window.close() }
            leaf.startSession()
            let session=try XCTUnwrap(leaf.session)
            design.change { graph in
                graph.members[0].binding = .init(tabID:tab.id,paneID:leaf.wsLeafId)
                for index in 1...10 { graph.members.append(.init(name:"Tester-"+String(index))) }
            }
            design.showTerminal(); tab.ws.layoutNow()
            let drawer=design.drawer, original=leaf.view.frame.width
            let toggle:WorkspaceStatusButton=try find(tab.view,"workspace-board")
            toggle.performClick(nil); tab.ws.layoutNow()
            XCTAssertFalse(drawer.isHidden)
            XCTAssertEqual(drawer.frame.width,380,accuracy:1)
            XCTAssertEqual(leaf.view.frame.width,original,accuracy:1)
            let pin:HBtn=try find(drawer,"board-pin")
            pin.performClick(nil); tab.ws.layoutNow()
            XCTAssertEqual(drawer.frame.width,332,accuracy:1)
            XCTAssertEqual(leaf.view.frame.width,original-332,accuracy:1)
            window.setContentSize(NSSize(width:800,height:750)); tab.ws.layoutNow()
            XCTAssertEqual(drawer.frame.width,272,accuracy:1)
            pin.performClick(nil); tab.ws.layoutNow()
            XCTAssertEqual(drawer.frame.width,336,accuracy:1)
            let input:NSTextView=try find(drawer,"board-composer")
            let feed:NSTextView=try find(drawer,"board-feed")
            let suggestions:NSTableView=try find(drawer,"board-mentions")
            XCTAssertFalse(feed.isEditable); XCTAssertTrue(feed.isSelectable)
            XCTAssertTrue(window.makeFirstResponder(input)); XCTAssertFalse(window.isVisible)
            let graph=design.board.snapshot.engine.graph
            let author=try design.board.register(member:graph.members[0].id,process:UUID())
            let proposal=BoardPost(channel:graph.id,workID:graph.works[0].id,round:1,kind:.propose,summary:"Test activity")
            try design.board.post(proposal,credential:author,at:Date())
            design.synchronizeLocalRuntime(); tab.ws.layoutNow()
            XCTAssertTrue(feed.string.contains("Test activity"))
            XCTAssertGreaterThan(feed.frame.width,100); XCTAssertGreaterThan(input.frame.width,100)
            let before=design.board.snapshot, generation=hb_session_input_generation(session.sess)
            input.insertText("🦀 @",replacementRange:input.selectedRange()); tab.ws.layoutNow()
            XCTAssertFalse(suggestions.isHiddenOrHasHiddenAncestor)
            XCTAssertEqual(suggestions.numberOfRows,before.engine.graph.members.count+1)
            XCTAssertEqual(suggestions.enclosingScrollView?.frame.height,210)
            func command(_ selector:Selector) { XCTAssertTrue(drawer.textView(input,doCommandBy:selector)) }
            command(#selector(NSResponder.moveUp(_:)))
            XCTAssertEqual(suggestions.selectedRow,suggestions.numberOfRows-1)
            command(#selector(NSResponder.moveDown(_:)))
            command(#selector(NSResponder.insertNewline(_:)))
            XCTAssertEqual(input.string,"🦀 @all ")
            XCTAssertNil(design.board.snapshot.ownerNotes)
            input.insertText("@",replacementRange:input.selectedRange())
            command(#selector(NSResponder.cancelOperation(_:)))
            XCTAssertTrue(suggestions.isHiddenOrHasHiddenAncestor)
            input.insertText("Tester-9",replacementRange:input.selectedRange())
            XCTAssertEqual(suggestions.numberOfRows,1)
            command(#selector(NSResponder.insertNewline(_:)))
            input.insertText("hello",replacementRange:input.selectedRange())
            command(#selector(NSResponder.insertNewline(_:)))
            let state=design.board.snapshot
            XCTAssertEqual(state.ownerNotes?.last?.text,"🦀 @all @Tester-9 hello")
            XCTAssertTrue(feed.string.contains("@Tester-9 hello")); XCTAssertTrue(input.string.isEmpty)
            XCTAssertEqual(state.engine,before.engine); XCTAssertEqual(state.messages,before.messages)
            XCTAssertEqual(state.availability,before.availability); XCTAssertEqual(state.automatic,before.automatic)
            XCTAssertEqual(hb_session_input_generation(session.sess),generation)
            XCTAssertTrue(session.alive)
            input.insertText("draft",replacementRange:input.selectedRange())
            let close:HBtn=try find(drawer,"board-close")
            close.performClick(nil); XCTAssertTrue(drawer.isHidden)
            toggle.performClick(nil); XCTAssertEqual(input.string,"draft")
            XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        }
    }
    func testBoardNotesValidateAndSurviveReopenWithoutAgentDeliveries() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let graph=try CollaborationGraph.preset(.discussion)
        let board=try CollaborationBoard(directory:directory,initialGraph:graph)
        XCTAssertThrowsError(try board.addOwnerNote("   "))
        XCTAssertThrowsError(try board.addOwnerNote(String(repeating:"a",count:4097)))
        try board.addOwnerNote("@all hello")
        board.close()
        XCTAssertThrowsError(try board.addOwnerNote("closed"))
        let reopened=try CollaborationBoard(directory:directory,initialGraph:graph)
        defer { reopened.close() }
        XCTAssertEqual(reopened.snapshot.ownerNotes?.map { $0.text },["@all hello"])
        XCTAssertTrue(reopened.snapshot.messages.isEmpty)
    }
}
