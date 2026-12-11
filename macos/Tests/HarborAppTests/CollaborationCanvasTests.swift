import AppKit
import HarborKit
import CHarbor
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class CollaborationCanvasTests:AppControllerTestCase {
    private var previous:NSApplicationDelegate?,app:App!,root:URL!
    private var window:MainWindow { app.win }
    override func setUpWithError() throws {
        try super.setUpWithError(); previous=NSApp.delegate; app=App(); app.win=MainWindow(startServices:false); NSApp.delegate=app
        root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        window.setContentSize(.init(width:1400,height:900)); window.makeKeyAndOrderFront(nil)
    }
    override func tearDownWithError() throws {
        app.mainWindows.forEach { window in window.tabs.forEach { $0.kill() }; window.close() }
        NSApp.delegate=previous; app=nil; try? FileManager.default.removeItem(at:root); try super.tearDownWithError()
    }
    private func pump() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05)); window.contentView?.layoutSubtreeIfNeeded() }
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func find<T:NSView>(_ id:String,in view:NSView,as type:T.Type = T.self) throws -> T {
        try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == id } as? T)
    }
    private func design(local:Bool = false) throws -> (WsTab,CollaborationWorkspace) {
        let leaf:TermTab=local ? TermTab.local(rows:24,cols:80) : WorkspacePickerTab(),tab=WsTab(leaf:leaf)
        window.appendTransferredTab(tab); tab.ws.layoutNow(); if local { leaf.startSession() }
        let controller=try tab.enableCollaboration(directory:root); pump(); controller.showDesign(); pump(); return (tab,controller)
    }
    private func press(_ id:String,_ design:CollaborationWorkspace) throws { let button:NSButton=try find(id,in:design.view); button.performClick(nil); pump() }
    private func scene(_ index:Int,_ design:CollaborationWorkspace) throws {
        let picker:NSSegmentedControl=try find("collaboration-scenes",in:design.view)
        picker.selectedSegment=index; _=picker.sendAction(picker.action,to:picker.target); pump()
    }
    private func mouse(_ canvas:CollaborationCanvas,_ type:NSEvent.EventType,_ point:CGPoint,flags:NSEvent.ModifierFlags = []) throws {
        let event=try XCTUnwrap(NSEvent.mouseEvent(with:type,location:canvas.convert(point,to:nil),modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:canvas.window?.windowNumber ?? 0,context:nil,eventNumber:1,clickCount:1,pressure:1))
        if type == .leftMouseDown { canvas.mouseDown(with:event) } else if type == .leftMouseDragged { canvas.mouseDragged(with:event) } else { canvas.mouseUp(with:event) }
    }
    private func key(_ canvas:CollaborationCanvas,code:UInt16,characters:String,flags:NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,windowNumber:canvas.window?.windowNumber ?? 0,context:nil,characters:characters,charactersIgnoringModifiers:characters,isARepeat:false,keyCode:code))
    }
    func testDesignSwitchKeepsOriginalLivePTYGridAndProvidesReturnEntryOnlyForCollaboration() throws {
        let (tab,design)=try design(local:true),leaf=try XCTUnwrap(tab.ws.focusedLeaf),session=try XCTUnwrap(leaf.session),identity=session.inputIdentity
        let size=leaf.term?.bounds.size
        XCTAssertTrue(session.alive); XCTAssertTrue(design.editor.graph.members.allSatisfy { $0.binding == nil })
        let button:NSButton=try find("workspace-collaboration",in:tab.view)
        XCTAssertFalse(button.isHidden)
        try press("collaboration-terminal",design)
        XCTAssertTrue(design.view.isHidden); XCTAssertEqual(leaf.session?.inputIdentity,identity); XCTAssertEqual(leaf.term?.bounds.size,size)
        button.performClick(nil); pump(); XCTAssertFalse(design.view.isHidden); XCTAssertTrue(window.firstResponder === design.canvas)
        XCTAssertEqual(leaf.session?.inputIdentity,identity)
        XCTAssertTrue(window.strip.contextEntries(for:tab).contains { $0.title == L("协作画布") })
    }
    func testClosingAndReopeningAnUnboundWorkflowKeepsItsGraphAndStartsNoProcess() throws {
        window.newCollaboration(); pump()
        let tab=try XCTUnwrap(window.tabs.last as? WsTab),design=try XCTUnwrap(tab.collaboration),workID=try XCTUnwrap(design.editor.graph.works.first?.id)
        design.change { $0.works[0].name="Persistent workflow" }
        XCTAssertEqual(tab.sessionListState,.ready); XCTAssertTrue(tab.allSessions.isEmpty)
        window.closeTabNow(window.selTab)
        XCTAssertEqual(app.closedSessions.latest?.tab.collaboration,true)
        XCTAssertTrue(window.reopenClosedTab()); pump()
        let restored=try XCTUnwrap(window.tabs[window.selTab] as? WsTab)
        XCTAssertEqual(restored.id,tab.id)
        XCTAssertEqual(restored.collaboration?.editor.graph.work(workID)?.name,"Persistent workflow")
        XCTAssertTrue(restored.allSessions.isEmpty)
    }
    func testRestoredWorkflowDefersPTYUntilTerminalViewIsExplicitlyShown() throws {
        let leaf=TermTab.local(rows:24,cols:80),tab=WsTab(leaf:leaf)
        window.appendTransferredTab(tab); tab.ws.layoutNow(); leaf.startSession()
        _=try tab.enableCollaboration(); pump()
        let original=try XCTUnwrap(leaf.session?.inputIdentity)
        window.closeTabNow(window.selTab); XCTAssertTrue(window.reopenClosedTab()); pump()
        let restored=try XCTUnwrap(window.tabs[window.selTab] as? WsTab),design=try XCTUnwrap(restored.collaboration)
        XCTAssertTrue(restored.allSessions.isEmpty)
        SessionRestoration.activateReopened(restored); XCTAssertTrue(restored.allSessions.isEmpty)
        XCTAssertEqual(SessionRestoration.connectAllWithoutInteraction(in:window),0); XCTAssertTrue(restored.allSessions.isEmpty)
        design.showTerminal(); pump()
        XCTAssertTrue(restored.ws.focusedLeaf?.session?.alive == true)
        XCTAssertNotEqual(restored.ws.focusedLeaf?.session?.inputIdentity,original)
    }
    func testAdoptingRenamedSSHReusesActualSessionAndNamesFollowTheOriginalTabBothWays() throws {
        var status:Int32=0
        guard let fixture=hb_test_sshd_start(&status) else { throw XCTSkip("Isolated sshd unavailable: \(status)") }
        defer { hb_test_sshd_stop(fixture) }
        var options=hb_ssh_opts(); hb_test_sshd_options(fixture,&options)
        let key=try XCTUnwrap(hb_obj_new("key")),host=try XCTUnwrap(hb_obj_new("host")),known=try XCTUnwrap(hb_obj_new("known"))
        defer { hb_obj_free(key); hb_obj_free(host); hb_obj_free(known) }
        hb_obj_set_str(key,"name","Board SSH fixture"); hb_obj_set_str(key,"kind","ed25519")
        XCTAssertEqual(hb_vault_create_key(Vault.shared.vault,key,options.target.privkey,nil),HB_OK)
        hb_obj_set_str(host,"name","Board SSH fixture"); hb_obj_set_str(host,"proto","ssh"); hb_obj_set_str(host,"address",options.target.host); hb_obj_set_str(host,"user",options.target.user)
        hb_obj_set_int(host,"port",Int64(options.target.port)); hb_obj_set_str(host,"auth","key"); hb_obj_set_str(host,"key_id",hb_obj_id(key))
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK); hb_obj_set_str(known,"line",options.known_lines?[0]); XCTAssertEqual(hb_vault_put(Vault.shared.vault,known),HB_OK)
        let ids=[hb_obj_id(host).str,hb_obj_id(key).str,hb_obj_id(known).str]
        defer { ids.forEach { Vault.shared.delete($0) } }
        window.openSSH(hostId:ids[0],quickTarget:nil,title:"SSH source")
        let source=try XCTUnwrap(window.tabs.last as? WsTab),ssh=try XCTUnwrap(source.ws.focusedLeaf as? SSHTab)
        let deadline=Date(timeIntervalSinceNow:15)
        while (ssh.onboarding != nil || ssh.conn.verifiedEndpointIdentity.isEmpty),Date()<deadline { pump() }
        XCTAssertNil(ssh.onboarding); XCTAssertFalse(ssh.conn.verifiedEndpointIdentity.isEmpty)
        let identity=try XCTUnwrap(ssh.session?.inputIdentity); _=source.rename("Already renamed SSH tab")
        let (_,design)=try design(); try press("collaboration-new-member",design)
        let popup:NSPopUpButton=try find("collaboration-member-binding",in:design.view)
        let index=try XCTUnwrap(popup.itemTitles.firstIndex { $0.hasPrefix(source.title+" · ") })
        popup.selectItem(at:index); _=popup.sendAction(popup.action,to:popup.target); pump()
        let member=try XCTUnwrap(design.editor.graph.members.first { $0.binding?.paneID == ssh.wsLeafId })
        XCTAssertEqual(member.name,source.title); XCTAssertEqual(ssh.session?.inputIdentity,identity)
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.agentVerified ?? false,"An ordinary SSH shell must not become a ready Agent by being adopted")
        _=source.rename("Renamed from original tab"); pump()
        XCTAssertEqual(design.editor.graph.members.first { $0.id == member.id }?.name,source.title)
        let name:NSTextField=try find("collaboration-member-name",in:design.view)
        window.makeFirstResponder(name); name.selectText(nil)
        let editor=try XCTUnwrap(name.currentEditor() as? NSTextView)
        editor.insertText("Renamed from member details",replacementRange:NSRange(location:0,length:editor.string.utf16.count))
        window.makeFirstResponder(design.canvas); pump()
        XCTAssertEqual(source.title,"Renamed from member details"); XCTAssertEqual(ssh.session?.inputIdentity,identity)
        source.kill()
    }
    func testSceneEditsPersistAcrossSwitchAndDrawerClosesWithoutLosingConfiguration() throws {
        let (_,design)=try design(); try scene(3,design); try press("collaboration-add",design)
        let id=try XCTUnwrap(design.editor.graph.works.first?.id),field:NSTextField=try find("collaboration-work-name",in:design.view)
        XCTAssertGreaterThan(field.visibleRect.height,0,"A newly opened inspector starts at the work name, not the end of the form")
        XCTAssertTrue(field.window === window); XCTAssertFalse(field.isHiddenOrHasHiddenAncestor); XCTAssertTrue(field.isEditable)
        XCTAssertTrue(window.makeFirstResponder(field)); field.selectText(nil)
        let editor=try XCTUnwrap(field.currentEditor() as? NSTextView,"frame=\(field.frame) responder=\(String(describing:window.firstResponder))"); editor.insertText("Keep this work",replacementRange:NSRange(location:0,length:editor.string.utf16.count))
        window.makeFirstResponder(design.canvas); pump()
        XCTAssertEqual(design.editor.graph.work(id)?.name,"Keep this work")
        XCTAssertEqual(design.board.snapshot.engine.graph.work(id)?.name,"Keep this work")
        let scroll:NSScrollView=try find("collaboration-inspector-scroll",in:design.view)
        XCTAssertTrue(scroll.verticalScroller is CollaborationScroller)
        XCTAssertLessThanOrEqual(design.canvas.frame.maxX,scroll.superview!.frame.minX+1)
        try press("collaboration-inspector-close",design)
        XCTAssertNil(design.canvas.selectedWork)
        design.canvas.select(id); pump(); XCTAssertNotNil(try find("collaboration-work-name",in:design.view,as:NSTextField.self))
        try scene(0,design); try scene(3,design)
        XCTAssertEqual(design.editor.graph.work(id)?.name,"Keep this work")
        let saved=design.editor.graph; try press("collaboration-undo",design); try press("collaboration-redo",design)
        XCTAssertEqual(design.editor.graph,saved)
    }
    func testTextEditorOwnsDeleteAndUndoWhileCanvasKeysOnlyAffectSelectedWork() throws {
        let (_,design)=try design(); try scene(3,design); try press("collaboration-add",design); try press("collaboration-add",design)
        let field:NSTextField=try find("collaboration-work-name",in:design.view)
        window.makeFirstResponder(field); field.selectText(nil)
        let editor=try XCTUnwrap(field.currentEditor() as? NSTextView); editor.insertText("Editing text",replacementRange:NSRange(location:0,length:editor.string.utf16.count)); editor.deleteBackward(nil)
        let undo=try key(design.canvas,code:6,characters:"z",flags:.command)
        XCTAssertFalse(design.canvas.performKeyEquivalent(with:undo))
        XCTAssertEqual(design.editor.graph.works.count,2)
        window.makeFirstResponder(design.canvas); pump()
        design.canvas.keyDown(with:try key(design.canvas,code:51,characters:"\u{7f}")); pump()
        XCTAssertEqual(design.editor.graph.works.count,1)
        XCTAssertTrue(design.canvas.performKeyEquivalent(with:undo)); pump(); XCTAssertEqual(design.editor.graph.works.count,2)
    }
    func testScaledNodeInsertionAndMemberCopyMoveEachUndoAsOneOperation() throws {
        var graph=CollaborationGraph(),a=CollaborationGraph.Work(name:"A"),b=CollaborationGraph.Work(name:"B",position:.init(x:700,y:0)),c=CollaborationGraph.Work(name:"C",position:.init(x:350,y:300))
        let member=CollaborationGraph.Member(name:"Original process member"); graph.members=[member]; a.assignments=[.init(memberID:member.id)]; a.leaderID=member.id
        graph.works=[a,b,c]; graph.edges=[.init(from:a.id,to:b.id)]
        let editor=try CollaborationEditor(graph),canvas=CollaborationCanvas(editor:editor)
        let host=NSWindow(contentRect:.init(x:0,y:0,width:1200,height:760),styleMask:[.borderless],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false; host.contentView=canvas; host.makeKeyAndOrderFront(nil); defer { host.close() }
        canvas.fit(); canvas.zoom(0.8,at:.init(x:400,y:250))
        let start=canvas.viewport.screen(.init(x:c.position.x+140,y:c.position.y+90)),end=canvas.viewport.screen(.init(x:490,y:90))
        try mouse(canvas,.leftMouseDown,start); try mouse(canvas,.leftMouseDragged,end); try mouse(canvas,.leftMouseUp,end)
        XCTAssertEqual(Set(editor.graph.edges),Set([.init(from:a.id,to:c.id),.init(from:c.id,to:b.id)]))
        canvas.undo(nil); XCTAssertEqual(editor.graph,graph); canvas.fit(); canvas.zoom(0.7,at:.init(x:200,y:200))
        let avatar=canvas.viewport.screen(.init(x:27,y:141)),destination=canvas.viewport.screen(.init(x:840,y:85))
        try mouse(canvas,.leftMouseDown,avatar); try mouse(canvas,.leftMouseDragged,destination,flags:.option); try mouse(canvas,.leftMouseUp,destination,flags:.option)
        XCTAssertEqual(editor.graph.works[0].assignments.count,1); XCTAssertEqual(editor.graph.works[1].assignments.count,1)
        canvas.undo(nil); XCTAssertEqual(editor.graph,graph)
        try mouse(canvas,.leftMouseDown,avatar); try mouse(canvas,.leftMouseDragged,destination); try mouse(canvas,.leftMouseUp,destination)
        XCTAssertTrue(editor.graph.works[0].assignments.isEmpty); XCTAssertNil(editor.graph.works[0].leaderID)
        canvas.undo(nil); XCTAssertEqual(editor.graph,graph)
    }
    func testAllSixApplicationThemesRenderWithFixedInspectorHeaderAndCenteredFit() throws {
        let (_,design)=try design(); try scene(2,design)
        let old=Theme.appThemeID,mode=Theme.mode; defer { Theme.appThemeID=old; Theme.mode=mode; Theme.reapply() }
        for skin in AppTheme.all {
            Theme.appThemeID=skin.id; Theme.mode=skin.isDark ? .dark : .light; Theme.reapply()
            window.appearance=NSAppearance(named:skin.isDark ? .darkAqua : .aqua)
            NotificationCenter.default.post(name:.init("hb.app.theme"),object:nil); pump(); design.canvas.fit()
            let bitmap=try XCTUnwrap(design.canvas.bitmapImageRepForCachingDisplay(in:design.canvas.bounds))
            design.canvas.cacheDisplay(in:design.canvas.bounds,to:bitmap)
            XCTAssertNotNil(bitmap.representation(using:.png,properties:[:]))
            XCTAssertTrue((0.22...1.8).contains(design.canvas.viewport.zoom))
            if let path=ProcessInfo.processInfo.environment["HARBOR_COLLAB_CAPTURE_DIR"] {
                let directory=URL(fileURLWithPath:path); try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
                let whole=try XCTUnwrap(design.view.bitmapImageRepForCachingDisplay(in:design.view.bounds)); design.view.cacheDisplay(in:design.view.bounds,to:whole)
                try XCTUnwrap(whole.representation(using:.png,properties:[:])).write(to:directory.appendingPathComponent(skin.id+".png"))
            }
        }
        design.canvas.select(try XCTUnwrap(design.editor.graph.works.first?.id)); pump()
        if let path=ProcessInfo.processInfo.environment["HARBOR_COLLAB_CAPTURE_DIR"] {
            let bitmap=try XCTUnwrap(design.view.bitmapImageRepForCachingDisplay(in:design.view.bounds)); design.view.cacheDisplay(in:design.view.bounds,to:bitmap)
            try XCTUnwrap(bitmap.representation(using:.png,properties:[:])).write(to:URL(fileURLWithPath:path).appendingPathComponent("inspector.png"))
        }
        let close:NSButton=try find("collaboration-inspector-close",in:design.view),scroll:NSScrollView=try find("collaboration-inspector-scroll",in:design.view)
        let rect=close.convert(close.bounds,to:design.view)
        scroll.contentView.scroll(to:.init(x:0,y:200)); pump()
        XCTAssertEqual(close.convert(close.bounds,to:design.view),rect)
        design.canvas.keyDown(with:try key(design.canvas,code:53,characters:"\u{1b}")); pump(); XCTAssertNil(design.canvas.selectedWork)
    }
}
