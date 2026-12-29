import AppKit
import HarborKit
import HarborNetworkTestSupport
import CHarbor
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class CollaborationCanvasAppearanceTests:XCTestCase {
    private func render(_ canvas:CollaborationCanvas,scale:Int = 1) throws -> NSBitmapImageRep {
        let width = Int(canvas.bounds.width)*scale, height = Int(canvas.bounds.height)*scale
        let bitmap = try XCTUnwrap(UICaptureBitmap(width:width,height:height))
        bitmap.paint(canvas,in:CGRect(x:0,y:0,width:CGFloat(width),height:CGFloat(height)))
        return try XCTUnwrap(NSBitmapImageRep(data:try XCTUnwrap(bitmap.png)))
    }
    private func pixel(_ image:NSBitmapImageRep,_ x:Int,_ y:Int) -> [Int] {
        var rgba = [Int](repeating:0,count:4)
        image.getPixel(&rgba,atX:x,y:y)
        return rgba
    }
    func testDiscussionSymbolKeepsMemberCountAndSelection() throws {
        var graph = try CollaborationGraph.preset(.discussion)
        graph.works[0].position = .init(x:40,y:88)
        let canvas = CollaborationCanvas(editor:try CollaborationEditor(graph))
        canvas.frame = CGRect(x:0,y:0,width:400,height:400)
        let count = String(format:L("%d 人讨论"),3)
        let element = try XCTUnwrap(canvas.accessibilityChildren()?.first as? NSAccessibilityElement)
        XCTAssertEqual(element.accessibilityLabel(),graph.works[0].name)
        XCTAssertEqual(element.accessibilityHelp(),count)

        let normal = try render(canvas,scale:2)
        let card = pixel(normal,440,400)
        // The nodes icon has two upper circles and one centered below them.
        for (x,y) in [(387,388),(413,388),(400,413)] {
            XCTAssertEqual(pixel(normal,x,y),card)
            XCTAssertTrue((3...7).contains { pixel(normal,x+$0,y) != card })
        }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,
            location:canvas.convert(CGPoint(x:200,y:200),to:nil),modifierFlags:[],timestamp:0,
            windowNumber:0,context:nil,eventNumber:1,clickCount:0,pressure:0))
        canvas.mouseMoved(with:event)
        XCTAssertEqual(canvas.toolTip,count)
        canvas.mouseExited(with:event)
        XCTAssertNil(canvas.toolTip)
        XCTAssertTrue(element.accessibilityPerformPress())
        XCTAssertEqual(canvas.selectedWork,graph.works[0].id)
        let selected = try render(canvas,scale:2)
        XCTAssertNotEqual(pixel(normal,466,400),pixel(selected,466,400))
        XCTAssertEqual(canvas.editor.graph,graph)
    }
    func testStageDotsStayCenteredInTwentyPointTilesWhenViewportMoves() throws {
        let canvas = CollaborationCanvas(editor:try CollaborationEditor(CollaborationGraph()))
        canvas.frame = CGRect(x:0,y:0,width:240,height:200)
        for scale in [1,2] {
            let before = try render(canvas,scale:scale)
            let oldPan = canvas.viewport.pan
            canvas.zoom(0.7,at:CGPoint(x:53,y:61))
            XCTAssertNotEqual(canvas.viewport.pan,oldPan)
            let after = try render(canvas,scale:scale)
            let background = pixel(before,0,0)
            for y in [10,30,50] {
                for x in [10,30,50] {
                    let dot = pixel(before,x*scale,y*scale)
                    XCTAssertNotEqual(dot,background)
                    XCTAssertEqual(pixel(after,x*scale,y*scale),dot)
                    XCTAssertEqual(pixel(after,(x+2)*scale,y*scale),background)
                }
            }
        }
    }
}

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
        try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == id } as? T,id)
    }
    private func design(local:Bool = false) throws -> (WsTab,CollaborationWorkspace) {
        let leaf:TermTab=local ? TermTab.local(rows:24,cols:80) : WorkspacePickerTab(),tab=WsTab(leaf:leaf)
        window.appendTransferredTab(tab); tab.ws.layoutNow(); if local { leaf.startSession() }
        let controller=try tab.enableCollaboration(directory:root); pump(); controller.showDesign(); pump(); return (tab,controller)
    }
    private func press(_ id:String,_ design:CollaborationWorkspace) throws { let button:NSButton=try find(id,in:design.view); button.performClick(nil); pump() }
    private func scene(_ index:Int,_ design:CollaborationWorkspace) throws {
        let picker:ModalSegmentedControl=try find("collaboration-scenes",in:design.view)
        picker.selectedIndex=index; _=picker.sendAction(picker.action,to:picker.target); pump()
    }
    private func center(_ rect:CGRect) -> CGPoint { .init(x:rect.midX,y:rect.midY) }
    private func mouse(_ canvas:CollaborationCanvas,_ type:NSEvent.EventType,_ point:CGPoint,flags:NSEvent.ModifierFlags = []) throws {
        let event=try XCTUnwrap(NSEvent.mouseEvent(with:type,location:canvas.convert(point,to:nil),modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:canvas.window?.windowNumber ?? 0,context:nil,eventNumber:1,clickCount:1,pressure:1))
        if type == .mouseMoved { canvas.mouseMoved(with:event) }
        else if type == .leftMouseDown { canvas.mouseDown(with:event) } else if type == .leftMouseDragged { canvas.mouseDragged(with:event) } else { canvas.mouseUp(with:event) }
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
        let home=URL(fileURLWithPath:"/tmp/hb-board-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:home,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:home) }
        var status:Int32=0
        guard let fixture=hb_test_sshd_start_home(&status,home.path) else { throw XCTSkip("Isolated sshd unavailable: \(status)") }
        defer { hb_test_sshd_stop(fixture) }
        var options=hb_ssh_opts(); hb_test_sshd_options(fixture,&options)
        // Interrupt the entire SSH transport while keeping the isolated sshd alive for retry.
        let relay=Process(), control=Pipe(), relayReady=Pipe()
        relay.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        relay.standardInput=control; relay.standardOutput=relayReady
        relay.arguments=["-I","-c","""
        import select, socket, sys, threading
        def forward(client):
            with client, socket.create_connection(("127.0.0.1",int(sys.argv[1]))) as server:
                while True:
                    for src in select.select([client,server],[],[])[0]:
                        data=src.recv(65536)
                        if not data: return
                        (server if src is client else client).sendall(data)
        with socket.socket() as listener:
            listener.bind(("127.0.0.1",0))
            listener.listen()
            print(listener.getsockname()[1],flush=True)
            while True:
                if sys.stdin in select.select([listener,sys.stdin],[],[])[0]:
                    break
                with listener.accept()[0] as client, socket.create_connection(("127.0.0.1",int(sys.argv[1]))) as server:
                    while True:
                        src=select.select([sys.stdin,client,server,listener],[],[])[0][0]
                        if src is listener:
                            threading.Thread(target=forward,args=(listener.accept()[0],),daemon=True).start()
                            continue
                        if src is sys.stdin:
                            if not sys.stdin.readline():
                                sys.exit()
                            break
                        data=src.recv(65536)
                        if not data:
                            break
                        (server if src is client else client).sendall(data)
        """,String(options.target.port)]
        try relay.run()
        defer { control.fileHandleForWriting.closeFile(); if relay.isRunning { relay.terminate() }; relay.waitUntilExit() }
        let port=try XCTUnwrap(Int64(String(decoding:relayReady.fileHandleForReading.availableData,as:UTF8.self)
            .trimmingCharacters(in:.whitespacesAndNewlines)))
        let knownLine=String(cString:try XCTUnwrap(options.known_lines?[0]))
            .replacingOccurrences(of:"]:\(options.target.port) ",with:"]:\(port) ")
        let key=try XCTUnwrap(hb_obj_new("key")),host=try XCTUnwrap(hb_obj_new("host")),known=try XCTUnwrap(hb_obj_new("known"))
        defer { hb_obj_free(key); hb_obj_free(host); hb_obj_free(known) }
        hb_obj_set_str(key,"name","Board SSH fixture"); hb_obj_set_str(key,"kind","ed25519")
        XCTAssertEqual(hb_vault_create_key(Vault.shared.vault,key,options.target.privkey,nil),HB_OK)
        hb_obj_set_str(host,"name","Board SSH fixture"); hb_obj_set_str(host,"proto","ssh"); hb_obj_set_str(host,"address",options.target.host); hb_obj_set_str(host,"user",options.target.user)
        hb_obj_set_int(host,"port",port); hb_obj_set_str(host,"auth","key"); hb_obj_set_str(host,"key_id",hb_obj_id(key))
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK); hb_obj_set_str(known,"line",knownLine); XCTAssertEqual(hb_vault_put(Vault.shared.vault,known),HB_OK)
        let ids=[hb_obj_id(host).str,hb_obj_id(key).str,hb_obj_id(known).str]
        defer { ids.forEach { Vault.shared.delete($0) } }
        window.openSSH(hostId:ids[0],quickTarget:nil,title:"SSH source")
        let source=try XCTUnwrap(window.tabs.last as? WsTab),ssh=try XCTUnwrap(source.ws.focusedLeaf as? SSHTab)
        let deadline=Date(timeIntervalSinceNow:15)
        while (ssh.onboarding != nil || ssh.conn.verifiedEndpointIdentity.isEmpty),Date()<deadline { pump() }
        XCTAssertNil(ssh.onboarding); XCTAssertFalse(ssh.conn.verifiedEndpointIdentity.isEmpty)
        let identity=try XCTUnwrap(ssh.session?.inputIdentity); _=source.rename("Already renamed SSH tab")
        let workdir = home.appendingPathComponent("working tree")
        try FileManager.default.createDirectory(at:workdir,withIntermediateDirectories:false)
        let localTree = home.appendingPathComponent("local tree")
        try FileManager.default.createDirectory(at:localTree,withIntermediateDirectories:false)
        let payload = Data([0,1,2,3,255])
        let large = Data(repeating:0x7e,count:320*1024)
        try large.write(to:localTree.appendingPathComponent("large"))
        try payload.write(to:localTree.appendingPathComponent("file bin"))
        let session = try XCTUnwrap(ssh.session)
        let initialGeneration = hb_session_input_generation(session.sess)
        var finished = false
        Task { @MainActor in
            defer { finished = true }
            do {
                let link = SnapshotConnection(host:ids[0],endpoint:ssh.conn.verifiedEndpointIdentity,window:self.window)
                defer { withExtendedLifetime(link) {} }
                let transport = try await link.open()
                let job = try SnapshotHandoff(source:SnapshotEndpoint(root:localTree.path),
                    target:SnapshotEndpoint(root:workdir.path,host:ids[0],session:transport),
                    store:SnapshotStore(home.appendingPathComponent("snapshots"),secrets:snapshotTestSecrets()))
                let plan = try await job.preview()
                let token = job.store.transferID(job.target.identity,workdir.path+"/large",SnapshotStore.hash(large))
                let staging = job.store.root.appendingPathComponent("stage-"+token).path
                let remote = workdir.path+"/.harbor-"+token
                let checkpoint = SnapshotStore.hash(Data([token,staging,remote,"U"].joined(separator:"\0").utf8))
                let partial = workdir.appendingPathComponent(".harbor-resume-"+checkpoint)
                let mismatch = Data(repeating:0x55,count:65536)
                try mismatch.write(to:partial)
                try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:partial.path)
                do {
                    try await job.target.write("large",old:nil,new:plan.source["large"],store:job.store)
                    XCTFail("An invalid prefix must stop the upload")
                } catch SnapshotFailure.resumeMismatch {}
                XCTAssertEqual(try Data(contentsOf:partial),mismatch)
                XCTAssertFalse(FileManager.default.fileExists(atPath:workdir.appendingPathComponent("large").path))
                try large.prefix(65536).write(to:partial)
                try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:partial.path)
                try await job.apply(plan)
                XCTAssertEqual(job.target.resumedBytes,65536)
                XCTAssertFalse(FileManager.default.fileExists(atPath:partial.path))
                XCTAssertEqual(try Data(contentsOf:workdir.appendingPathComponent("large")),large)
                let largePath = workdir.path+"/large"
                let downloadID = job.store.transferID(job.target.identity,largePath,"download-\(large.count)")
                let saved = job.store.root.appendingPathComponent("download-"+downloadID)
                try job.store.seal(large.prefix(65536),to:saved)
                let resumed = try await job.target.read(largePath,store:job.store,size:UInt64(large.count))
                XCTAssertEqual(resumed,large)
                XCTAssertEqual(job.target.downloadResumedBytes,65536)
                XCTAssertFalse(FileManager.default.fileExists(atPath:saved.path))
                try job.store.seal(mismatch,to:saved)
                let fresh = try await job.target.read(largePath,store:job.store,size:UInt64(large.count))
                XCTAssertEqual(fresh,large)
                XCTAssertEqual(job.target.downloadResumedBytes,65536)
                XCTAssertFalse(FileManager.default.fileExists(atPath:saved.path))
                XCTAssertEqual(try Data(contentsOf:workdir.appendingPathComponent("file bin")),payload)
                XCTAssertFalse(job.target.useDelta)
                job.target.useDelta = true
                let basis = try job.store.save(large)
                var modified = large
                modified[120000] = 0
                try modified.write(to:workdir.appendingPathComponent("large"))
                let changed = try await job.target.read(largePath,store:job.store,size:UInt64(large.count),basis:basis)
                XCTAssertEqual(changed,modified)
                XCTAssertEqual(job.target.deltaReadBytes,32768)
                XCTAssertEqual(job.target.deltaReusedBytes,large.count-32768)
                let downloadCost = job.target.deltaChannelBytes
                XCTAssertLessThan(downloadCost,large.count)
                let previous = try SnapshotEntry(digest:job.store.save(modified),mode:try XCTUnwrap(plan.source["large"]?.mode))
                try await job.target.write("large",old:previous,new:plan.source["large"],store:job.store)
                XCTAssertEqual(job.target.deltaSentBytes,1)
                let uploadCost = job.target.deltaChannelBytes-downloadCost
                XCTAssertLessThan(uploadCost,large.count)
                print("Snapshot delta channel bytes download=\(downloadCost) uploadWithVerification=\(uploadCost)")
                XCTAssertEqual(try Data(contentsOf:workdir.appendingPathComponent("large")),large)
                let other = try job.store.save(Data(repeating:1,count:large.count))
                let fallback = try await job.target.read(largePath,store:job.store,size:UInt64(large.count),basis:other)
                XCTAssertEqual(fallback,large)
                XCTAssertEqual(job.target.deltaReadBytes,32768)
                let undo = try await job.preview(undo:true)
                try await job.apply(undo)
                XCTAssertFalse(FileManager.default.fileExists(atPath:workdir.appendingPathComponent("file bin").path))
            } catch { XCTFail("Snapshot SFTP: \(error)") }
        }
        let untilSnapshot = Date(timeIntervalSinceNow:15)
        while !finished,Date() < untilSnapshot { pump() }
        XCTAssertTrue(finished)
        XCTAssertEqual(initialGeneration,hb_session_input_generation(session.sess))
        func shellState(_ name:String) throws -> String {
            let path = home.appendingPathComponent(name)
            let command = "printf '%s\\n%s\\n' \"$$\" \"$PWD\" > \"$HOME/\(name)\"\n"
            hb_session_write(ssh.session?.sess,command,command.utf8.count)
            let until = Date(timeIntervalSinceNow:4)
            while Date()<until {
                if let state = try? String(contentsOf:path),state.hasSuffix("\n") { return state }
                pump()
            }
            return try String(contentsOf:path)
        }
        let cd = "cd \"$HOME/working tree\"\n"
        hb_session_write(ssh.session?.sess,cd,cd.utf8.count)
        let initialShell = try shellState("before")
        XCTAssertTrue(initialShell.hasSuffix("/working tree\n"))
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
        let prompt="printf 'Permission required\\n'\n"
        hb_session_write(ssh.session?.sess,prompt,prompt.utf8.count)
        let before=hb_session_input_generation(ssh.session?.sess)
        let until=Date(timeIntervalSinceNow:4)
        while Date()<until,design.screenStates[member.id] != .permission { pump() }
        XCTAssertEqual(design.screenStates[member.id],.permission)
        XCTAssertEqual(before,hb_session_input_generation(ssh.session?.sess))
        XCTAssertEqual(try shellState("after"),initialShell)
        XCTAssertEqual(ssh.session?.inputIdentity,identity)
        let hostStore=HostStore()
        hostStore.reload()
        let saved=try XCTUnwrap(hostStore.hosts.first { $0.id == ids[0] })
        let standby=CollaborationGraph.Member(name:"Standby")
        design.change { $0.members.append(standby) }
        let generation=hb_session_input_generation(session.sess)
        let otherTab=try design.launchSSHMember(standby.id,host:saved)
        let other=try XCTUnwrap(otherTab.ws.focusedLeaf as? SSHTab)
        let ready=Date(timeIntervalSinceNow:12)
        while (other.onboarding != nil || other.conn.verifiedEndpointIdentity.isEmpty),Date()<ready { pump() }
        XCTAssertNotNil(other.session)
        XCTAssertFalse(other.conn.verifiedEndpointIdentity.isEmpty)
        XCTAssertNotEqual(other.session?.inputIdentity,identity)
        XCTAssertTrue(other.suppressStartupSnippet)
        XCTAssertEqual(design.editor.graph.members.first { $0.id==standby.id }?.binding?.paneID,other.wsLeafId)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        XCTAssertEqual(try shellState("after-new-terminal"),initialShell)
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
        let inspector = try XCTUnwrap(scroll.superview)
        let width = design.view.bounds.width
        XCTAssertEqual(inspector.frame.maxX,width,accuracy:1)
        if width <= 1080 {
            XCTAssertEqual(design.canvas.frame.width,width,accuracy:1)
            XCTAssertEqual(inspector.frame.width,min(360,width),accuracy:1)
        } else {
            XCTAssertEqual(design.canvas.frame.maxX,inspector.frame.minX,accuracy:1)
            XCTAssertEqual(inspector.frame.width,376,accuracy:1)
        }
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
        let start=canvas.viewport.screen(.init(x:c.position.x+140,y:c.position.y+60)),end=canvas.viewport.screen(.init(x:490,y:canvas.port(a,rework:false).y))
        try mouse(canvas,.leftMouseDown,start); try mouse(canvas,.leftMouseDragged,end); try mouse(canvas,.leftMouseUp,end)
        XCTAssertEqual(Set(editor.graph.edges),Set([.init(from:a.id,to:c.id),.init(from:c.id,to:b.id)]))
        canvas.undo(nil); XCTAssertEqual(editor.graph,graph); canvas.fit(); canvas.zoom(0.7,at:.init(x:200,y:200))
        let avatar=canvas.viewport.screen(center(try XCTUnwrap(canvas.avatars(a).first?.1))),destination=canvas.viewport.screen(.init(x:840,y:85))
        try mouse(canvas,.leftMouseDown,avatar); try mouse(canvas,.leftMouseDragged,destination,flags:.option); try mouse(canvas,.leftMouseUp,destination,flags:.option)
        XCTAssertEqual(editor.graph.works[0].assignments.count,1); XCTAssertEqual(editor.graph.works[1].assignments.count,1)
        canvas.undo(nil); XCTAssertEqual(editor.graph,graph)
        try mouse(canvas,.leftMouseDown,avatar); try mouse(canvas,.leftMouseDragged,destination); try mouse(canvas,.leftMouseUp,destination)
        XCTAssertTrue(editor.graph.works[0].assignments.isEmpty); XCTAssertNil(editor.graph.works[0].leaderID)
        canvas.undo(nil); XCTAssertEqual(editor.graph,graph)
    }
    func testSelectedPassEndpointsReconnectAtZoomAndRollbackInvalidOrCancelledDrops() throws {
        var graph=CollaborationGraph()
        let a=CollaborationGraph.Work(name:"A"),b=CollaborationGraph.Work(name:"B",position:.init(x:700,y:0)),c=CollaborationGraph.Work(name:"C",position:.init(x:350,y:300))
        graph.works=[a,b,c];let original=CollaborationGraph.Edge(from:a.id,to:b.id);graph.edges=[original]
        let editor=try CollaborationEditor(graph),canvas=CollaborationCanvas(editor:editor)
        let host=NSWindow(contentRect:.init(x:0,y:0,width:1200,height:760),styleMask:[.borderless],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false;host.contentView=canvas;host.makeKeyAndOrderFront(nil);defer { host.close() }
        canvas.fit();canvas.zoom(0.7,at:.init(x:400,y:300))
        func selectOriginal() throws {
            let p=canvas.viewport.screen(.init(x:490,y:canvas.port(a,rework:false).y));try mouse(canvas,.leftMouseDown,p);try mouse(canvas,.leftMouseUp,p)
            XCTAssertEqual(canvas.selectedLink,.pass(original))
        }
        func drag(_ source:Bool,to work:CollaborationGraph.Work,cancel:Bool = false) throws {
            let points=canvas.connectionPoints(.pass(original)),point=try XCTUnwrap(source ? points.first : points.last)
            let start=canvas.viewport.screen(point),end=canvas.viewport.screen(.init(x:work.position.x+140,y:work.position.y+70))
            try mouse(canvas,.leftMouseDown,start);try mouse(canvas,.leftMouseDragged,end)
            XCTAssertEqual(editor.graph,graph,"Dragging previews without changing the durable graph")
            if cancel { canvas.cancelOperation(nil) };try mouse(canvas,.leftMouseUp,end)
        }
        try selectOriginal();try drag(false,to:c)
        XCTAssertEqual(editor.graph.edges,[.init(from:a.id,to:c.id)]);canvas.undo(nil);XCTAssertEqual(editor.graph,graph)
        XCTAssertNil(canvas.selectedLink,"Undo must not leave handles for a connection that no longer exists")
        try selectOriginal();try drag(true,to:c)
        XCTAssertEqual(editor.graph.edges,[.init(from:c.id,to:b.id)]);canvas.undo(nil);XCTAssertEqual(editor.graph,graph)
        var failures=0;canvas.onError={ _ in failures+=1 }
        try selectOriginal();try drag(false,to:a);XCTAssertEqual(failures,1);XCTAssertEqual(editor.graph,graph)
        try selectOriginal();try drag(false,to:c,cancel:true);XCTAssertEqual(editor.graph,graph)
        XCTAssertFalse(editor.canUndo,"Invalid/cancelled reconnects do not add undo entries")
    }
    func testSelectedReworkEndpointsMoveSourceOrTargetAndUndoAsOneEdit() throws {
        var graph=CollaborationGraph()
        let a=CollaborationGraph.Work(name:"A"),c=CollaborationGraph.Work(name:"C",position:.init(x:350,y:300))
        var b=CollaborationGraph.Work(name:"B",position:.init(x:700,y:0));b.reworkTarget=a.id;graph.works=[a,b,c]
        let editor=try CollaborationEditor(graph),canvas=CollaborationCanvas(editor:editor)
        let host=NSWindow(contentRect:.init(x:0,y:0,width:1200,height:760),styleMask:[.borderless],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false;host.contentView=canvas;host.makeKeyAndOrderFront(nil);defer { host.close() };canvas.fit();canvas.zoom(0.8)
        let link=CollaborationCanvas.Link.rework(b.id,a.id)
        for movingSource in [false,true] {
            let points=canvas.connectionPoints(link)
            let segment=try XCTUnwrap(zip(points,points.dropFirst()).max { hypot($0.0.x-$0.1.x,$0.0.y-$0.1.y)<hypot($1.0.x-$1.1.x,$1.0.y-$1.1.y) })
            let line=canvas.viewport.screen(.init(x:(segment.0.x+segment.1.x)/2,y:(segment.0.y+segment.1.y)/2))
            try mouse(canvas,.leftMouseDown,line);try mouse(canvas,.leftMouseUp,line);XCTAssertEqual(canvas.selectedLink,link)
            let start=canvas.viewport.screen(try XCTUnwrap(movingSource ? points.first : points.last)),target=movingSource ? c : b
            let end=canvas.viewport.screen(.init(x:target.position.x+140,y:target.position.y+70))
            try mouse(canvas,.leftMouseDown,start);try mouse(canvas,.leftMouseDragged,end);try mouse(canvas,.leftMouseUp,end)
            XCTAssertEqual(editor.graph.work(movingSource ? c.id : b.id)?.reworkTarget,movingSource ? a.id : b.id)
            if movingSource { XCTAssertNil(editor.graph.work(b.id)?.reworkTarget) }
            canvas.undo(nil);XCTAssertEqual(editor.graph,graph)
        }
    }
    func testPassReworkAndSelfReturnRoutesAvoidCardsAndFollowLiveDraggingAtZoom() throws {
        var graph=CollaborationGraph()
        let a=CollaborationGraph.Work(name:"A",position:.init(x:0,y:100))
        var b=CollaborationGraph.Work(name:"B",position:.init(x:1000,y:100))
        var blocker=CollaborationGraph.Work(name:"Obstacle",kind:.review,position:.init(x:420,y:60))
        let lower=CollaborationGraph.Work(name:"Lower obstacle",position:.init(x:980,y:420))
        let discussion=CollaborationGraph.Work(name:"Round table",kind:.discussion,position:.init(x:650,y:-360))
        b.reworkTarget=a.id;blocker.reworkTarget=blocker.id
        graph.works=[a,b,blocker,lower,discussion];let edge=CollaborationGraph.Edge(from:a.id,to:b.id);graph.edges=[edge]
        let editor=try CollaborationEditor(graph),canvas=CollaborationCanvas(editor:editor)
        let host=NSWindow(contentRect:.init(x:0,y:0,width:1200,height:760),styleMask:[.borderless],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false;host.contentView=canvas;host.makeKeyAndOrderFront(nil);defer { host.close() }
        canvas.fit();canvas.zoom(0.8,at:.init(x:450,y:250))
        func verify(_ link:CollaborationCanvas.Link,_ current:CollaborationGraph) throws -> [CGPoint] {
            let points=canvas.connectionPoints(link);XCTAssertGreaterThan(points.count,1)
            let source:UUID,target:UUID
            switch link { case .pass(let edge):source=edge.from;target=edge.to;case .rework(let from,let to):source=from;target=to }
            for (index,pair) in zip(points,points.dropFirst()).enumerated() {
                let (a,b)=pair;XCTAssertTrue(a.x==b.x || a.y==b.y)
                let count=max(1,Int(ceil(hypot(b.x-a.x,b.y-a.y))))
                for step in 0...count {
                    let t=CGFloat(step)/CGFloat(count),p=CGPoint(x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t)
                    for work in current.works where !(index==0 && work.id==source) && !(index==points.count-2 && work.id==target) {
                        XCTAssertFalse(CollaborationCanvas.rect(work).insetBy(dx:0.01,dy:0.01).contains(p),"Route crossed \(work.name) at \(p)")
                    }
                }
            }
            return points
        }
        let original=try verify(.pass(edge),graph)
        _=try verify(.pass(.init(from:discussion.id,to:b.id)),graph)
        _=try verify(.pass(.init(from:a.id,to:discussion.id)),graph)
        _=try verify(.rework(b.id,a.id),graph);_=try verify(.rework(blocker.id,blocker.id),graph)
        let start=canvas.viewport.screen(.init(x:blocker.position.x+140,y:blocker.position.y+65)),end=CGPoint(x:start.x,y:start.y+220*canvas.viewport.zoom)
        try mouse(canvas,.leftMouseDown,start);try mouse(canvas,.leftMouseDragged,end)
        XCTAssertEqual(editor.graph,graph,"Routing during a gesture does not write preview positions")
        var preview=graph;preview.works[2].position.y+=220
        let live=try verify(.pass(edge),preview);XCTAssertNotEqual(live,original)
        try mouse(canvas,.leftMouseUp,end)
        XCTAssertEqual(editor.graph.works[2].position.y,preview.works[2].position.y,accuracy:0.000001)
        preview.works[2].position.y=editor.graph.works[2].position.y
        XCTAssertEqual(editor.graph,preview)
        XCTAssertEqual(canvas.connectionPoints(.pass(edge)),live)
        canvas.undo(nil);XCTAssertEqual(editor.graph,graph);XCTAssertEqual(canvas.connectionPoints(.pass(edge)),original)
        // Select the routed detour itself, not a stale straight-line location.
        let segment=try XCTUnwrap(zip(original,original.dropFirst()).filter { abs($0.0.y-190)>1 && $0.0.y==$0.1.y }.max { abs($0.0.x-$0.1.x)<abs($1.0.x-$1.1.x) })
        let point=canvas.viewport.screen(.init(x:(segment.0.x+segment.1.x)/2,y:segment.0.y))
        try mouse(canvas,.leftMouseDown,point);try mouse(canvas,.leftMouseUp,point);XCTAssertEqual(canvas.selectedLink,.pass(edge))
    }
    func testSharedReturnLabelsKeepTargetAndBranchActionsDistinctAfterZoomAndUndo() throws {
        var graph=CollaborationGraph()
        let target=CollaborationGraph.Work(name:"Target")
        var a=CollaborationGraph.Work(name:"Source A",position:.init(x:500,y:0)),b=CollaborationGraph.Work(name:"Source B",position:.init(x:1000,y:0))
        a.reworkTarget=target.id;b.reworkTarget=target.id;graph.works=[target,a,b]
        let editor=try CollaborationEditor(graph),canvas=CollaborationCanvas(editor:editor)
        let host=NSWindow(contentRect:.init(x:0,y:0,width:1200,height:760),styleMask:[.borderless],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false;host.contentView=canvas;host.makeKeyAndOrderFront(nil);defer { host.close() }
        canvas.fit();canvas.zoom(0.75,at:.init(x:440,y:280))
        let group=try XCTUnwrap(canvas.returnGroups().first);XCTAssertEqual(canvas.returnGroups().count,1);XCTAssertEqual(group.branches.count,2)
        if let path=ProcessInfo.processInfo.environment["HARBOR_COLLAB_CAPTURE_DIR"] {
            let image=try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in:canvas.bounds));canvas.cacheDisplay(in:canvas.bounds,to:image)
            let directory=URL(fileURLWithPath:path);try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            try XCTUnwrap(image.representation(using:.png,properties:[:])).write(to:directory.appendingPathComponent("shared-returns.png"))
        }
        let center=canvas.viewport.screen(.init(x:group.labelRect.midX,y:group.labelRect.midY))
        try mouse(canvas,.leftMouseDown,center);try mouse(canvas,.leftMouseUp,center)
        XCTAssertEqual(canvas.selectedWork,target.id);XCTAssertNil(canvas.selectedLink);XCTAssertEqual(editor.graph,graph)
        let source=canvas.viewport.screen(self.center(canvas.returnSourceLabel(canvas.port(a,rework:true))))
        try mouse(canvas,.leftMouseDown,source);try mouse(canvas,.leftMouseUp,source)
        XCTAssertEqual(canvas.selectedLink,.rework(a.id,target.id));XCTAssertNil(canvas.selectedWork)
        canvas.deleteSelection();XCTAssertNil(editor.graph.work(a.id)?.reworkTarget);XCTAssertEqual(editor.graph.work(b.id)?.reworkTarget,target.id)
        XCTAssertEqual(canvas.returnGroups().first?.branches.count,1);canvas.undo(nil);XCTAssertEqual(editor.graph,graph);XCTAssertEqual(canvas.returnGroups().first?.branches.count,2)
        let elements=canvas.accessibilityChildren() as? [NSAccessibilityElement] ?? []
        let branch=try XCTUnwrap(elements.first { $0.accessibilityIdentifier()=="collaboration-return-source-"+b.id.uuidString })
        XCTAssertTrue(branch.accessibilityPerformPress());XCTAssertEqual(canvas.selectedLink,.rework(b.id,target.id))
        let destination=try XCTUnwrap(elements.first { $0.accessibilityIdentifier()=="collaboration-return-target-"+target.id.uuidString })
        XCTAssertTrue(destination.accessibilityPerformPress());XCTAssertEqual(canvas.selectedWork,target.id);XCTAssertEqual(editor.graph,graph)
        try editor.edit { graph in for i in graph.works.indices { graph.works[i].reworkTarget=nil } }
        canvas.select(nil);_=destination.accessibilityPerformPress();_=branch.accessibilityPerformPress()
        XCTAssertNil(canvas.selectedWork);XCTAssertNil(canvas.selectedLink,"Retained accessibility elements cannot select removed routes")
    }
    func testCompactWorkspaceKeepsControlsReachableWithInspectorOpen() throws {
        try checkCompactWorkspace(prefix:"")
    }
    func testCompactWorkspaceEnglishControls() throws {
        let saved = (Lang.appliedChoice,Lang.activeCode,Lang.table)
        defer { Lang.apply(saved.0.rawValue,preferredLanguages:[saved.1],enTable:saved.2) }
        let bundleRoot=Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        Lang.apply("en",bundle:try XCTUnwrap(Bundle(url:bundleRoot.appendingPathComponent("Harbor.app"))))
        XCTAssertEqual(L("查看终端"),"View terminals")
        try checkCompactWorkspace(prefix:"en-")
    }
    private func checkCompactWorkspace(prefix:String) throws {
        let (_,design)=try design()
        try scene(2,design)
        window.setContentSize(.init(width:900,height:640))
        pump()
        for inspecting in [false,true] {
            if inspecting { design.canvas.select(try XCTUnwrap(design.editor.graph.works.first?.id)); pump() }
            design.canvas.fit()
            let root=try XCTUnwrap(window.contentView)
            XCTAssertLessThanOrEqual(root.bounds.width,900)
            if inspecting {
                let close:NSButton=try find("collaboration-inspector-close",in:design.view)
                XCTAssertFalse(close.isHiddenOrHasHiddenAncestor)
                XCTAssertFalse(close.visibleRect.isEmpty)
            }
            if let path=ProcessInfo.processInfo.environment["HARBOR_COLLAB_CAPTURE_DIR"] {
                let directory=URL(fileURLWithPath:path)
                try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
                let bitmap=try XCTUnwrap(design.view.bitmapImageRepForCachingDisplay(in:design.view.bounds))
                design.view.cacheDisplay(in:design.view.bounds,to:bitmap)
                let filename=prefix+(inspecting ? "compact-inspector.png" : "compact.png")
                try XCTUnwrap(bitmap.representation(using:.png,properties:[:])).write(to:directory.appendingPathComponent(filename))
            }
            XCTAssertFalse(descendants(design.view).contains { $0.accessibilityIdentifier() == "collaboration-delivery-mode" })
            for name in ["scenes","terminal","add","next","parallel","undo","redo","arrange"] {
                let control:NSControl=try find("collaboration-"+name,in:design.view)
                XCTAssertFalse(control.isHiddenOrHasHiddenAncestor,name)
                XCTAssertTrue(control.visibleRect.insetBy(dx:-1,dy:-1).contains(control.bounds),"\(name) \(control.visibleRect) of \(control.bounds)")
                let point=control.convert(.init(x:control.bounds.midX,y:control.bounds.midY),to:root.superview)
                XCTAssertTrue(root.hitTest(point)?.isDescendant(of:control) == true,name)
            }
        }
    }
    func testMemberPoolKeepsFullHeightWithPermanentAndOverlayScrollers() throws {
        let (_,design)=try design()
        let pool=try XCTUnwrap(descendants(design.view).compactMap { $0 as? CollaborationMemberPool }.first)
        for width:CGFloat in [900,1440] {
            window.setContentSize(.init(width:width,height:740))
            for style in [NSScroller.Style.legacy,.overlay,.legacy] {
                pool.scrollerStyle=style
                pump()
                let chips=descendants(pool).compactMap { $0 as? CollaborationMemberChip }
                XCTAssertFalse(chips.isEmpty)
                XCTAssertGreaterThanOrEqual(pool.contentSize.height,34)
                for chip in chips {
                    XCTAssertEqual(chip.bounds.height,34)
                    let bounds=chip.convert(chip.bounds,to:pool.contentView)
                    XCTAssertGreaterThanOrEqual(bounds.minY,pool.contentView.bounds.minY)
                    XCTAssertLessThanOrEqual(bounds.maxY,pool.contentView.bounds.maxY)
                }
            }
        }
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
        try ThemeCapture.run(in:window,widths:[900,1440]) { name in
            let close:NSButton=try find("collaboration-inspector-close",in:design.view)
            let scroll:NSScrollView=try find("collaboration-inspector-scroll",in:design.view)
            scroll.contentView.scroll(to:.zero)
            design.canvas.fit()
            pump()
            let rect=close.convert(close.bounds,to:design.view)
            XCTAssertFalse(close.isHiddenOrHasHiddenAncestor)
            XCTAssertTrue(design.view.bounds.contains(rect))
            XCTAssertTrue(close.visibleRect.insetBy(dx:-1,dy:-1).contains(close.bounds))
            let canvas=design.canvas.convert(design.canvas.bounds,to:design.view)
            let inspector=scroll.convert(scroll.bounds,to:design.view)
            if design.view.bounds.width <= 1080 {
                XCTAssertEqual(canvas.width,design.view.bounds.width,accuracy:1)
                XCTAssertEqual(inspector.width,360,accuracy:1)
            } else {
                XCTAssertLessThanOrEqual(canvas.maxX,inspector.minX)
            }
            try ThemeCapture.snapshot(design.view,name:"canvas-inspector-"+name)
            scroll.contentView.scroll(to:.init(x:0,y:200)); pump()
            XCTAssertEqual(close.convert(close.bounds,to:design.view),rect)
        }
        design.canvas.keyDown(with:try key(design.canvas,code:53,characters:"\u{1b}")); pump(); XCTAssertNil(design.canvas.selectedWork)
    }
    func testDiscussionInlineMenusAndRoundFieldUseScaledCoordinatesAndIndependentUndo() throws {
        let (_,design)=try design(),canvas=design.canvas,id=try XCTUnwrap(design.editor.graph.works.first?.id)
        canvas.fit(); canvas.zoom(0.73,at:.init(x:250,y:200))
        let original=design.editor.graph,work=try XCTUnwrap(original.work(id))
        canvas.presentMenu={ menu,_ in menu.performActionForItem(at:CollaborationGraph.Policy.allCases.firstIndex(of:.unanimous)!) }
        var point=canvas.viewport.screen(.init(x:canvas.body(work).minX+60,y:canvas.body(work).minY+63))
        try mouse(canvas,.leftMouseDown,point)
        XCTAssertEqual(design.editor.graph.work(id)?.policy,.unanimous); XCTAssertEqual(design.board.snapshot.engine.graph.work(id)?.policy,.unanimous)
        canvas.undo(nil); XCTAssertEqual(design.editor.graph,original)
        canvas.presentMenu={ menu,_ in menu.performActionForItem(at:1) }
        point=canvas.viewport.screen(.init(x:canvas.body(work).minX+60,y:canvas.body(work).minY+85)); try mouse(canvas,.leftMouseDown,point)
        XCTAssertEqual(design.editor.graph.work(id)?.leaderID,work.assignments.first?.memberID)
        canvas.undo(nil); XCTAssertEqual(design.editor.graph,original)
        point=canvas.viewport.screen(.init(x:canvas.body(work).minX+178,y:canvas.body(work).minY+63)); try mouse(canvas,.leftMouseDown,point)
        let field:NSTextField=try find("collaboration-inline-edit",in:canvas)
        XCTAssertTrue(field.frame.contains(point))
        canvas.zoom(1.35,at:.zero)
        XCTAssertTrue(field.frame.contains(canvas.viewport.screen(.init(x:canvas.body(work).minX+178,y:canvas.body(work).minY+63))))
        canvas.fit()
        XCTAssertTrue(field.frame.contains(canvas.viewport.screen(.init(x:canvas.body(work).minX+178,y:canvas.body(work).minY+63))))
        XCTAssertFalse(field.isBezeled); let editor=try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("5",replacementRange:NSRange(location:0,length:editor.string.utf16.count)); window.makeFirstResponder(canvas); pump()
        XCTAssertEqual(design.editor.graph.work(id)?.roundLimit,5)
        canvas.undo(nil); XCTAssertEqual(design.editor.graph,original)
    }
    func testScenarioSwitchFinishesRoundEditInOriginalGraph() throws {
        let (_,design)=try design(),canvas=design.canvas
        let scenes:ModalSegmentedControl=try find("collaboration-scenes",in:design.view)
        let original=scenes.selectedIndex
        let work=try XCTUnwrap(design.editor.graph.works.first)
        canvas.fit()
        try mouse(canvas,.leftMouseDown,canvas.viewport.screen(.init(x:canvas.body(work).minX+178,y:canvas.body(work).minY+63)))
        let field:NSTextField=try find("collaboration-inline-edit",in:canvas)
        let input=try XCTUnwrap(field.currentEditor() as? NSTextView)
        input.insertText("5",replacementRange:NSRange(location:0,length:input.string.utf16.count))
        scenes.selectedIndex=(original+1)%CollaborationGraph.Scenario.allCases.count
        XCTAssertTrue(scenes.sendAction(scenes.action,to:scenes.target))
        XCTAssertNotEqual(scenes.selectedIndex,original)
        XCTAssertNil(field.superview)
        scenes.selectedIndex=original
        XCTAssertTrue(scenes.sendAction(scenes.action,to:scenes.target))
        XCTAssertEqual(design.editor.graph.work(work.id)?.roundLimit,5)
        XCTAssertEqual(design.board.snapshot.engine.graph,design.editor.graph)
    }
    func testDenseOpposingDependenciesKeepSeparateVerticalLanes() throws {
        var graph=CollaborationGraph()
        for row in 0..<4 {
            graph.works.append(.init(name:"Source \(row)",position:.init(x:0,y:Double(row*240))))
            graph.works.append(.init(name:"Target \(row)",position:.init(x:840,y:Double(row*240))))
        }
        for row in 0..<4 {
            graph.edges.append(.init(from:graph.works[2*row].id,to:graph.works[7-2*row].id))
        }
        let editor=try CollaborationEditor(graph),canvas=CollaborationCanvas(editor:editor)
        let host=NSWindow(contentRect:.init(x:0,y:0,width:1100,height:750),styleMask:[.borderless],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false; host.contentView=canvas; host.makeKeyAndOrderFront(nil)
        defer { host.close() }
        canvas.fit()
        try ThemeCapture.snapshot(canvas,name:"dense-links")
        var lanes=Set<CGFloat>()
        var rows:[CGFloat:[ClosedRange<CGFloat>]]=[:]
        for edge in graph.edges {
            let path=canvas.connectionPoints(.pass(edge))
            for (a,b) in zip(path,path.dropFirst()) where a.y == b.y {
                let range=min(a.x,b.x)...max(a.x,b.x)
                XCTAssertFalse(rows[a.y,default:[]].contains { $0.overlaps(range) })
                rows[a.y,default:[]].append(range)
            }
            let vertical=try XCTUnwrap(zip(path,path.dropFirst()).first { $0.x == $1.x })
            XCTAssertTrue(lanes.insert(vertical.0.x).inserted)
            let center=canvas.viewport.screen(.init(x:vertical.0.x,y:(vertical.0.y+vertical.1.y)/2))
            try mouse(canvas,.leftMouseDown,center); try mouse(canvas,.leftMouseUp,center)
            XCTAssertEqual(canvas.selectedLink,.pass(edge))
            canvas.select(nil)
        }
    }
    func testCrossingDependencySelectionFollowsNearestStrokeAtZoom() throws {
        var graph=CollaborationGraph()
        let a=CollaborationGraph.Work(name:"A",position:.init(x:0,y:300))
        let b=CollaborationGraph.Work(name:"B",position:.init(x:900,y:300))
        let c=CollaborationGraph.Work(name:"C",position:.init(x:0,y:0))
        let d=CollaborationGraph.Work(name:"D",position:.init(x:900,y:600))
        let horizontal=CollaborationGraph.Edge(from:a.id,to:b.id)
        let crossing=CollaborationGraph.Edge(from:c.id,to:d.id)
        graph.works=[a,b,c,d]; graph.edges=[horizontal,crossing]
        let editor=try CollaborationEditor(graph),canvas=CollaborationCanvas(editor:editor)
        let host=NSWindow(contentRect:.init(x:0,y:0,width:1100,height:750),styleMask:[.borderless],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false; host.contentView=canvas; host.makeKeyAndOrderFront(nil)
        defer { host.close() }
        let line=canvas.connectionPoints(.pass(horizontal))
        let path=canvas.connectionPoints(.pass(crossing))
        let vertical=try XCTUnwrap(zip(path,path.dropFirst()).first { $0.x == $1.x && $0.y < line[0].y && $1.y > line[0].y })
        for scale:CGFloat in [0.55,1.3] {
            canvas.fit(); canvas.zoom(scale)
            let center=canvas.viewport.screen(.init(x:vertical.0.x,y:line[0].y))
            let near=CGPoint(x:center.x+4,y:center.y)
            try mouse(canvas,.leftMouseDown,near); try mouse(canvas,.leftMouseUp,near)
            XCTAssertEqual(canvas.selectedLink,.pass(horizontal))
            canvas.keyDown(with:try key(canvas,code:51,characters:"\u{7f}"))
            XCTAssertEqual(editor.graph.edges,[crossing])
            canvas.undo(nil)
            XCTAssertEqual(editor.graph,graph)
            try mouse(canvas,.leftMouseDown,center); try mouse(canvas,.leftMouseUp,center)
            XCTAssertEqual(canvas.selectedLink,.pass(crossing))
            canvas.select(nil)
        }
    }
    func testWheelZoomKeepsAnchorAndReviewDragPreservesDuty() throws {
        var graph=CollaborationGraph()
        let member=CollaborationGraph.Member(name:"Judge")
        var a=CollaborationGraph.Work(name:"A",kind:.review,position:.init(x:0,y:0))
        let b=CollaborationGraph.Work(name:"B",kind:.review,position:.init(x:360,y:0))
        a.assignments=[.init(memberID:member.id,duty:.onDemand,role:.adjudication,prompt:"Judge draft")]
        graph.members=[member]; graph.works=[a,b]
        let editor=try CollaborationEditor(graph),canvas=CollaborationCanvas(editor:editor)
        let host=NSWindow(contentRect:.init(x:0,y:0,width:1050,height:610),styleMask:[.borderless],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false; host.contentView=canvas; host.makeKeyAndOrderFront(nil)
        defer { host.close() }
        canvas.fit()
        let event=try XCTUnwrap(NSEvent(cgEvent:try XCTUnwrap(CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:15,wheel2:0,wheel3:0))))
        let anchor=canvas.convert(event.locationInWindow,from:nil)
        let before=canvas.viewport.world(anchor),zoom=canvas.viewport.zoom
        canvas.scrollWheel(with:event)
        XCTAssertNotEqual(canvas.viewport.zoom,zoom)
        XCTAssertEqual(canvas.viewport.world(anchor).x,before.x,accuracy:0.001)
        XCTAssertEqual(canvas.viewport.world(anchor).y,before.y,accuracy:0.001)
        canvas.fit(); canvas.zoom(0.8)
        let start=canvas.viewport.screen(center(try XCTUnwrap(canvas.avatars(a).first?.1)))
        let end=canvas.viewport.screen(.init(x:450,y:60))
        let same=canvas.viewport.screen(.init(x:110,y:60))
        try mouse(canvas,.leftMouseDown,start)
        try mouse(canvas,.leftMouseDragged,same)
        try mouse(canvas,.leftMouseUp,same)
        XCTAssertEqual(editor.graph,graph)
        for copy in [true,false] {
            try mouse(canvas,.leftMouseDown,start)
            try mouse(canvas,.leftMouseDragged,end)
            try mouse(canvas,.leftMouseUp,end,flags:copy ? [.option] : [])
            XCTAssertEqual(editor.graph.work(b.id)?.assignments,a.assignments)
            XCTAssertEqual(editor.graph.work(a.id)?.assignments,copy ? a.assignments : [])
            canvas.undo(nil)
            XCTAssertEqual(editor.graph,graph)
        }
    }
    func testAvatarRemovalOnlyAffectsHoveredAssignmentAtZoom() throws {
        var graph=CollaborationGraph()
        let member=CollaborationGraph.Member(name:"Shared")
        var a=CollaborationGraph.Work(name:"A",position:.init(x:0,y:0))
        var b=CollaborationGraph.Work(name:"B",position:.init(x:360,y:0))
        a.assignments=[.init(memberID:member.id,role:.frontend,prompt:"A draft")]
        b.assignments=[.init(memberID:member.id,role:.backend,prompt:"B draft")]
        graph.members=[member]; graph.works=[a,b]
        let editor=try CollaborationEditor(graph),canvas=CollaborationCanvas(editor:editor)
        let host=NSWindow(contentRect:.init(x:0,y:0,width:1050,height:610),styleMask:[.borderless],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false; host.contentView=canvas; host.makeKeyAndOrderFront(nil)
        defer { host.close() }
        canvas.fit(); canvas.zoom(0.75)
        let avatar = try XCTUnwrap(canvas.avatars(a).first?.1)
        let hovered = canvas.viewport.screen(center(avatar))
        let close = canvas.viewport.screen(center(canvas.closeRect(avatar)))
        let other = canvas.viewport.screen(center(canvas.closeRect(try XCTUnwrap(canvas.avatars(b).first?.1))))
        func click(_ location:CGPoint) throws {
            try mouse(canvas,.leftMouseDown,location)
            try mouse(canvas,.leftMouseUp,location)
        }
        try mouse(canvas,.mouseMoved,hovered)
        XCTAssertEqual(canvas.toolTip,member.name)
        try click(other)
        XCTAssertEqual(editor.graph.work(b.id)?.assignments,b.assignments)
        try mouse(canvas,.mouseMoved,hovered)
        try mouse(canvas,.mouseMoved,close)
        try click(close)
        XCTAssertTrue(editor.graph.work(a.id)?.assignments.isEmpty == true)
        XCTAssertEqual(editor.graph.work(b.id)?.assignments,b.assignments)
        XCTAssertNil(canvas.toolTip)
        canvas.undo(nil)
        XCTAssertEqual(editor.graph,graph)
    }
    func testMemberPoolDropReusesIdentityAndTargetRoleWithoutDuplicatingOrLosingUndo() throws {
        var graph=CollaborationGraph(),source=CollaborationGraph.Work(name:"Source"),target=CollaborationGraph.Work(name:"Target",position:.init(x:700,y:0))
        let member=CollaborationGraph.Member(name:"Five character name",binding:.init(tabID:UUID(),paneID:UUID())),other=CollaborationGraph.Member(name:"Existing target member")
        source.assignments=[.init(memberID:member.id,role:.frontend,prompt:"Existing source draft")]
        target.assignments=[.init(memberID:other.id,role:.backend,prompt:"Other member's independent draft")]
        graph.members=[member,other]; graph.works=[source,target]
        let editor=try CollaborationEditor(graph),canvas=CollaborationCanvas(editor:editor),host=NSWindow(contentRect:.init(x:0,y:0,width:1100,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false; host.contentView=canvas; host.makeKeyAndOrderFront(nil); defer { host.close() }
        canvas.fit(); canvas.zoom(0.7,at:.init(x:200,y:200))
        let point=canvas.viewport.screen(.init(x:target.position.x+100,y:target.position.y+80)),payload=try JSONEncoder().encode(CollaborationMemberDrag(channel:graph.id,member:member.id))
        XCTAssertTrue(canvas.receiveMember(payload,at:point)); XCTAssertTrue(canvas.receiveMember(payload,at:point))
        XCTAssertEqual(editor.graph.members,graph.members); XCTAssertEqual(editor.graph.work(source.id),source)
        let assigned=try XCTUnwrap(editor.graph.work(target.id)?.assignments.first { $0.memberID == member.id })
        XCTAssertEqual(assigned.role,.backend); XCTAssertEqual(assigned.prompt,CollaborationGraph.Role.backend.defaultPrompt)
        canvas.undo(nil); XCTAssertEqual(editor.graph,graph,"Duplicate drops must not add a second undo operation")
        XCTAssertFalse(canvas.receiveMember(try JSONEncoder().encode(CollaborationMemberDrag(channel:UUID(),member:member.id)),at:point))
        XCTAssertFalse(canvas.receiveMember(Data(repeating:0,count:1025),at:point)); XCTAssertEqual(editor.graph,graph)
        let number=canvas.viewport.screen(.init(x:target.position.x+40,y:target.position.y+84)); try mouse(canvas,.leftMouseDown,number)
        let field:NSTextField=try find("collaboration-inline-edit",in:canvas),input=try XCTUnwrap(field.currentEditor() as? NSTextView)
        input.insertText("2",replacementRange:NSRange(location:0,length:input.string.utf16.count)); host.makeFirstResponder(canvas)
        XCTAssertEqual(editor.graph.work(target.id)?.concurrency,2); canvas.undo(nil); XCTAssertEqual(editor.graph,graph)
    }
    func testReturnDirectionMotionStopsForReducedMotionHiddenAndDetachedCanvases() throws {
        let prior=ViewEntrance.devReduceMotion; defer { ViewEntrance.devReduceMotion=prior }
        var graph=CollaborationGraph(),work=CollaborationGraph.Work(name:"Return route"); work.reworkTarget=work.id; graph.works=[work]
        let canvas=CollaborationCanvas(editor:try CollaborationEditor(graph)),host=NSWindow(contentRect:.init(x:0,y:0,width:800,height:600),styleMask:[.borderless],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false; host.contentView=canvas; host.makeKeyAndOrderFront(nil); defer { host.close() }
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        ViewEntrance.devReduceMotion=false; canvas.fit(); canvas.updateReturnMotion()
        XCTAssertFalse(canvas.returnMotionActive)
        canvas.select(work.id)
        XCTAssertEqual(canvas.returnMotionActive,!ViewEntrance.reduceMotion && host.occlusionState.contains(.visible))
        ViewEntrance.devReduceMotion=true
        NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        XCTAssertFalse(canvas.returnMotionActive)
        ViewEntrance.devReduceMotion=false; canvas.updateReturnMotion()
        canvas.isHidden=true; canvas.updateReturnMotion(); XCTAssertFalse(canvas.returnMotionActive)
        canvas.isHidden=false; canvas.updateReturnMotion(); host.contentView=nil; XCTAssertFalse(canvas.returnMotionActive)
    }
}
