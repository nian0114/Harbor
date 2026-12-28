import AppKit
import HarborNetworkTestSupport
import HarborFrameTestSupport
import HarborKit
import CHarbor
import XCTest
@testable import Harbor

final class AgentCollaborationEntryTests:AppControllerTestCase {
    func testAGYSSHChecksPlaceholderAndCompletion() throws { try replaySSH(.agy) }
    func testCodeBuddySSHDeliveryChecksEditorAndReceipt() throws { try replaySSH(.codebuddy) }
    func testKiroSSHReceiptRequiresIdleEditor() throws { try replaySSH(.kiro) }
    func testMiMoSSHRejectsConsentAndVerifiesReceipt() throws { try replaySSH(.mimocode) }
    private func replaySSH(_ tool:CollaborationGraph.Tool) throws {
        var status:Int32=0,options=hb_ssh_opts()
        let f=try XCTUnwrap(hb_test_sshd_start(&status))
        defer { hb_test_sshd_stop(f) }
        hb_test_sshd_options(f,&options)
        options.mode=HB_SSH_MODE_SHELL
        let s=Session(sshOpts:&options,rows:36,cols:108,scrollback:50)
        leaf.session=s;leaf.term?.session=s
        defer { s.close() }
        let connected=expectation(description:"SSH")
        s.onEvent={ event in if event.type==HB_SESS_EV_CONNECTED { connected.fulfill() } }
        s.drain();wait(for:[connected],timeout:8)
        let cmd="exec /bin/cat\r"
        hb_session_write(s.sess,cmd,cmd.utf8.count)
        func screen(_ value:String) {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.25))
            let frame="\u{1b}[2J\u{1b}[H\u{1b}[?2004h"+value
            hb_vt_feed(s.vt,frame,frame.utf8.count)
        }
        let id=UUID(),head=String(repeating:"─",count:80)+"\r\nDefault · auto\r\n\r\n"
        let idle=head+"› \u{1b}[7m \u{1b}[0mask a question or describe a task ↵\u{1b}[3G"
        func item() throws -> TerminalTaskDelivery {
            try XCTUnwrap(TerminalTaskDelivery(session:s,tool:tool,remote:true,text:"inspect\n\nsample",receipt:id))
        }
        if tool == .agy {
            let bar=String(repeating:"─",count:80)
            let footer="? for shortcuts    accept-edits · Sample · high"
            let label="Accept-edits mode: file edits auto-approved (shift+tab to cycle)"
            func frame(_ edit:String,_ status:String)->String {
                bar+"\r\n> "+edit+"\r\n"+bar+"\r\n"+status+"\u{1b}[2A\u{1b}[3G"
            }
            let hint="\u{1b}[90m"+label+"\u{1b}[0m"
            screen(frame(hint,"? for shortcuts    accept-edits"))
            XCTAssertEqual(try item().advance(s),.stopped)
            screen(frame(label,footer))
            XCTAssertEqual(try item().advance(s),.stopped)
            let delivery=try item()
            screen(frame(hint,footer))
            XCTAssertEqual(delivery.advance(s),.pasted)
            screen(frame("inspect\r\n\r\n  sample","accept-edits · Sample · high")+"\u{1b}[9G")
            XCTAssertEqual(delivery.advance(s),.submitted)
            let reply="HB-"+id.uuidString+" pass\r\n"
            screen(reply+frame("","esc to cancel    accept-edits · Sample · high"))
            XCTAssertEqual(delivery.advance(s),.waiting)
            screen(reply+frame("",footer))
            XCTAssertEqual(delivery.advance(s),.received(.pass))
            XCTAssertEqual(delivery.advance(s),.stopped)
            return
        }
        if tool == .codebuddy {
            let bar=String(repeating:"─",count:80)
            func frame(_ edit:String)->String {
                bar+"\r\n"+edit+"\u{1b}[7m \u{1b}[0m\r\n"+bar+"\r\nsample · ← for agents\u{1b}[2A"
            }
            let idle=frame("> ")+"\u{1b}[3G"
            screen(frame("> draft")+"\u{1b}[3G")
            XCTAssertEqual(try item().advance(s),.stopped)
            screen(idle)
            let folded=try item()
            XCTAssertEqual(folded.advance(s),.pasted)
            screen(frame("> [Pasted text #1: 3 lines]")+"\u{1b}[28G")
            XCTAssertEqual(folded.advance(s),.stopped)
            screen(idle)
            let delivery=try item()
            XCTAssertEqual(delivery.advance(s),.pasted)
            screen(frame("> inspect\r\n\r\n  sample")+"\u{1b}[9G")
            XCTAssertEqual(delivery.advance(s),.submitted)
            screen("● HB-"+id.uuidString+" pass\r\n✔ Worked for 3s\r\n"+idle)
            XCTAssertEqual(delivery.advance(s),.received(.pass))
            XCTAssertEqual(delivery.advance(s),.stopped)
            return
        }
        if tool == .mimocode {
            let footer="\r\n┃\r\n┃  Build · Sample Fixture\r\n╹▀▀▀▀"
            screen("┃\r\n┃  同意并继续"+footer+"\u{1b}[2;4H")
            XCTAssertEqual(try item().advance(s),.stopped)
            screen("┃\r\n┃  输入消息...(输入/唤起命令)"+footer+"\u{1b}[2;4H")
            let d=try item()
            XCTAssertEqual(d.advance(s),.pasted)
            screen("┃\r\n┃  inspect\r\n┃\r\n┃  sample"+footer+"\u{1b}[4;10H")
            XCTAssertEqual(d.advance(s),.submitted)
            let result="HB-"+id.uuidString+" pass"
            screen(result.padding(toLength:105,withPad:" ",startingAt:0)+"█\r\n▣  Build · Sample · 211ms\r\n┃\r\n┃"+footer+"\u{1b}[4;4H")
            XCTAssertEqual(d.advance(s),.received(.pass))
            return
        }
        screen(idle.replacingOccurrences(of:"\u{1b}[7m",with:""))
        XCTAssertEqual(try item().advance(s),.stopped)
        screen(idle)
        let d=try item()
        XCTAssertEqual(d.advance(s),.pasted)
        screen(head+"› inspect\r\n\r\n  sample")
        XCTAssertEqual(d.advance(s),.submitted)
        let answer="• HB-"+id.uuidString+" pass\r\n"
        screen(answer+idle)
        XCTAssertEqual(d.advance(s),.waiting)
        screen(answer+"▸ Credits: turn 0.04 • session 0.04 | Time: 7s\r\n"+idle)
        XCTAssertEqual(d.advance(s),.received(.pass))
        XCTAssertEqual(d.advance(s),.stopped)
    }
    func testOpenCodePasteNeverEmitsWhitespaceEvents() throws {
        let begin="\u{1b}[200~",end="\u{1b}[201~"
        XCTAssertEqual(TerminalTaskDelivery.openCodePaste("a\n\nb\nc"),begin+"a\n"+end+begin+"\nb"+end+begin+"\nc"+end)
        for text in [""," ","\n","a\n\n\nb","a\n \nb","a\n"] {
            XCTAssertNil(TerminalTaskDelivery.openCodePaste(text))
        }
    }
    func testOpenCodeLocalDelivery() throws { try exerciseCLI(.opencode,remote:false) }
    func testOpenCodeSSHDelivery() throws { try exerciseCLI(.opencode,remote:true) }
    func testClaudeLoopbackDelivery() throws {
        try exerciseCLI(.claude,remote:false)
    }
    func testClaudeSSHLoopbackDelivery() throws {
        try exerciseCLI(.claude,remote:true)
    }
    func testCodexLoopbackDelivery() throws {
        try exerciseCLI(.codex,remote:false)
    }
    func testCodexSSHLoopbackDelivery() throws {
        try exerciseCLI(.codex,remote:true)
    }
    private func exerciseCLI(_ tool:CollaborationGraph.Tool,remote:Bool) throws {
        guard (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator:":").contains(where:{
            FileManager.default.isExecutableFile(atPath:String($0)+"/"+tool.rawValue)
        }) else { throw XCTSkip(tool.rawValue+" unavailable") }
        let token=UUID()
        let task="Inspect sample\n\n"+L("最终回复末行只写以下编号、一个空格和结果。")+"\n"+L("结果为 pass、fail 或 blocked。")+"\nHB-"+token.uuidString
        let reply="HB-"+token.uuidString+" pass"
        let stream=[
            #"{"type":"message_start","message":{"id":"msg_local","type":"message","role":"assistant","model":"claude-sonnet-4-6","content":[],"stop_reason":null,"stop_sequence":null,"usage":{"input_tokens":12,"output_tokens":0}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(reply)"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":14}}"#,
            #"{"type":"message_stop"}"#
        ].map { "event: "+$0.components(separatedBy:"\"")[3]+"\ndata: "+$0+"\n\n" }.joined()
        let codexStream=[
            #"{"type":"response.created","response":{"id":"resp_local"}}"#,
            #"{"type":"response.output_item.done","item":{"type":"message","id":"msg_local","role":"assistant","content":[{"type":"output_text","text":"\#(reply)"}]}}"#,
            #"{"type":"response.completed","response":{"id":"resp_local","status":"completed"}}"#
        ].map { "data: "+$0+"\n\n" }.joined()
        let chat=["data: {\"id\":\"chatcmpl-f\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"sample\",\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"content\":\"\(reply)\"},\"finish_reason\":null}]}","data: {\"id\":\"chatcmpl-f\",\"object\":\"chat.completion.chunk\",\"created\":1,\"model\":\"sample\",\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}","data: [DONE]",""].joined(separator:"\n\n")
        let server=try LoopbackHTTPServer { _ in .init(headers:["Content-Type":"text/event-stream"],body:Data((tool == .codex ? codexStream : tool == .opencode ? chat : stream).utf8)) }
        defer { server.stop() }
        let folder=root.appendingPathComponent("fixture")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let path=folder.resolvingSymlinksInPath().path
        let settings:[String:Any]=["hasCompletedOnboarding":true,"theme":"dark","projects":[path:["hasTrustDialogAccepted":true]]]
        try JSONSerialization.data(withJSONObject:settings).write(to:root.appendingPathComponent(".claude.json"))
        var config=AgentLaunchConfiguration()
        config.directory=path
        config.customArguments=["--setting-sources","","--tools",""]
        config.modelID="claude-sonnet-4-6"
        let env=["HOME":root.path,"PATH":ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin","CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1","LANG":"en_US.UTF-8"]
        let plan:AgentLaunchPlan
        if tool == .opencode {
            var env=env
            env["OPENCODE_DISABLE_MODELS_FETCH"]="1"
            env["OPENCODE_DISABLE_AUTOUPDATE"]="1"
            env["OPENCODE_DISABLE_DEFAULT_PLUGINS"]="1"
            config.modelID=""
            let name=tool.rawValue
            let cfg=root.appendingPathComponent(".config/"+name)
            try FileManager.default.createDirectory(at:cfg,withIntermediateDirectories:true)
            let model:[String:Any]=["model":"fixture/sample","small_model":"fixture/sample","provider":["fixture":["name":"Fixture","npm":"@ai-sdk/openai-compatible","options":["baseURL":server.baseURL+"/v1","apiKey":"fixture"],"models":["sample":["name":"Sample"]]]]]
            try JSONSerialization.data(withJSONObject:model).write(to:cfg.appendingPathComponent(name+".json"))
            config.customArguments=["-m","fixture/sample"]
            plan=try AgentLaunchPlan.prepare(tool:tool,configuration:config,inherited:env,secret:{_ in ""})
        } else if tool == .codex {
            let settings="""
            model_provider = "fixture"
            check_for_update_on_startup = false
            [model_providers.fixture]
            name = "Fixture"
            base_url = "\(server.baseURL)/v1"
            wire_api = "responses"
            [projects."\(path)"]
            trust_level = "trusted"
            """
            try Data(settings.utf8).write(to:root.appendingPathComponent("config.toml"))
            config.customArguments=["--sandbox","read-only"]
            config.modelID="gpt-5.4"
            var isolated=env
            isolated["CODEX_HOME"]=root.path
            plan=try AgentLaunchPlan.prepare(tool:tool,configuration:config,inherited:isolated,secret:{_ in ""})
        } else {
            plan=try AgentLaunchPlan.prepare(tool:tool,configuration:config,inherited:env,profile:[.init(key:"ANTHROPIC_BASE_URL",value:server.baseURL),.init(key:"ANTHROPIC_AUTH_TOKEN",secretID:"mock")],secret:{_ in "local-fixture"})
        }
        let s:Session
        var fixture:UnsafeMutableRawPointer?
        defer { if let fixture { hb_test_sshd_stop(fixture) } }
        if remote {
            var status:Int32=0
            fixture=hb_test_sshd_start(&status)
            if status==77 { throw XCTSkip("Isolated sshd unavailable") }
            var options=hb_ssh_opts()
            hb_test_sshd_options(try XCTUnwrap(fixture),&options)
            options.mode=HB_SSH_MODE_SHELL
            s=Session(sshOpts:&options,rows:36,cols:108,scrollback:50)
        } else {
            s=Session(program:plan,rows:36,cols:108,scrollback:50)
        }
        leaf.session=s;leaf.term?.session=s
        defer { s.close() }
        func inspect(_ seconds:Double) {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:seconds))
        }
        if remote {
            let connected=expectation(description:"SSH connected")
            s.onEvent={ event in if event.type==HB_SESS_EV_CONNECTED { connected.fulfill() } }
            s.drain()
            wait(for:[connected],timeout:8)
            func quote(_ argument:String)->String { "'"+argument.replacingOccurrences(of:"'",with:"'\\''")+"'" }
            let vars=plan.environment.map { $0.key+"="+$0.value }
            let launcher=root.appendingPathComponent("test-cli.sh")
            let body="cd "+quote(path)+" || exit 1\nexec /usr/bin/env -i "+(vars+plan.arguments).map(quote).joined(separator:" ")+"\n"
            try Data(body.utf8).write(to:launcher)
            let command="exec /bin/sh "+quote(launcher.path)+"\r"
            hb_session_write(s.sess,command,command.utf8.count)
        }
        let initial=hb_session_input_generation(s.sess)
        inspect(tool == .claude ? 4 : 8)
        let screen=hb_vt_get_text(s.vt,0,0,35,107,false)
        defer { if let screen { free(screen) } }
        if screen.str.contains("Accessing workspace:") && screen.str.contains(path) && screen.str.contains("trust this folder") {
            let probe=try XCTUnwrap(TerminalTaskDelivery(session:s,tool:.claude,remote:remote,text:task))
            XCTAssertEqual(probe.advance(s),.stopped)
            XCTAssertEqual(hb_session_input_generation(s.sess),initial)
            hb_session_write(s.sess,"\r",1)
            inspect(4)
        }
        let d=try XCTUnwrap(TerminalTaskDelivery(session:s,tool:tool,remote:remote,text:task,receipt:token))
        let beforePaste=hb_session_input_generation(s.sess)
        XCTAssertEqual(d.advance(s),.pasted)
        inspect(1)
        let pasted=hb_session_input_generation(s.sess)
        let folded=hb_vt_get_text(s.vt,0,0,35,107,false)
        defer { if let folded { free(folded) } }
        let needsExpansion=folded.str.contains("paste again to expand")
        if remote && tool == .claude { XCTAssertTrue(needsExpansion) }
        var result=d.advance(s)
        let expansion:UInt64=needsExpansion ? 1 : 0
        XCTAssertEqual(hb_session_input_generation(s.sess),pasted+1)
        if needsExpansion { XCTAssertEqual(result,.waiting) }
        if result == .waiting {
            inspect(1)
            result=d.advance(s)
        }
        XCTAssertEqual(result,.submitted)
        inspect(4)
        let inputs=server.requests.compactMap { request -> String? in
            guard let json=try? JSONSerialization.jsonObject(with:request.body) as? [String:Any],
                  let messages=json[tool == .codex ? "input" : "messages"] as? [[String:Any]],
                  let last=messages.last,last["role"] as? String=="user" else { return nil }
            // Codex also sends the task to generate a thread title.
            if tool == .codex,let format=(json["text"] as? [String:Any])?["format"] as? [String:Any],
               format["name"] as? String=="codex_output_schema",
               (format["schema"] as? [String:Any])?["required"] as? [String]==["title"],
               (json["tools"] as? [Any])?.isEmpty==true { return nil }
            if tool == .opencode && json["tools"] == nil && messages.count==3 && json["tool_choice"] == nil { return nil }
            guard tool != .claude || json["context_management"] != nil else { return nil }
            if let text=last["content"] as? String { return text }
            return (last["content"] as? [[String:Any]])?.compactMap { $0["text"] as? String }.joined(separator:"\n")
        }
        XCTAssertEqual(pasted,beforePaste+1)
        XCTAssertEqual(inputs.filter { $0.contains(token.uuidString) }.count,1)
        XCTAssertTrue(inputs.contains { $0.components(separatedBy:task).count==2 })
        if tool == .opencode { XCTAssertTrue(inputs.contains(task)) }
        XCTAssertEqual(d.advance(s),.received(.pass))
        XCTAssertEqual(d.advance(s),.stopped)
        XCTAssertEqual(hb_session_input_generation(s.sess),pasted+expansion+1)
    }
    private var previous:NSApplicationDelegate?,app:App!,root:URL!,tab:WsTab!,leaf:TermTab!
    override func setUpWithError() throws {
        try super.setUpWithError(); previous=NSApp.delegate; app=App(); app.win=MainWindow(startServices:false); NSApp.delegate=app
        root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        leaf=TermTab.local(rows:24,cols:80); tab=WsTab(leaf:leaf); app.win.appendTransferredTab(tab); app.win.makeKeyAndOrderFront(nil); tab.ws.layoutNow()
    }
    override func tearDownWithError() throws {
        if let app {
            tab?.kill()
            app.win?.close()
            NSApp.delegate = previous
        }
        tab=nil; leaf=nil; app=nil
        if let root { try? FileManager.default.removeItem(at:root) }
        try super.tearDownWithError()
    }
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func entry() throws -> NSButton { try XCTUnwrap(descendants(tab.view).first { $0.accessibilityIdentifier() == "workspace-collaboration" } as? NSButton) }
    private func fixture(wrapped:Bool = false,duplicate:Bool = false) throws -> Session {
        // This is a named local fixture, not an official CLI/provider request.
        let folder=root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let file=folder.appendingPathComponent("codex"); try FileManager.default.copyItem(at:URL(fileURLWithPath:wrapped ? "/bin/sleep" : "/bin/cat"),to:file)
        let sign=Process(),signOutput=Pipe(); sign.executableURL=URL(fileURLWithPath:"/usr/bin/codesign"); sign.arguments=["--force","--sign","-",file.path]
        sign.standardOutput=signOutput; sign.standardError=signOutput; try sign.run()
        _=signOutput.fileHandleForReading.readDataToEndOfFile(); sign.waitUntilExit(); XCTAssertEqual(sign.terminationStatus,0)
        let session:Session
        if wrapped {
            var configuration=AgentLaunchConfiguration(); configuration.directory=root.path
            configuration.customArguments=["/bin/sh","-c","'"+file.path+"' 30 & "+(duplicate ? "'"+file.path+"' 30 & " : "")+"wait"]
            let plan=try AgentLaunchPlan.prepare(tool:.custom,configuration:configuration,inherited:ProcessInfo.processInfo.environment,secret:{ _ in "" })
            session=Session(program:plan,rows:24,cols:80,scrollback:100)
        } else { session=Session(shell:file.path,rows:24,cols:80,scrollback:100) }
        leaf.session=session; leaf.term?.session=session
        let deadline=Date(timeIntervalSinceNow:3)
        while (duplicate ? session.foregroundProcesses.filter({ $0.suggestedTool == .codex }).count < 2 : session.foregroundAgentProcess?.suggestedTool != .codex),Date()<deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02)) }
        if !duplicate { XCTAssertEqual(session.foregroundAgentProcess?.suggestedTool,.codex,"Observed executable: \(session.foregroundProcess?.name ?? "unavailable"), alive=\(session.alive), exited=\(session.exited)") }
        return session
    }
    func testShellOutputAndTitlesDoNotOfferEntryButKnownProcessLifecycleDoes() throws {
        leaf.startSession(); RunLoop.main.run(until:Date(timeIntervalSinceNow:0.1))
        let text="\u{1b}]0;codex\u{7}codex claude gemini examples"
        text.withCString { hb_vt_feed(leaf.session?.vt,$0,text.utf8.count) }
        tab.ws.collaborationChanged(); XCTAssertTrue(try entry().isHidden)
        leaf.session?.free_(); leaf.session=nil; leaf.term?.session=nil
        let session=try fixture(); XCTAssertEqual(session.foregroundProcess?.suggestedTool,.codex)
        tab.ws.collaborationChanged(); XCTAssertFalse(try entry().isHidden); XCTAssertNil(tab.collaboration)
        session.free_(); leaf.session=nil; leaf.term?.session=nil; tab.ws.collaborationChanged()
        XCTAssertTrue(try entry().isHidden)
    }
    func testCodexRejectsDraftAndConflictingReceipts() throws {
        let session=try fixture(),token=UUID()
        func delivery() throws -> TerminalTaskDelivery {
            try XCTUnwrap(TerminalTaskDelivery(session:session,tool:.codex,remote:false,text:"inspect",receipt:token))
        }
        func show(_ content:String) {
            let frame="\u{1b}[2J\u{1b}[H\u{1b}[?2004h"+content
            hb_vt_feed(session.vt,frame,frame.utf8.count)
        }
        let initial=hb_session_input_generation(session.sess)
        show("› Ask Codex to do anything\u{1b}[3G")
        XCTAssertEqual(try delivery().advance(session),.stopped)
        XCTAssertEqual(hb_session_input_generation(session.sess),initial)
        let empty="› \u{1b}[2mAsk Codex to do anything\u{1b}[0m\u{1b}[3G"
        let item=try delivery()
        show(empty)
        XCTAssertEqual(item.advance(session),.pasted)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.1))
        show("› inspect")
        XCTAssertEqual(item.advance(session),.submitted)
        let id="• HB-"+token.uuidString
        show(id+" pass\r\nunrelated output\r\n"+empty)
        XCTAssertEqual(item.advance(session),.waiting)
        show(id+" fail\r\n"+id+" pass\r\n"+empty)
        XCTAssertEqual(item.advance(session),.stopped)
    }

    func testLocalDeliveryRequiresTheOriginalForegroundCLI() throws {
        let session=try fixture()
        XCTAssertNil(TerminalTaskDelivery(session:session,tool:.claude,remote:false,text:"inspect"))
        let delivery=try XCTUnwrap(TerminalTaskDelivery(session:session,tool:.codex,remote:false,text:"inspect"))
        let prompt="\u{1b}[2J\u{1b}[H\u{1b}[?2004h› "
        let empty=prompt+"\u{1b}[2mAsk Codex to do anything\u{1b}[0m\u{1b}[3G"
        hb_vt_feed(session.vt,empty,empty.utf8.count)
        XCTAssertEqual(delivery.advance(session),.pasted)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.1))
        let echo=prompt+"inspect"
        hb_vt_feed(session.vt,echo,echo.utf8.count)
        XCTAssertEqual(delivery.advance(session),.submitted)
        XCTAssertEqual(delivery.advance(session),.stopped)
    }

    func testExplicitEntryAdoptsTheOriginalProcessWithoutInitializingOrTyping() throws {
        let session=try fixture(),identity=session.inputIdentity,observation=try XCTUnwrap(session.foregroundProcess)
        func screen() -> String {
            let bytes=hb_vt_get_text(session.vt,0,0,23,79,false); defer { if let bytes { free(bytes) } }
            return bytes.str
        }
        let before=screen()
        tab.ws.collaborationChanged(); let button=try entry(); XCTAssertFalse(button.isHidden)
        app.win.contentView?.layoutSubtreeIfNeeded(); RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        button.performClick(nil); RunLoop.main.run(until:Date(timeIntervalSinceNow:0.1))
        let design=try XCTUnwrap(tab.collaboration),member=try XCTUnwrap(design.editor.graph.members.first { $0.binding?.paneID == leaf.wsLeafId })
        XCTAssertEqual(leaf.session?.inputIdentity,identity); XCTAssertEqual(leaf.session?.foregroundProcess?.identity,observation.identity)
        XCTAssertEqual(member.tool,.codex); XCTAssertEqual(member.binding?.tabID,tab.id)
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.agentVerified ?? false)
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.contractAcknowledged ?? false)
        XCTAssertEqual(screen(),before,"Offering and opening the editor must not send a contract or command into the PTY")
    }
    func testWrapperEntryAndBoardIdentityUseTheRealChildAndRejectAmbiguousGroups() throws {
        let session=try fixture(wrapped:true),wrapper=try XCTUnwrap(session.foregroundProcess),child=try XCTUnwrap(session.foregroundAgentProcess)
        XCTAssertTrue(wrapper.isShell); XCTAssertNotEqual(wrapper.pid,child.pid); XCTAssertEqual(child.name,"codex")
        tab.ws.collaborationChanged(); XCTAssertFalse(try entry().isHidden); try entry().performClick(nil)
        let design=try XCTUnwrap(tab.collaboration),member=try XCTUnwrap(design.editor.graph.members.first { $0.binding?.paneID == leaf.wsLeafId })
        design.synchronizeLocalRuntime()
        XCTAssertNotNil(design.screenStates[member.id])
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.agentVerified ?? false)
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.contractAcknowledged ?? false)
        design.close(); session.free_(); leaf.session=nil; leaf.term?.session=nil
        let ambiguous=try fixture(wrapped:true,duplicate:true)
        XCTAssertEqual(ambiguous.foregroundProcesses.filter { $0.suggestedTool != nil }.count,2)
        XCTAssertNil(ambiguous.foregroundAgentProcess)
    }
}
