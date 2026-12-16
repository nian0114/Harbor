import AppKit
import HarborKit
import HarborNetworkTestSupport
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
        try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == id } as? T,id)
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
    private func cliResult(_ home:URL,_ name:String,expected:String) throws -> String {
        let path=home.appendingPathComponent(name+".result")
        let deadline=Date(timeIntervalSinceNow:25)
        while !FileManager.default.fileExists(atPath:path.path),Date()<deadline { pump() }
        let result=try String(contentsOf:path)
        XCTAssertEqual(result,expected)
        return result
    }

    private func startSSHClaude(_ executable:String,home:URL,ssh:SSHTab,launch:String,template:BoardPost) throws -> LoopbackHTTPServer {
        let scriptURL=home.appendingPathComponent("deliver.sh")
        let initial=try XCTUnwrap(template.ticketID)
        let deliveryCommand="sh "+scriptURL.path
        let client = #""$HARBOR_SSH_BOARD_PYTHON" -I "$HARBOR_SSH_BOARD_CLIENT" --socket "$HARBOR_SSH_BOARD_SOCKET""#
        let submit = client+" post"
        let readCommand="sh "+home.appendingPathComponent("read.sh").path
        let ackCommand="sh "+home.appendingPathComponent("ack.sh").path
        let readID=UUID(), ackID=UUID()
        try "\(submit) < \"$HOME/delivery.json\"\n".write(to:scriptURL,atomically:true,encoding:.utf8)
        let server=try LoopbackHTTPServer { request in
            guard request.path.hasPrefix("/v1/messages"),
                  let body=try? JSONSerialization.jsonObject(with:request.body) as? [String:Any],
                  let messages=body["messages"] as? [[String:Any]],
                  let data=try? JSONSerialization.data(withJSONObject:messages) else { return .init(status:404) }
            let prompt=String(decoding:data,as:UTF8.self)
            let answer:String
            var post=template
            var reviewID:UUID?
            var command=deliveryCommand
            let blocks=messages.flatMap { $0["content"] as? [[String:Any]] ?? [] }
            if let review=blocks.compactMap({ $0["text"] as? String }).last(where:{ $0.hasPrefix("Local review ") }) {
                let fields=review.split(separator:" ")
                guard fields.count==6,let id=UUID(uuidString:String(fields[5])),UUID(uuidString:String(fields[2])) != nil,
                      UUID(uuidString:String(fields[3])) != nil else { return .init(status:400) }
                let decision=fields[4]=="owner-corrected-delivery" ? "pass" : "fail"
                reviewID=id
                command="sh review.sh "+decision
                answer="\(fields[2]) \(fields[3]) \(decision)"
            } else if let expected=try? Data(contentsOf:home.appendingPathComponent("owner.json")),
               let task=try? JSONDecoder().decode(BoardRPCReply.self,from:expected).task,
               let current=task.ticket, let reason=task.ownerRepairReason {
                post.ticketID=current.id
                post.round=current.round
                answer=prompt.contains(current.id.uuidString) && prompt.contains(reason)
                    ? "owner-corrected-delivery" : "missing-owner-context"
            } else if let expected=try? Data(contentsOf:home.appendingPathComponent("repair.json")),
               let task=try? JSONDecoder().decode(BoardRPCReply.self,from:expected).task,
               let current=task.ticket, let feedback=task.repairMessageIDs?.first {
                post.ticketID=current.id
                post.round=current.round
                answer=prompt.contains(current.id.uuidString) && prompt.contains(feedback.uuidString) && prompt.contains("Review delivery")
                    ? "corrected-delivery" : "missing-repair-context"
            } else {
                answer=prompt.contains(initial.uuidString) ? "initial-delivery" : "missing-ticket"
            }
            var events=[
                #"{"type":"message_start","message":{"id":"msg_test","type":"message","role":"assistant","model":"claude-sonnet-4-6","content":[],"stop_reason":null,"usage":{"input_tokens":12,"output_tokens":0}}}"#,
                #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
                #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(answer)"}}"#,
                #"{"type":"content_block_stop","index":0}"#,
                #"{"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":4}}"#,
                #"{"type":"message_stop"}"#
            ]
            if answer.hasSuffix("-delivery") || reviewID != nil {
                let file=home.appendingPathComponent("delivery.json")
                let content=messages.last?["content"] as? [[String:Any]]
                let saved=try? JSONDecoder().decode(BoardPost.self,from:Data(contentsOf:file))
                let previous=reviewID ?? (saved?.ticketID==post.ticketID && saved?.summary==answer ? saved?.id : nil)
                if let previous,
                   let result=content?.last(where:{ $0["type"] as? String == "tool_result" &&
                       $0["tool_use_id"] as? String == "toolu_"+previous.uuidString }) {
                    let decoder=JSONDecoder()
                    decoder.dateDecodingStrategy = .secondsSince1970
                    guard let text=result["content"] as? String,
                          let reply=try? decoder.decode(BoardRPCReply.self,from:Data(text.utf8)),
                          reply.message?.id==previous
                    else { return .init(status:400) }
                } else {
                    if let reviewID { post.id=reviewID }
                    else {
                        struct Assignment:Decodable {
                            struct Delivery:Decodable { let command:String,read:String,ack:String,stdin:BoardPost }
                            let delivery:Delivery
                            let pendingInputIDs:[UUID]?
                        }
                        let marker="Current Harbor assignment (JSON): "
                        func assignment(_ value:Any) -> Assignment? {
                            if let items=value as? [Any] {
                                return items.reversed().lazy.compactMap(assignment).first
                            }
                            if let block=value as? [String:Any],let body=block["text"] ?? block["content"] {
                                return assignment(body)
                            }
                            guard let text=value as? String else { return nil }
                            for part in text.components(separatedBy:marker).dropFirst().reversed() {
                                guard let line=part.split(separator:"\n").first,
                                      let task=try? JSONDecoder().decode(Assignment.self,from:Data(line.utf8)),
                                      task.delivery.stdin.ticketID==post.ticketID else { continue }
                                return task
                            }
                            return nil
                        }
                        guard let task=assignment(messages),task.delivery.command==submit else { return .init(status:400) }
                        let draft=task.delivery
                        post=draft.stdin
                        post.summary=answer
                        if answer=="corrected-delivery" {
                            guard let ids=task.pendingInputIDs,ids.count==1,let id=ids.first,
                                  draft.read==client+" read <message UUID>",draft.ack==client+" ack <message UUID>"
                            else { return .init(status:400) }
                            let decoder=JSONDecoder()
                            decoder.dateDecodingStrategy = .secondsSince1970
                            for (operation,tool,key) in [("read",readCommand,readID),("ack",ackCommand,ackID)] {
                                if let result=blocks.last(where:{ $0["tool_use_id"] as? String=="toolu_"+key.uuidString }) {
                                    guard let text=result["content"] as? String,
                                          let reply=try? decoder.decode(BoardRPCReply.self,from:Data(text.utf8)),reply.ok,
                                          operation=="ack" || (reply.message?.id==id && reply.message?.summary=="Review delivery")
                                    else { return .init(status:400) }
                                    continue
                                }
                                let script=home.appendingPathComponent(operation+".sh")
                                let snapshot=operation=="ack" ? " && \(client) task \(post.workID) > \"$HOME/receipt.json\"" : ""
                                guard (try? "\(client) \(operation) \(id)\(snapshot)\n".write(to:script,atomically:true,encoding:.utf8)) != nil
                                else { return .init(status:500) }
                                command=tool
                                post.id=key
                                break
                            }
                        }
                        guard command != deliveryCommand || (try? JSONEncoder().encode(post).write(to:file,options:.atomic)) != nil
                        else { return .init(status:500) }
                    }
                    events[1] = #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_\#(post.id.uuidString)","name":"Bash","input":{}}}"#
                    events[2] = #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"command\":\"\#(command)\"}"}}"#
                    events[4] = events[4].replacingOccurrences(of:"end_turn",with:"tool_use")
                }
            }
            struct Event:Decodable { let type:String }
            let stream=events.compactMap { json -> String? in
                guard let event=try? JSONDecoder().decode(Event.self,from:Data(json.utf8)) else { return nil }
                return "event: \(event.type)\ndata: \(json)\n\n"
            }.joined()
            return .init(headers:["Content-Type":"text/event-stream"],body:Data(stream.utf8))
        }
        let script=#"""
        import json, os, pathlib, subprocess, time, signal, sys
        root=pathlib.Path.home()
        exe=(root/"cli-path").read_text()
        env=dict(HOME=str(root), CLAUDE_CONFIG_DIR=str(root), PATH=os.path.dirname(exe)+":/usr/bin:/bin",
                 CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1", ANTHROPIC_API_KEY="local-fixture",
                 ANTHROPIC_BASE_URL="\#(server.baseURL)")
        args=[exe,"-p",*sys.argv[1:],"--model","claude-sonnet-4-6","--tools","Bash",
              "--allowedTools","Bash(\#(deliveryCommand))","Bash(\#(readCommand))","Bash(\#(ackCommand))","--verbose",
              "--input-format","stream-json","--output-format","stream-json"]
        with subprocess.Popen(args,env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True) as child:
            try:
                signal.signal(signal.SIGALRM,lambda *_: sys.exit(1))
                signal.alarm(50)
                for name, trigger in (("first",None),("second","repair.json"),("third","owner.json")):
                    while trigger and not (root/trigger).exists():
                        time.sleep(.05)
                    msg=dict(type="user",message=dict(role="user",content="Harbor task"))
                    print(json.dumps(msg),file=child.stdin,flush=True)
                    for line in child.stdout:
                        event=json.loads(line)
                        if event["type"]=="result":
                            assert not event["is_error"]
                            (root/"result.tmp").write_text(event["result"])
                            (root/"result.tmp").replace(root/(name+".result"))
                            break
                    else:
                        raise RuntimeError("CLI exited before result")
            finally:
                child.terminate()
        """#
        try script.write(to:home.appendingPathComponent("runner.py"),atomically:true,encoding:.utf8)
        try executable.write(to:home.appendingPathComponent("cli-path"),atomically:true,encoding:.utf8)
        let start="(claude() { python3 -I \"$HOME/runner.py\" \"$@\"; }; \(launch)) > \"$HOME/runner.log\" 2>&1 &\n"
        hb_session_write(ssh.session?.sess,start,start.utf8.count)
        return server
    }

    func testRemoteClaudeHooksSyncLifecycleWithoutAutomaticInput() throws {
        guard let claude=ProcessInfo.processInfo.environment["HARBOR_TEST_SSH_CLAUDE"] else {
            throw XCTSkip("Set HARBOR_TEST_SSH_CLAUDE to the installed executable")
        }
        try exerciseRemoteLimit(claudePath:claude,tool:.claude)
    }
    func testRemoteCodexBatchLimitReleasesManualTicket() throws {
        guard let path=ProcessInfo.processInfo.environment["HARBOR_TEST_CODEX_PATH"] else {
            throw XCTSkip("Set HARBOR_TEST_CODEX_PATH to an isolated test PATH containing codex")
        }
        try exerciseRemoteLimit(tool:.codex,path:path)
    }
    func testRemoteOpenCodeRetryAfter() throws {
        guard let path=ProcessInfo.processInfo.environment["HARBOR_TEST_OPENCODE_PATH"] else {
            throw XCTSkip("Set HARBOR_TEST_OPENCODE_PATH to a PATH containing opencode")
        }
        try exerciseRemoteLimit(tool:.opencode,path:path)
    }
    func testRemoteCodeBuddyBatchLimit() throws {
        guard let path=ProcessInfo.processInfo.environment["HARBOR_TEST_CODEBUDDY_PATH"] else {
            throw XCTSkip("Set HARBOR_TEST_CODEBUDDY_PATH to a PATH containing codebuddy")
        }
        try exerciseRemoteLimit(tool:.codebuddy,path:path)
    }
    private func exerciseRemoteLimit(claudePath:String?=nil,tool selected:CollaborationGraph.Tool,path batchPath:String?=nil) throws {
        let openCode=selected == .opencode
        let home=URL(fileURLWithPath:"/tmp/hb-board-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:home,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:home) }
        let helper=home.appendingPathComponent(".local/lib/harbor/harbor_board.py")
        try FileManager.default.createDirectory(at:helper.deletingLastPathComponent(),withIntermediateDirectories:true)
        let repo=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        try FileManager.default.copyItem(at:repo.appendingPathComponent("remote/harbor_board.py"),to:helper)
        var status:Int32=0
        guard let fixture=hb_test_sshd_start_home(&status,home.path) else { throw XCTSkip("Isolated sshd unavailable: \(status)") }
        defer { hb_test_sshd_stop(fixture) }
        var options=hb_ssh_opts(); hb_test_sshd_options(fixture,&options)
        let key=try XCTUnwrap(hb_obj_new("key")),host=try XCTUnwrap(hb_obj_new("host")),known=try XCTUnwrap(hb_obj_new("known"))
        defer { hb_obj_free(key); hb_obj_free(host); hb_obj_free(known) }
        hb_obj_set_str(key,"name","Remote state fixture"); hb_obj_set_str(key,"kind","ed25519")
        XCTAssertEqual(hb_vault_create_key(Vault.shared.vault,key,options.target.privkey,nil),HB_OK)
        hb_obj_set_str(host,"name","Remote state fixture"); hb_obj_set_str(host,"proto","ssh")
        hb_obj_set_str(host,"address",options.target.host); hb_obj_set_str(host,"user",options.target.user)
        hb_obj_set_int(host,"port",Int64(options.target.port)); hb_obj_set_str(host,"auth","key"); hb_obj_set_str(host,"key_id",hb_obj_id(key))
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK)
        let knownLine=String(cString:try XCTUnwrap(options.known_lines?[0]))
        hb_obj_set_str(known,"line",knownLine); XCTAssertEqual(hb_vault_put(Vault.shared.vault,known),HB_OK)
        let ids=[hb_obj_id(host).str,hb_obj_id(key).str,hb_obj_id(known).str]
        defer { ids.forEach { Vault.shared.delete($0) } }
        window.openSSH(hostId:ids[0],quickTarget:nil,title:"Remote state source")
        let source=try XCTUnwrap(window.tabs.last as? WsTab),ssh=try XCTUnwrap(source.ws.focusedLeaf as? SSHTab)
        let connectDeadline=Date(timeIntervalSinceNow:15)
        while (ssh.onboarding != nil || ssh.conn.verifiedEndpointIdentity.isEmpty),Date()<connectDeadline { pump() }
        XCTAssertNil(ssh.onboarding); XCTAssertFalse(ssh.conn.verifiedEndpointIdentity.isEmpty)
        let identity=try XCTUnwrap(ssh.session?.inputIdentity)
        func shellState(_ name:String) throws -> String {
            let path=home.appendingPathComponent(name)
            let command="printf '%s\\n%s\\n' \"$$\" \"$PWD\" > \"$HOME/\(name)\"\n"
            hb_session_write(ssh.session?.sess,command,command.utf8.count)
            let until=Date(timeIntervalSinceNow:4)
            while Date()<until {
                if let state=try? String(contentsOf:path),state.hasSuffix("\n") { return state }
                pump()
            }
            return try String(contentsOf:path)
        }
        let workdir=home.appendingPathComponent("work")
        try FileManager.default.createDirectory(at:workdir,withIntermediateDirectories:false)
        let cd="cd \"$HOME/work\"\n"
        hb_session_write(ssh.session?.sess,cd,cd.utf8.count)
        let initialShell=try shellState("before")
        XCTAssertTrue(initialShell.hasSuffix("/work\n"))
        let (_,design)=try design(); try press("collaboration-new-member",design)
        let popup:NSPopUpButton=try find("collaboration-member-binding",in:design.view)
        let index=try XCTUnwrap(popup.itemTitles.firstIndex { $0.hasPrefix(source.title+" · ") })
        popup.selectItem(at:index); _=popup.sendAction(popup.action,to:popup.target); pump()
        let member=try XCTUnwrap(design.editor.graph.members.first { $0.binding?.paneID == ssh.wsLeafId })
        let tool:NSPopUpButton=try find("collaboration-member-tool",in:design.view)
        tool.selectItem(withTitle:selected.rawValue)
        _=tool.sendAction(tool.action,to:tool.target); pump()
        XCTAssertEqual(design.editor.graph.members.first { $0.id == member.id }?.tool,selected)
        let work=CollaborationGraph.Work(name:"Remote state"),queued=CollaborationGraph.Work(name:"Never auto dispatched")
        var assigned=work; assigned.assignments=[.init(memberID:member.id)]
        let local=CollaborationGraph.Member(name:"Local backup",tool:.opencode,binding:.init(tabID:UUID(),paneID:UUID()))
        let handoff=(selected == .codex || selected == .codebuddy) &&
            ProcessInfo.processInfo.environment["HARBOR_TEST_OPENCODE_PATH"] != nil
        if handoff {
            assigned.concurrency=1
            assigned.assignments.append(.init(memberID:local.id))
        }
        var waiting=queued; waiting.assignments=[.init(memberID:member.id)]
        design.change { graph in
            if handoff { graph.members.append(local) }
            graph.works.append(contentsOf:[assigned,waiting])
        }
        try press("collaboration-ssh-board",design)
        let ready=Date(timeIntervalSinceNow:6)
        while design.board.snapshot.availability[member.id]?.connected != true, Date()<ready { pump() }
        XCTAssertTrue(design.board.snapshot.availability[member.id]?.connected == true)
        let client="python3 -I \"$HOME/.local/lib/harbor/harbor_board.py\" --socket \"$HOME\"/.hb-*/board"
        let hello="\(client) hello\n"
        hb_session_write(ssh.session?.sess,hello,hello.utf8.count)
        let helloDeadline=Date(timeIntervalSinceNow:6)
        while design.board.snapshot.availability[member.id]?.contractAcknowledged != true, Date()<helloDeadline { pump() }
        let confirmed=try XCTUnwrap(design.board.snapshot.availability[member.id])
        XCTAssertTrue(confirmed.contractAcknowledged)
        XCTAssertFalse(confirmed.agentVerified)
        XCTAssertEqual(confirmed.input,.unknown)
        let process=try XCTUnwrap(confirmed.processIdentity)
        design.synchronizeLocalRuntime(); pump()
        let statusLabel:NSTextField=try find("collaboration-communication-status",in:design.view)
        XCTAssertEqual(statusLabel.stringValue,L("对讲机 · 契约已确认，输入状态待验证"))
        let offer=try XCTUnwrap(design.board.manualOffer(member:member.id,process:process,at:Date()))
        XCTAssertEqual(offer.ticket.workID,work.id)
        let firstTicket=try design.board.confirmManual(offer,at:Date())
        if let batchPath {
            let server=try LoopbackHTTPServer { _ in
                .init(status:429,json:#"{"error":{"type":"rate_limit_exceeded","message":"rate_limit_exceeded"}}"#,headers:["Retry-After":"1"])
            }
            defer { server.stop() }
            try FileManager.default.copyItem(at:repo.appendingPathComponent("remote/harbor_batch.py"),to:helper.deletingLastPathComponent().appendingPathComponent("harbor_batch.py"))
            let pasteboard=NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            design.commandPasteboard=pasteboard
            design.synchronizeLocalRuntime(); pump()
            let generation=hb_session_input_generation(ssh.session?.sess)
            try press("collaboration-copy-batch",design)
            let command=try XCTUnwrap(pasteboard.string(forType:.string))
            XCTAssertEqual(generation,hb_session_input_generation(ssh.session?.sess))
            XCTAssertTrue(command.contains(firstTicket.id.uuidString))
            let split=try XCTUnwrap(command.range(of:" -- '"))
            let prefix=command[..<split.lowerBound],prompt=command[split.upperBound...]
            let path=batchPath.replacingOccurrences(of:"'",with:"'\\''")
            let codexRunner="""
            export PATH='\(path)' CODEX_HOME="$HOME"
            \(prefix) -- --skip-git-repo-check \
              -c 'model_provider="fixture"' -c 'model_providers.fixture={name="fixture",base_url="\(server.baseURL)/v1",wire_api="responses",request_max_retries=0,stream_max_retries=0}' \
              -m gpt-5 '\(prompt) </dev/null >/dev/null
            """
            let openRunner="""
            export PATH='\(path)' OPENCODE_DISABLE_MODELS_FETCH=true OPENCODE_DISABLE_AUTOUPDATE=true
            export OPENCODE_CONFIG_CONTENT='{"enabled_providers":["fixture"],"provider":{"fixture":{"npm":"@ai-sdk/openai-compatible","name":"Fixture","options":{"baseURL":"\(server.baseURL)/v1","apiKey":"local-fixture"},"models":{"model":{"name":"model"}}}}}'
            \(prefix) -- --model fixture/model '\(prompt) </dev/null >/dev/null
            """
            let buddyRunner="""
            export PATH='\(path)' CODEBUDDY_BASE_URL='\(server.baseURL)' CODEBUDDY_API_KEY=local-fixture
            export CODEBUDDY_DISABLE_NONESSENTIAL_TRAFFIC=1 HTTPS_PROXY=http://127.0.0.1:1 HTTP_PROXY=http://127.0.0.1:1 NO_PROXY=127.0.0.1
            \(prefix) -- '\(prompt) </dev/null >/dev/null
            """
            let script=selected == .codebuddy ? buddyRunner : (openCode ? openRunner : codexRunner)
            try script.write(to:home.appendingPathComponent("batch.sh"),atomically:true,encoding:.utf8)
            let launch="env -i HOME=\"$HOME\" /bin/sh \"$HOME/batch.sh\"\n"
            hb_session_write(ssh.session?.sess,launch,launch.utf8.count)
            let end=Date(timeIntervalSinceNow:15)
            while design.board.snapshot.availability[member.id]?.cooldown.last429At == nil,Date()<end { pump() }
            let status=try XCTUnwrap(design.board.snapshot.availability[member.id])
            XCTAssertFalse(server.requests.isEmpty)
            XCTAssertTrue(status.cooldown.active(at:Date()))
            XCTAssertEqual(status.cooldown.estimated,!openCode)
            if openCode {
                let observed=try XCTUnwrap(status.cooldown.last429At)
                XCTAssertEqual(status.cooldown.availableAt,observed.addingTimeInterval(1))
                XCTAssertFalse(status.cooldown.active(at:observed.addingTimeInterval(1)))
            }
            XCTAssertEqual(status.input,.unknown)
            XCTAssertTrue(design.board.snapshot.engine.runs[work.id]?.tickets.isEmpty == true)
            XCTAssertNil(design.assignmentPrompt(member.id,try XCTUnwrap(member.binding),batch:true))
            if handoff {
                let board=design.board
                let token=try board.register(member:local.id,process:UUID())
                var localState=AgentAvailability()
                localState.connected=true
                localState.processIdentity=token.processIdentity
                try board.updateAvailability(member:local.id,localState,at:Date())
                try board.hello(token)
                let nextOffer=try XCTUnwrap(board.manualOffer(member:local.id,process:token.processIdentity,at:Date()))
                let next=try board.confirmManual(nextOffer,at:Date())
                XCTAssertEqual(next.workID,firstTicket.workID)
                XCTAssertEqual(next.round,firstTicket.round)
                XCTAssertNotEqual(next.id,firstTicket.id)
                let socket=BoardSocket(),rpc=BoardRPC(board:board)
                let address=home.appendingPathComponent("backup.sock").path
                try socket.start(path:address) { _,bytes in rpc.handle(bytes) }
                defer { socket.stop() }
                let file=home.appendingPathComponent("local.json")
                try BoardCommand.writeCredential(token,to:file)
                let env=ProcessInfo.processInfo.environment
                let result=UUID()
                let exit=try OpenCodeDelivery.run(root:workdir,app:XCTUnwrap(env["HARBOR_TEST_EXECUTABLE"]),
                    path:XCTUnwrap(env["HARBOR_TEST_OPENCODE_PATH"]),script:repo.appendingPathComponent("remote/harbor_batch.py"),
                    socket:address,credential:file.path,work:next.workID,round:next.round,ticket:next.id,id:result)
                XCTAssertEqual(exit,0)
                let delivery=try XCTUnwrap(board.snapshot.messages.first { $0.id == result })
                XCTAssertEqual(delivery.sender,local.id)
                XCTAssertFalse(delivery.stale)
                XCTAssertEqual(board.snapshot.engine.runs[work.id]?.phase,.passed)
                let ack="python3 -c 'from arithmetic import double; assert double(9)==18' && \(client) read \(result) && \(client) ack \(result)\n"
                hb_session_write(ssh.session?.sess,ack,ack.utf8.count)
                let deadline=Date(timeIntervalSinceNow:6)
                while board.snapshot.messages.first(where:{ $0.id == result })?.deliveries[member.id] != .acknowledged,
                      Date()<deadline { pump() }
                XCTAssertEqual(board.snapshot.messages.first(where:{ $0.id == result })?.deliveries[member.id],.acknowledged)
            }
            XCTAssertEqual(try shellState("after-codex"),initialShell)
            return
        }
        let claude=try XCTUnwrap(claudePath)
        let pasteboard=NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        design.commandPasteboard=pasteboard
        design.synchronizeLocalRuntime(); pump()
        try press("collaboration-ssh-claude",design)
        let launch=try XCTUnwrap(pasteboard.string(forType:.string))
        XCTAssertTrue(launch.contains(" claude-settings "+work.id.uuidString))
        let events=[
            #"{"type":"message_start","message":{"id":"msg_remote","type":"message","role":"assistant","model":"claude-sonnet-4-6","content":[],"stop_reason":null,"stop_sequence":null,"usage":{"input_tokens":12,"output_tokens":0}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"remote-ok"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":4}}"#,
            #"{"type":"message_stop"}"#
        ]
        let stream=try events.map { json in
            let event=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(json.utf8)) as? [String:Any])
            return "event: \(try XCTUnwrap(event["type"] as? String))\ndata: \(json)\n\n"
        }.joined()
        let server=try LoopbackHTTPServer { request in
            guard request.path.hasPrefix("/v1/messages") else { return .init(status:404) }
            if FileManager.default.fileExists(atPath:home.appendingPathComponent("rate").path) {
                return .init(status:429,json:#"{"type":"error","error":{"type":"rate_limit_error","message":"Rate limit exceeded"}}"#,
                             headers:["x-should-retry":"false"])
            }
            Thread.sleep(forTimeInterval:1.5)
            return .init(headers:["Content-Type":"text/event-stream"],body:Data(stream.utf8))
        }
        defer { server.stop() }
        let runner="""
        import json, os, pathlib, subprocess, sys
        root=pathlib.Path.home()
        exe=(root/"cli-path").read_text()
        env=dict(HOME=str(root), CLAUDE_CONFIG_DIR=str(root), PATH=os.path.dirname(exe)+":/usr/bin:/bin",
                 CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1", ANTHROPIC_API_KEY="local-fixture",
                 ANTHROPIC_BASE_URL="\(server.baseURL)")
        args=[exe,"-p",*sys.argv[1:],"--model","claude-sonnet-4-6","--tools","","--verbose",
              "--input-format","stream-json","--output-format","stream-json"]
        with subprocess.Popen(args,env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,
                              stderr=open(root/"cli.err","w"),text=True) as child:
            msg=dict(type="user",message=dict(role="user",content="remote state fixture"))
            print(json.dumps(msg),file=child.stdin,flush=True)
            for line in child.stdout:
                event=json.loads(line)
                if event["type"]=="result":
                    (root/"result.tmp").write_text(str(event.get("is_error"))+" "+str(event.get("result","")))
                    (root/"result.tmp").replace(root/"result")
                    break
        """
        try runner.write(to:home.appendingPathComponent("runner.py"),atomically:true,encoding:.utf8)
        try claude.write(to:home.appendingPathComponent("cli-path"),atomically:true,encoding:.utf8)
        func launchCLI(_ name:String) {
            let command="(claude() { python3 -I \"$HOME/runner.py\" \"$@\"; }; \(launch)) > \"$HOME/\(name).log\" 2>&1 &\n"
            hb_session_write(ssh.session?.sess,command,command.utf8.count)
        }
        launchCLI("first")
        let diagnostic="sleep 2; ps -ax -o pid,ppid,stat,comm > \"$HOME/ps.txt\" 2>&1; command -V claude >> \"$HOME/ps.txt\" 2>&1; ENV=1 python3 -I \"$HOME/.local/lib/harbor/harbor_board.py\" --socket \"$HOME\"/.hb-*/board claude-settings 00000000-0000-0000-0000-000000000000 >> \"$HOME/ps.txt\" 2>&1\n"
        hb_session_write(ssh.session?.sess,diagnostic,diagnostic.utf8.count)
        let probe="touch \"$HOME/launch-marker\"; ls -la \"$HOME\" > \"$HOME/ls.txt\"; cat \"$HOME/first.log\" > \"$HOME/log-copy.txt\"\n"
        hb_session_write(ssh.session?.sess,probe,probe.utf8.count)
        let probeDeadline=Date(timeIntervalSinceNow:4)
        while !FileManager.default.fileExists(atPath:home.appendingPathComponent("launch-marker").path),Date()<probeDeadline { pump() }
        let startedDeadline=Date(timeIntervalSinceNow:15)
        while design.board.snapshot.availability[member.id]?.remoteAgent == nil,Date()<startedDeadline { pump() }
        if design.board.snapshot.availability[member.id]?.remoteAgent == nil {
            func text(_ name:String) -> String {
                (try? String(contentsOf:home.appendingPathComponent(name),encoding:.utf8)) ?? "<missing>"
            }
            XCTFail("remote state missing: launch=\(launch) marker=\(FileManager.default.fileExists(atPath:home.appendingPathComponent("launch-marker").path)) ls=\(text("ls.txt")) log=\(text("first.log")) copy=\(text("log-copy.txt")) err=\(text("cli.err")) result=\(text("result")) ps=\(text("ps.txt"))")
        }
        let started=try XCTUnwrap(design.board.snapshot.availability[member.id])
        XCTAssertTrue(started.agentVerified)
        let first=try XCTUnwrap(started.remoteAgent)
        XCTAssertTrue(["claude","claude.exe"].contains(first.name.lowercased()))
        XCTAssertEqual(first.session.count,64)
        XCTAssertGreaterThan(first.pid,0)
        XCTAssertFalse(first.start.isEmpty)
        XCTAssertNotEqual(first.id,UUID())
        let workingDeadline=Date(timeIntervalSinceNow:8)
        while design.board.snapshot.availability[member.id]?.input != .working,Date()<workingDeadline { pump() }
        XCTAssertEqual(design.board.snapshot.availability[member.id]?.input,.working)
        design.synchronizeLocalRuntime(); pump()
        XCTAssertEqual(statusLabel.stringValue,L("对讲机 · 契约已确认，远端工作中"))
        try design.board.setAutomatic(true)
        // A draft typed in the remote shell must remain untouched while hook state changes.
        let draft="printf draft > \"$HOME/draft-check\""
        hb_session_write(ssh.session?.sess,draft,draft.utf8.count)
        design.synchronizeLocalRuntime()
        XCTAssertNil(try design.board.notice(member:member.id,process:process,manual:false,alreadySent:[],at:Date()))
        XCTAssertTrue(try design.board.claim(at:Date()).isEmpty)
        XCTAssertTrue(design.board.snapshot.engine.runs[waiting.id]?.tickets.isEmpty == true)
        let draftPath=home.appendingPathComponent("draft-check")
        let endedDeadline=Date(timeIntervalSinceNow:12)
        while design.board.snapshot.availability[member.id]?.input != .ended,Date()<endedDeadline {
            pump(); XCTAssertFalse(FileManager.default.fileExists(atPath:draftPath.path))
        }
        XCTAssertEqual(design.board.snapshot.availability[member.id]?.input,.ended)
        XCTAssertFalse(FileManager.default.fileExists(atPath:draftPath.path))
        XCTAssertTrue(try design.board.claim(at:Date()).isEmpty)
        XCTAssertTrue(design.board.snapshot.engine.runs[waiting.id]?.tickets.isEmpty == true)
        let newline="\n"
        hb_session_write(ssh.session?.sess,newline,newline.utf8.count)
        let draftDeadline=Date(timeIntervalSinceNow:4)
        while !FileManager.default.fileExists(atPath:draftPath.path),Date()<draftDeadline { pump() }
        XCTAssertEqual(try String(contentsOf:draftPath), "draft")
        design.synchronizeLocalRuntime(); pump()
        XCTAssertEqual(statusLabel.stringValue,L("对讲机 · 契约已确认，远端进程已退出"))
        // Same-name replacement is a new instance and invalidates the old ticket.
        try Data().write(to:home.appendingPathComponent("rate"))
        try? FileManager.default.removeItem(at:home.appendingPathComponent("result"))
        launchCLI("second")
        let replacedDeadline=Date(timeIntervalSinceNow:12)
        while design.board.snapshot.availability[member.id]?.remoteAgent?.id == first.id,Date()<replacedDeadline { pump() }
        let second=try XCTUnwrap(design.board.snapshot.availability[member.id]?.remoteAgent)
        XCTAssertNotEqual(second.id,first.id)
        XCTAssertTrue(["claude","claude.exe"].contains(second.name.lowercased()))
        XCTAssertTrue(design.board.snapshot.engine.runs.values.allSatisfy { run in
            run.tickets.allSatisfy { $0.id != firstTicket.id }
        })
        let limitDeadline=Date(timeIntervalSinceNow:10)
        while design.board.snapshot.availability[member.id]?.cooldown.active(at:Date()) != true,Date()<limitDeadline { pump() }
        let limited=try XCTUnwrap(design.board.snapshot.availability[member.id])
        XCTAssertTrue(limited.cooldown.active(at:Date()))
        XCTAssertEqual(limited.cooldown.source,.structured)
        XCTAssertEqual(limited.cooldown.backoffLevel,1)
        XCTAssertTrue(design.board.snapshot.engine.runs[waiting.id]?.tickets.isEmpty == true)
        XCTAssertEqual(try shellState("after"),initialShell)
        XCTAssertEqual(ssh.session?.inputIdentity,identity)
        source.kill()
    }

    func testAdoptingRenamedSSHReusesActualSessionAndNamesFollowTheOriginalTabBothWays() throws {
        let home=URL(fileURLWithPath:"/tmp/hb-board-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:home,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:home) }
        let helper=home.appendingPathComponent(".local/lib/harbor/harbor_board.py")
        try FileManager.default.createDirectory(at:helper.deletingLastPathComponent(),withIntermediateDirectories:true)
        let repo=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let original = repo.appendingPathComponent("remote/harbor_board.py")
        let wrapper = """
        import os, runpy, sys, threading, time
        def watch():
            while not os.path.exists(os.path.expanduser("~/exit-helper")):
                time.sleep(0.05)
            os._exit(1)
        if sys.argv[1:] == ["--stdio"]:
            threading.Thread(target=watch,daemon=True).start()
        runpy.run_path(os.path.join(os.path.dirname(__file__), "board_impl.py"),run_name="__main__")
        """
        try FileManager.default.copyItem(at:original,to:helper.deletingLastPathComponent().appendingPathComponent("board_impl.py"))
        try wrapper.write(to:helper,atomically:true,encoding:.utf8)
        var status:Int32=0
        guard let fixture=hb_test_sshd_start_home(&status,home.path) else { throw XCTSkip("Isolated sshd unavailable: \(status)") }
        defer { hb_test_sshd_stop(fixture) }
        var options=hb_ssh_opts(); hb_test_sshd_options(fixture,&options)
        // Interrupt the entire SSH transport while keeping the isolated sshd alive for retry.
        let relay=Process(), control=Pipe(), relayReady=Pipe()
        relay.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        relay.standardInput=control; relay.standardOutput=relayReady
        relay.arguments=["-I","-c","""
        import select, socket, sys
        with socket.socket() as listener:
            listener.bind(("127.0.0.1",0))
            listener.listen()
            print(listener.getsockname()[1],flush=True)
            while True:
                if sys.stdin in select.select([listener,sys.stdin],[],[])[0]:
                    break
                with listener.accept()[0] as client, socket.create_connection(("127.0.0.1",int(sys.argv[1]))) as server:
                    while True:
                        src=select.select([sys.stdin,client,server],[],[])[0][0]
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
        if let path=ProcessInfo.processInfo.environment["HARBOR_TEST_SSH_CLI_PATH"] {
            let quoted="'"+path.replacingOccurrences(of:"'",with:"'\\''")+"'"
            for name in ["codebuddy","codex","claude","opencode","agy"] {
                let arg="env -i HOME=\"$HOME\" PATH=\(quoted) OPENCODE_DISABLE_MODELS_FETCH=true \(name) --version"
                let line="\(arg) > \"$HOME/\(name).version\" 2>&1 && touch \"$HOME/\(name).ok\"\n"
                hb_session_write(ssh.session?.sess,line,line.utf8.count)
                XCTAssertEqual(try shellState("version-"+name),initialShell)
                XCTAssertTrue(FileManager.default.fileExists(atPath:home.appendingPathComponent(name+".ok").path),name)
                let version=try String(contentsOf:home.appendingPathComponent(name+".version"),encoding:.utf8)
                XCTAssertNotNil(version.range(of:#"\d+\.\d+\.\d+"#,options:.regularExpression),name)
            }
        }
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
        let launchPasteboard=NSPasteboard.withUniqueName()
        defer { launchPasteboard.releaseGlobally() }
        design.commandPasteboard=launchPasteboard
        let bin=home.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at:bin,withIntermediateDirectories:false)
        let literal="one 'argument' $HOME"
        for choice in CollaborationGraph.Tool.allCases where choice != .claude {
            let picker:NSPopUpButton=try find("collaboration-member-tool",in:design.view)
            picker.selectItem(withTitle:choice.rawValue)
            _=picker.sendAction(picker.action,to:picker.target)
            pump()
            let executable=choice.commands.first ?? "future-cli"
            let file=bin.appendingPathComponent(executable)
            try "#!/bin/sh\nprintf '%s\\n' \"$@\"\n".write(to:file,atomically:true,encoding:.utf8)
            try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:file.path)
            design.change { graph in
                let i=try XCTUnwrap(graph.members.firstIndex { $0.id == member.id })
                graph.members[i].launch.customArguments=(choice == .custom ? [executable] : [])+[literal]
            }
            let generation=hb_session_input_generation(ssh.session?.sess)
            launchPasteboard.clearContents()
            try press("collaboration-ssh-launch",design)
            let copied=try XCTUnwrap(launchPasteboard.string(forType:.string))
            XCTAssertEqual(hb_session_input_generation(ssh.session?.sess),generation)
            let result="args-"+choice.rawValue
            let execute="(export PATH=\"$HOME/bin\"; \(copied)) > \"$HOME/\(result)\"\n"
            hb_session_write(ssh.session?.sess,execute,execute.utf8.count)
            XCTAssertEqual(try shellState("after-"+choice.rawValue),initialShell)
            let actual=try String(contentsOf:home.appendingPathComponent(result),encoding:.utf8)
            XCTAssertEqual(actual,(choice == .kiro ? "chat\n" : "")+literal+"\n")
        }
        let tool:NSPopUpButton=try find("collaboration-member-tool",in:design.view)
        tool.selectItem(withTitle:CollaborationGraph.Tool.claude.rawValue)
        _=tool.sendAction(tool.action,to:tool.target); pump()
        XCTAssertEqual(design.editor.graph.members.first { $0.id == member.id }?.tool,.claude)
        let local=CollaborationGraph.Member(name:"Local peer",binding:.init(tabID:UUID(),paneID:UUID()))
        var work=CollaborationGraph.Work(name:"Round trip")
        work.assignments=[local.id,member.id].map { .init(memberID:$0) }
        let checker=CollaborationGraph.Member(name:"Local reviewer",binding:.init(tabID:UUID(),paneID:UUID()))
        var review=CollaborationGraph.Work(name:"Check delivery",kind:.review)
        review.assignments=[.init(memberID:checker.id)]
        review.reworkTarget=work.id
        design.change { graph in
            graph.members.append(contentsOf:[local,checker])
            graph.works.append(contentsOf:[work,review])
            graph.edges.append(.init(from:work.id,to:review.id))
        }
        let credential=try design.board.register(member:local.id,process:UUID())
        let checkCredential=try design.board.register(member:checker.id,process:UUID())
        var reviewer=AgentAvailability()
        reviewer.connected=true
        reviewer.processIdentity=checkCredential.processIdentity
        try design.board.updateAvailability(member:checker.id,reviewer,at:Date())
        try design.board.hello(checkCredential)
        try design.board.hello(credential)
        try press("collaboration-ssh-board",design)
        let ready=Date(timeIntervalSinceNow:6)
        while design.board.snapshot.availability[member.id]?.connected != true, Date()<ready { pump() }
        XCTAssertTrue(design.board.snapshot.availability[member.id]?.connected == true)
        let command="python3 -I \"$HOME/.local/lib/harbor/harbor_board.py\" --socket \"$HOME\"/.hb-*/board hello\n"
        hb_session_write(ssh.session?.sess,command,command.utf8.count)
        let helloDeadline=Date(timeIntervalSinceNow:6)
        while design.board.snapshot.availability[member.id]?.contractAcknowledged != true, Date()<helloDeadline { pump() }
        XCTAssertTrue(design.board.snapshot.availability[member.id]?.contractAcknowledged == true)
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.agentVerified ?? true)
        let question=BoardPost(channel:design.editor.graph.id,workID:work.id,round:1,kind:.question,summary:"Local question")
        let localMessage=try design.board.post(question,credential:credential,at:Date())
        let binding = try XCTUnwrap(member.binding)
        let pending = try XCTUnwrap(design.pendingCommand(member.id,binding))
        XCTAssertTrue(pending.hasSuffix(" pending"))
        XCTAssertFalse(pending.contains("*"))
        XCTAssertEqual(design.board.snapshot.messages.first?.deliveries[member.id],localMessage.deliveries[member.id])
        var reply=BoardPost(channel:design.editor.graph.id,workID:work.id,round:1,kind:.reply,summary:"Remote reply")
        reply.replyTo=localMessage.id
        let data=try JSONEncoder().encode(reply)
        let cli="python3 -I \"$HOME/.local/lib/harbor/harbor_board.py\" --socket \"$HOME\"/.hb-*/board"
        let exchange="\(pending) && \(cli) ack \(localMessage.id)\nprintf '%s' '\(String(decoding:data,as:UTF8.self))' | \(cli) post\n"
        hb_session_write(ssh.session?.sess,exchange,exchange.utf8.count)
        let replyDeadline=Date(timeIntervalSinceNow:6)
        while design.board.snapshot.messages.count < 2, Date()<replyDeadline { pump() }
        let messages=try design.board.messages(credential)
        XCTAssertEqual(messages.first?.deliveries[member.id],.acknowledged)
        XCTAssertNil(design.pendingCommand(member.id,binding))
        XCTAssertEqual(messages.last?.sender,member.id)
        XCTAssertEqual(messages.last?.replyTo,localMessage.id)
        try design.board.acknowledge(reply.id,credential:credential)
        XCTAssertEqual(design.board.snapshot.messages.last?.deliveries[local.id],.acknowledged)
        let pasteboard=NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        design.commandPasteboard=pasteboard
        design.synchronizeLocalRuntime()
        try press("collaboration-manual-task",design)
        let alert=try XCTUnwrap(window.attachedSheet?.contentView)
        let confirm:NSButton=try find("collaboration-confirm-task",in:alert)
        confirm.performClick(nil); pump()
        let taskCommand=try XCTUnwrap(pasteboard.string(forType:.string))
        XCTAssertTrue(taskCommand.hasSuffix(" task "+work.id.uuidString))
        let readTask=taskCommand+" > \"$HOME/task.tmp\" && mv \"$HOME/task.tmp\" \"$HOME/task.json\"\n"
        hb_session_write(ssh.session?.sess,readTask,readTask.utf8.count)
        let taskPath=home.appendingPathComponent("task.json")
        let taskDeadline=Date(timeIntervalSinceNow:6)
        while !FileManager.default.fileExists(atPath:taskPath.path), Date()<taskDeadline { pump() }
        let task=try XCTUnwrap(JSONDecoder().decode(BoardRPCReply.self,from:Data(contentsOf:taskPath)).task)
        let issued=try XCTUnwrap(design.board.snapshot.engine.runs[work.id]?.tickets.first)
        XCTAssertEqual(task.ticket?.id,issued.id)
        XCTAssertEqual(task.ticket?.memberID,member.id)
        XCTAssertEqual(task.ticket?.ownerConfirmed,true)
        try press("collaboration-copy-assignment",design)
        let copiedPrompt=try XCTUnwrap(pasteboard.string(forType:.string))
        XCTAssertTrue(copiedPrompt.contains(issued.id.uuidString))
        XCTAssertTrue(copiedPrompt.contains(taskCommand))
        XCTAssertTrue(copiedPrompt.contains("JSON object on stdin"))
        try press("collaboration-ssh-claude",design)
        let initialLaunch=try XCTUnwrap(pasteboard.string(forType:.string))
        XCTAssertTrue(initialLaunch.contains(" claude-settings "+work.id.uuidString))
        func reviewOffer() throws -> CollaborationBoard.ManualOffer? {
            try design.board.manualOffer(member:checker.id,process:checkCredential.processIdentity,at:Date())
        }
        XCTAssertNil(try reviewOffer())
        try press("collaboration-ssh-board",design)
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.connected ?? true)
        let disabled:NSButton=try find("collaboration-ssh-claude",in:design.view)
        XCTAssertFalse(disabled.isEnabled)
        XCTAssertTrue(design.board.snapshot.engine.runs[work.id]?.tickets.isEmpty == true)
        let offline = BoardPost(channel:design.editor.graph.id,workID:work.id,round:1,kind:.question,summary:"Queued while disconnected")
        let queued = try design.board.post(offline,credential:credential,at:Date())
        XCTAssertEqual(queued.deliveries[member.id],.queued)
        XCTAssertNil(design.pendingCommand(member.id,binding))
        try press("collaboration-ssh-board",design)
        let reconnect = Date(timeIntervalSinceNow:6)
        while design.board.snapshot.availability[member.id]?.connected != true, Date()<reconnect { pump() }
        XCTAssertTrue(design.board.snapshot.availability[member.id]?.connected == true)
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.contractAcknowledged ?? true)
        let replay = """
        \(cli) hello &&
        \(cli) pending | python3 -Ic 'import json,sys; assert [m["id"] for m in json.load(sys.stdin)["messages"]] == ["\(queued.id)"]' &&
        \(cli) ack \(queued.id) &&
        \(cli) ack \(queued.id) &&
        \(cli) pending | python3 -Ic 'import json,sys; assert not json.load(sys.stdin)["messages"]' &&
        printf '%s' '\(String(decoding:data,as:UTF8.self))' | \(cli) post &&
        touch "$HOME/replay-done"

        """
        try replay.write(to:home.appendingPathComponent("replay.sh"),atomically:true,encoding:.utf8)
        let runReplay = "sh -x \"$HOME/replay.sh\" >\"$HOME/result\" 2>&1\n"
        hb_session_write(ssh.session?.sess,runReplay,runReplay.utf8.count)
        let replayDeadline = Date(timeIntervalSinceNow:6)
        let done = home.appendingPathComponent("replay-done").path
        while !FileManager.default.fileExists(atPath:done), Date()<replayDeadline { pump() }
        XCTAssertTrue(FileManager.default.fileExists(atPath:done),(try? String(contentsOf:home.appendingPathComponent("result"))) ?? "missing result")
        XCTAssertEqual(design.board.snapshot.messages.last?.deliveries[member.id],.acknowledged)
        XCTAssertEqual(design.board.snapshot.messages.count,3)
        design.synchronizeLocalRuntime()
        try press("collaboration-manual-task",design)
        let retryAlert=try XCTUnwrap(window.attachedSheet?.contentView)
        let retryConfirm:NSButton=try find("collaboration-confirm-task",in:retryAlert)
        retryConfirm.performClick(nil); pump()
        let replacement=try XCTUnwrap(design.board.snapshot.engine.runs[work.id]?.tickets.first)
        XCTAssertNotEqual(replacement.id,issued.id)
        let currentCommand=try XCTUnwrap(pasteboard.string(forType:.string))
        let suffix=" task "+work.id.uuidString
        XCTAssertTrue(currentCommand.hasSuffix(suffix))
        let client=String(currentCommand.dropLast(suffix.count))
        try press("collaboration-ssh-claude",design)
        let launch=try XCTUnwrap(pasteboard.string(forType:.string))
        XCTAssertNotEqual(launch,initialLaunch)
        XCTAssertEqual(launch,"(settings=$(\(client) claude-settings \(work.id.uuidString)) && claude --settings \"$settings\")")
        func deliver(_ post:BoardPost) throws -> BoardRPCReply {
            let file=home.appendingPathComponent("post.json")
            try JSONEncoder().encode(post).write(to:file,options:.atomic)
            let output=home.appendingPathComponent(UUID().uuidString)
            let submit="\(client) post < \"$HOME/post.json\" > \"$HOME/post.tmp\"; mv \"$HOME/post.tmp\" \"$HOME/\(output.lastPathComponent)\"\n"
            hb_session_write(ssh.session?.sess,submit,submit.utf8.count)
            let deadline=Date(timeIntervalSinceNow:6)
            while !FileManager.default.fileExists(atPath:output.path), Date()<deadline { pump() }
            let decoder=JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            return try decoder.decode(BoardRPCReply.self,from:Data(contentsOf:output))
        }
        var completion=BoardPost(channel:design.editor.graph.id,workID:work.id,round:1,kind:.deliver,summary:"Remote delivery")
        completion.ticketID=issued.id
        completion.audience = .members
        completion.recipients=[local.id,checker.id]
        XCTAssertEqual(try deliver(completion).error,"stale_round")
        XCTAssertEqual(design.board.snapshot.engine.runs[work.id]?.tickets,[replacement])
        completion.ticketID=replacement.id
        let claude=ProcessInfo.processInfo.environment["HARBOR_TEST_SSH_CLAUDE"]
        let server=try claude.map { executable in
            try startSSHClaude(executable,home:home,ssh:ssh,launch:launch,template:completion)
        }
        defer { server?.stop() }
        let reviewerCLI=Process(), input=Pipe()
        let reviewHome=URL(fileURLWithPath:"/tmp/hb-review-"+UUID().uuidString)
        let reviewSocket=BoardSocket()
        defer { reviewSocket.stop(); try? FileManager.default.removeItem(at:reviewHome) }
        let output=reviewHome.appendingPathComponent("results.jsonl")
        if let claude, let server {
            try FileManager.default.createDirectory(at:reviewHome,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            let rpc=BoardRPC(board:design.board)
            try reviewSocket.start(path:reviewHome.appendingPathComponent("rpc.sock").path) { _,data in rpc.handle(data) }
            try BoardCommand.writeCredential(checkCredential,to:reviewHome.appendingPathComponent("member.json"))
            let binary=Bundle(for:Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Harbor")
            try FileManager.default.createSymbolicLink(at:reviewHome.appendingPathComponent("Harbor"),withDestinationURL:binary)
            try Data().write(to:output)
            reviewerCLI.executableURL=URL(fileURLWithPath:claude)
            reviewerCLI.currentDirectoryURL=reviewHome
            reviewerCLI.environment=["HOME":reviewHome.path,"CLAUDE_CONFIG_DIR":reviewHome.path,
                "PATH":"/usr/bin:/bin","CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1",
                "ANTHROPIC_API_KEY":"local-fixture","ANTHROPIC_BASE_URL":server.baseURL]
            reviewerCLI.arguments=["-p","--model","claude-sonnet-4-6","--tools","Bash",
                                   "--allowedTools","Bash(sh review.sh pass)","Bash(sh review.sh fail)","--verbose",
                                   "--input-format","stream-json","--output-format","stream-json"]
            reviewerCLI.standardInput=input
            reviewerCLI.standardOutput=try FileHandle(forWritingTo:output)
            reviewerCLI.standardError=FileHandle.nullDevice
            try reviewerCLI.run()
        }
        defer {
            try? input.fileHandleForWriting.close()
            if reviewerCLI.isRunning { reviewerCLI.terminate(); reviewerCLI.waitUntilExit() }
        }
        func verifyDelivery(_ name:String,_ expected:String) throws {
            completion.summary=try cliResult(home,name,expected:expected)
            let file=home.appendingPathComponent("delivery.json")
            let sent=try JSONDecoder().decode(BoardPost.self,from:Data(contentsOf:file))
            completion.id=sent.id
            XCTAssertEqual(sent,completion)
            XCTAssertEqual(design.board.snapshot.messages.last?.id,sent.id)
        }
        if server != nil { try verifyDelivery("first","initial-delivery") }
        XCTAssertEqual(try deliver(completion).message?.id,completion.id)
        XCTAssertEqual(try deliver(completion).message?.id,completion.id)
        XCTAssertEqual(design.board.snapshot.messages.count,4)
        XCTAssertEqual(design.board.snapshot.engine.runs[work.id]?.phase,.passed)
        XCTAssertEqual(design.board.snapshot.engine.runs[work.id]?.results.count,1)
        try design.board.acknowledge(completion.id,credential:credential)
        func check(_ verdict:CollaborationEngine.Verdict) throws -> UUID {
            let offer=try XCTUnwrap(reviewOffer())
            XCTAssertEqual(offer.ticket.workID,review.id)
            let ticket=try design.board.confirmManual(offer,at:Date())
            let context=try design.board.task(review.id,credential:checkCredential)
            XCTAssertEqual(context.upstreamMessageIDs,[completion.id])
            var result=BoardPost(channel:design.editor.graph.id,workID:review.id,round:ticket.round,kind:.check,summary:"Review delivery")
            result.audience = .members
            result.recipients=[member.id]
            result.ticketID=ticket.id
            result.result=verdict
            if server != nil {
                let delivery=try XCTUnwrap(context.inputSummaries?.first { $0.id == completion.id })
                let prefix="\(ticket.id) \(delivery.id) "
                let command="""
                exec ./Harbor board post --socket "$HOME/rpc.sock" --credential "$HOME/member.json" \
                --id \(result.id) --work \(review.id) --round \(ticket.round) --ticket \(ticket.id) \
                --kind check --summary 'Review delivery' --to \(member.id) --result "$1" --evidence message:\(delivery.id)
                """
                try command.write(to:reviewHome.appendingPathComponent("review.sh"),atomically:true,encoding:.utf8)
                let prompt="Local review "+prefix+delivery.summary+" "+result.id.uuidString
                let message:[String:Any]=["type":"user","message":["role":"user","content":prompt]]
                try input.fileHandleForWriting.write(contentsOf:JSONSerialization.data(withJSONObject:message)+Data([10]))
                let deadline=Date(timeIntervalSinceNow:20)
                var decision:CollaborationEngine.Verdict?
                while decision == nil, reviewerCLI.isRunning, Date()<deadline {
                    pump()
                    for line in try Data(contentsOf:output).split(separator:10) {
                        guard let event=try? JSONSerialization.jsonObject(with:Data(line)) as? [String:Any],
                              event["type"] as? String == "result",let answer=event["result"] as? String,
                              answer.hasPrefix(prefix) else { continue }
                        decision=CollaborationEngine.Verdict(rawValue:String(answer.dropFirst(prefix.count)))
                    }
                }
                result.result=try XCTUnwrap(decision)
                XCTAssertEqual(result.result,verdict)
                XCTAssertEqual(design.board.snapshot.messages.last?.id,result.id)
                return result.id
            }
            result.evidence=[.init(kind:.message,location:completion.id.uuidString)]
            try design.board.post(result,credential:checkCredential,at:Date())
            return result.id
        }
        let feedback=try check(.fail)
        XCTAssertEqual(design.board.snapshot.engine.runs[work.id]?.failures[member.id],1)
        XCTAssertNil(try reviewOffer())
        design.synchronizeLocalRuntime()
        try press("collaboration-manual-task",design)
        let repairAlert=try XCTUnwrap(window.attachedSheet?.contentView)
        let repairConfirm:NSButton=try find("collaboration-confirm-task",in:repairAlert)
        repairConfirm.performClick(nil); pump()
        let repair=try XCTUnwrap(design.board.snapshot.engine.runs[work.id]?.tickets.first)
        XCTAssertEqual(repair.round,replacement.round+1)
        let fetch=currentCommand+" > \"$HOME/task.tmp\" && mv \"$HOME/task.tmp\" \"$HOME/repair.json\"\n"
        hb_session_write(ssh.session?.sess,fetch,fetch.utf8.count)
        let repairPath=home.appendingPathComponent("repair.json")
        let repairDeadline=Date(timeIntervalSinceNow:6)
        while !FileManager.default.fileExists(atPath:repairPath.path), Date()<repairDeadline { pump() }
        let remoteTask=try XCTUnwrap(JSONDecoder().decode(BoardRPCReply.self,from:Data(contentsOf:repairPath)).task)
        XCTAssertEqual(remoteTask.ticket?.id,repair.id)
        XCTAssertEqual(remoteTask.repairMessageIDs,[feedback])
        XCTAssertEqual(remoteTask.pendingInputIDs,[feedback])
        XCTAssertEqual(remoteTask.inputSummaries?.first(where:{ $0.id == feedback })?.summary,"Review delivery")
        completion.id=UUID()
        completion.round=repair.round
        completion.ticketID=repair.id
        if server != nil {
            try verifyDelivery("second","corrected-delivery")
            XCTAssertEqual(try shellState("after-cli"),initialShell)
        } else {
            let receipt="""
            \(client) read \(feedback) &&
            \(client) ack \(feedback) &&
            \(currentCommand) > "$HOME/task.tmp" && mv "$HOME/task.tmp" "$HOME/receipt.json"

            """
            hb_session_write(ssh.session?.sess,receipt,receipt.utf8.count)
        }
        let receiptPath=home.appendingPathComponent("receipt.json")
        let receiptDeadline=Date(timeIntervalSinceNow:6)
        while !FileManager.default.fileExists(atPath:receiptPath.path), Date()<receiptDeadline { pump() }
        let afterReceipt=try XCTUnwrap(JSONDecoder().decode(BoardRPCReply.self,from:Data(contentsOf:receiptPath)).task)
        XCTAssertEqual(afterReceipt.ticket?.id,repair.id)
        XCTAssertEqual(afterReceipt.pendingInputIDs,[])
        XCTAssertEqual(afterReceipt.repairMessageIDs,[feedback])
        XCTAssertEqual(design.board.snapshot.messages.first { $0.id == feedback }?.deliveries[member.id],.acknowledged)
        XCTAssertEqual(try deliver(completion).message?.id,completion.id)
        try design.board.acknowledge(completion.id,credential:credential)
        let beforeReturn=design.board.snapshot.engine
        let ownerReason="Include the missing acceptance evidence"
        try design.board.workAction(kind:.repair,work:try XCTUnwrap(beforeReturn.graph.work(review.id)),
            run:try XCTUnwrap(beforeReturn.runs[review.id]),target:work.id,reason:ownerReason,
            shareWith:try XCTUnwrap(beforeReturn.graph.work(work.id)),at:Date())
        design.synchronizeLocalRuntime()
        try press("collaboration-manual-task",design)
        let ownerAlert=try XCTUnwrap(window.attachedSheet?.contentView)
        let ownerConfirm:NSButton=try find("collaboration-confirm-task",in:ownerAlert)
        ownerConfirm.performClick(nil); pump()
        let ownerTicket=try XCTUnwrap(design.board.snapshot.engine.runs[work.id]?.tickets.first)
        let ownerPath=home.appendingPathComponent("owner.json")
        let fetchOwner=currentCommand+" > \"$HOME/task.tmp\" && mv \"$HOME/task.tmp\" \"$HOME/owner.json\"\n"
        hb_session_write(ssh.session?.sess,fetchOwner,fetchOwner.utf8.count)
        let ownerDeadline=Date(timeIntervalSinceNow:6)
        while !FileManager.default.fileExists(atPath:ownerPath.path), Date()<ownerDeadline { pump() }
        let ownerTask=try XCTUnwrap(JSONDecoder().decode(BoardRPCReply.self,from:Data(contentsOf:ownerPath)).task)
        XCTAssertEqual(ownerTask.ticket?.id,ownerTicket.id)
        XCTAssertEqual(ownerTask.ownerRepairReason,ownerReason)
        XCTAssertEqual(ownerTask.repairMessageIDs,[])
        completion.id=UUID()
        completion.round=ownerTicket.round
        completion.ticketID=ownerTicket.id
        completion.summary="Added acceptance evidence"
        if server != nil {
            try verifyDelivery("third","owner-corrected-delivery")
            XCTAssertEqual(try shellState("after-owner"),initialShell)
            print("SSH Claude Code verified three tickets, review and owner feedback, and original shell state")
        }
        XCTAssertEqual(try deliver(completion).message?.id,completion.id)
        try design.board.acknowledge(completion.id,credential:credential)
        _=try check(.pass)
        XCTAssertEqual(design.board.snapshot.engine.runs[review.id]?.phase,.passed)
        XCTAssertEqual(design.board.snapshot.engine.runs[work.id]?.failures[member.id],0)
        let stop = home.appendingPathComponent("exit-helper")
        try Data().write(to:stop)
        let disconnect = Date(timeIntervalSinceNow:6)
        while design.board.snapshot.availability[member.id]?.connected == true, Date()<disconnect { pump() }
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.connected ?? true)
        XCTAssertTrue(ssh.session?.alive == true)
        try FileManager.default.removeItem(at:stop)
        try press("collaboration-ssh-board",design)
        let restart = Date(timeIntervalSinceNow:6)
        while design.board.snapshot.availability[member.id]?.connected != true, Date()<restart { pump() }
        XCTAssertTrue(design.board.snapshot.availability[member.id]?.connected == true)
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.contractAcknowledged ?? true)
        XCTAssertEqual(try shellState("after"),initialShell)
        XCTAssertEqual(design.board.snapshot.messages.first { $0.id == completion.id }?.deliveries[local.id],.acknowledged)
        XCTAssertEqual(design.board.snapshot.messages.first { $0.id == queued.id }?.deliveries[member.id],.acknowledged)
        XCTAssertEqual(ssh.session?.inputIdentity,identity)
        control.fileHandleForWriting.write(Data("disconnect\n".utf8))
        let lost=Date(timeIntervalSinceNow:8)
        while design.board.snapshot.availability[member.id]?.connected == true, Date()<lost { pump() }
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.connected ?? true)
        XCTAssertNil(design.pendingCommand(member.id,binding))
        let missed=try design.board.post(BoardPost(channel:design.editor.graph.id,workID:work.id,round:ownerTicket.round,kind:.question,summary:"After transport loss"),credential:credential,at:Date())
        XCTAssertEqual(missed.deliveries[member.id],.queued)
        if !ssh.conn.reconnectPending && ssh.session?.alive != true { ssh.restart() }
        let retryDeadline=Date(timeIntervalSinceNow:15)
        while (ssh.session?.alive != true || ssh.session?.inputIdentity == identity || ssh.conn.verifiedEndpointIdentity.isEmpty),Date()<retryDeadline { pump() }
        XCTAssertNotEqual(try XCTUnwrap(ssh.session?.inputIdentity),identity)
        XCTAssertFalse(ssh.conn.verifiedEndpointIdentity.isEmpty)
        XCTAssertNotEqual(try shellState("reconnected"),initialShell)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.editor.graph.members.first { $0.id == member.id }?.binding,binding)
        try press("collaboration-ssh-board",design)
        let restored=Date(timeIntervalSinceNow:6)
        while design.board.snapshot.availability[member.id]?.connected != true, Date()<restored { pump() }
        XCTAssertTrue(design.board.snapshot.availability[member.id]?.connected == true)
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.contractAcknowledged ?? true)
        XCTAssertNil(design.pendingCommand(member.id,binding))
        pasteboard.clearContents()
        let copyHello:HBtn=try find("collaboration-ssh-copy",in:design.view)
        let copyDeadline=Date(timeIntervalSinceNow:4)
        while !copyHello.isEnabled, Date()<copyDeadline { pump() }
        XCTAssertTrue(copyHello.isEnabled)
        // Simulate a live replacement before the next runtime poll.
        let replacementPTY=TermTab.local(rows:24,cols:80)
        replacementPTY.startSession()
        do {
            let originalSession=try XCTUnwrap(ssh.session)
            defer { ssh.session=originalSession; replacementPTY.kill() }
            ssh.session=try XCTUnwrap(replacementPTY.session)
            XCTAssertTrue(ssh.session?.alive == true)
            pasteboard.setString("unchanged",forType:.string)
            copyHello.onTap?()
            XCTAssertEqual(pasteboard.string(forType:.string),"unchanged")
        }
        try press("collaboration-ssh-copy",design)
        let freshHello=try XCTUnwrap(pasteboard.string(forType:.string))
        XCTAssertTrue(freshHello.hasSuffix(" hello"))
        XCTAssertNotEqual(String(freshHello.dropLast(" hello".count)),client)
        let helloAgain=freshHello+"\n"
        hb_session_write(ssh.session?.sess,helloAgain,helloAgain.utf8.count)
        let confirmed=Date(timeIntervalSinceNow:6)
        while design.board.snapshot.availability[member.id]?.contractAcknowledged != true, Date()<confirmed { pump() }
        let freshPending=try XCTUnwrap(design.pendingCommand(member.id,binding))
        let freshClient=String(freshHello.dropLast(" hello".count))
        XCTAssertEqual(freshPending,freshClient+" pending")
        let recover="\(freshPending) | python3 -Ic 'import sys,json; assert \"\(missed.id)\" in [m[\"id\"] for m in json.load(sys.stdin)[\"messages\"]]' && \(freshClient) ack \(missed.id)\n"
        hb_session_write(ssh.session?.sess,recover,recover.utf8.count)
        let recovered=Date(timeIntervalSinceNow:6)
        while design.board.snapshot.messages.last?.deliveries[member.id] != .acknowledged,Date()<recovered { pump() }
        XCTAssertEqual(design.board.snapshot.messages.first { $0.id == missed.id }?.deliveries[member.id],.acknowledged)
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
    func testSelectedPassEndpointsReconnectAtZoomAndRollbackInvalidOrCancelledDrops() throws {
        var graph=CollaborationGraph()
        let a=CollaborationGraph.Work(name:"A"),b=CollaborationGraph.Work(name:"B",position:.init(x:700,y:0)),c=CollaborationGraph.Work(name:"C",position:.init(x:350,y:300))
        graph.works=[a,b,c];let original=CollaborationGraph.Edge(from:a.id,to:b.id);graph.edges=[original]
        let editor=try CollaborationEditor(graph),canvas=CollaborationCanvas(editor:editor)
        let host=NSWindow(contentRect:.init(x:0,y:0,width:1200,height:760),styleMask:[.borderless],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false;host.contentView=canvas;host.makeKeyAndOrderFront(nil);defer { host.close() }
        canvas.fit();canvas.zoom(0.7,at:.init(x:400,y:300))
        func selectOriginal() throws {
            let p=canvas.viewport.screen(.init(x:490,y:90));try mouse(canvas,.leftMouseDown,p);try mouse(canvas,.leftMouseUp,p)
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
        try mouse(canvas,.leftMouseUp,end);XCTAssertEqual(editor.graph,preview)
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
        let source=canvas.viewport.screen(.init(x:a.position.x+154,y:a.position.y+195))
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
            for name in ["scenes","delivery-mode","terminal","add","next","parallel","undo","redo","arrange"] {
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
            XCTAssertLessThanOrEqual(canvas.maxX,inspector.minX)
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
        var point=canvas.viewport.screen(.init(x:work.position.x+40,y:work.position.y+330))
        try mouse(canvas,.leftMouseDown,point)
        XCTAssertEqual(design.editor.graph.work(id)?.policy,.unanimous); XCTAssertEqual(design.board.snapshot.engine.graph.work(id)?.policy,.unanimous)
        canvas.undo(nil); XCTAssertEqual(design.editor.graph,original)
        canvas.presentMenu={ menu,_ in menu.performActionForItem(at:1) }
        point=canvas.viewport.screen(.init(x:work.position.x+40,y:work.position.y+364)); try mouse(canvas,.leftMouseDown,point)
        XCTAssertEqual(design.editor.graph.work(id)?.leaderID,work.assignments.first?.memberID)
        canvas.undo(nil); XCTAssertEqual(design.editor.graph,original)
        point=canvas.viewport.screen(.init(x:work.position.x+230,y:work.position.y+330)); try mouse(canvas,.leftMouseDown,point)
        let field:NSTextField=try find("collaboration-inline-edit",in:canvas)
        XCTAssertTrue(field.frame.contains(point))
        canvas.zoom(1.35,at:.zero)
        XCTAssertTrue(field.frame.contains(canvas.viewport.screen(.init(x:work.position.x+230,y:work.position.y+330))))
        canvas.fit()
        XCTAssertTrue(field.frame.contains(canvas.viewport.screen(.init(x:work.position.x+230,y:work.position.y+330))))
        XCTAssertFalse(field.isBezeled); let editor=try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("5",replacementRange:NSRange(location:0,length:editor.string.utf16.count)); window.makeFirstResponder(canvas); pump()
        XCTAssertEqual(design.editor.graph.work(id)?.roundLimit,5)
        canvas.undo(nil); XCTAssertEqual(design.editor.graph,original)
    }
    func testScenarioSwitchFinishesRoundEditInOriginalGraph() throws {
        let (_,design)=try design(),canvas=design.canvas
        let scenes:NSSegmentedControl=try find("collaboration-scenes",in:design.view)
        let original=scenes.selectedSegment
        let work=try XCTUnwrap(design.editor.graph.works.first)
        canvas.fit()
        try mouse(canvas,.leftMouseDown,canvas.viewport.screen(.init(x:work.position.x+230,y:work.position.y+330)))
        let field:NSTextField=try find("collaboration-inline-edit",in:canvas)
        let input=try XCTUnwrap(field.currentEditor() as? NSTextView)
        input.insertText("5",replacementRange:NSRange(location:0,length:input.string.utf16.count))
        scenes.selectedSegment=(original+1)%scenes.segmentCount
        XCTAssertTrue(scenes.sendAction(scenes.action,to:scenes.target))
        XCTAssertNotEqual(scenes.selectedSegment,original)
        XCTAssertNil(field.superview)
        scenes.selectedSegment=original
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
        let start=canvas.viewport.screen(.init(x:27,y:179))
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
        func point(_ x:CGFloat,_ y:CGFloat)->CGPoint { canvas.viewport.screen(.init(x:x,y:y)) }
        func click(_ location:CGPoint) throws {
            try mouse(canvas,.leftMouseDown,location)
            try mouse(canvas,.leftMouseUp,location)
        }
        try mouse(canvas,.mouseMoved,point(27,141))
        XCTAssertEqual(canvas.toolTip,member.name)
        try click(point(400,128))
        XCTAssertEqual(editor.graph.work(b.id)?.assignments,b.assignments)
        try mouse(canvas,.mouseMoved,point(27,141))
        try mouse(canvas,.mouseMoved,point(46.5,128))
        try click(point(46.5,128))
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
        let number=canvas.viewport.screen(.init(x:target.position.x+40,y:target.position.y+94)); try mouse(canvas,.leftMouseDown,number)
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
        XCTAssertEqual(canvas.returnMotionActive,!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && host.occlusionState.contains(.visible))
        ViewEntrance.devReduceMotion=true
        NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        XCTAssertFalse(canvas.returnMotionActive)
        ViewEntrance.devReduceMotion=false; canvas.updateReturnMotion()
        canvas.isHidden=true; canvas.updateReturnMotion(); XCTAssertFalse(canvas.returnMotionActive)
        canvas.isHidden=false; canvas.updateReturnMotion(); host.contentView=nil; XCTAssertFalse(canvas.returnMotionActive)
    }
}
