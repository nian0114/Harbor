import AppKit
import Darwin
import HarborNetworkTestSupport
@testable import HarborKit
import CHarbor
import XCTest
@testable import Harbor

final class WorkspaceBoardRuntimeTests:AppControllerTestCase {
    private var previous:NSApplicationDelegate?,app:App!,directory:URL!
    override func setUpWithError() throws {
        try super.setUpWithError(); previous=NSApp.delegate; app=App(); app.win=MainWindow(startServices:false); NSApp.delegate=app
        directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        app.win.makeKeyAndOrderFront(nil)
    }
    override func tearDownWithError() throws {
        app.mainWindows.forEach { $0.tabs.forEach { $0.kill() }; $0.close() }; app=nil; NSApp.delegate=previous
        try? FileManager.default.removeItem(at:directory); try super.tearDownWithError()
    }
    private func pump() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05)); app.win.contentView?.layoutSubtreeIfNeeded() }
    private func wait(_ condition:()->Bool) { let deadline=Date(timeIntervalSinceNow:4); while !condition(),Date()<deadline { pump() }; XCTAssertTrue(condition()) }
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func design() throws -> (WsTab,CollaborationWorkspace,UUID) {
        let tab=WsTab(leaf:WorkspacePickerTab()); app.win.appendTransferredTab(tab)
        let executable=Bundle(for:Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Harbor")
        let design=try tab.enableCollaboration(directory:directory,helperExecutable:executable)
        let id=try XCTUnwrap(design.editor.graph.members.first?.id)
        design.change { graph in graph.members[0].tool = .custom; graph.members[0].launch.customArguments=["/bin/cat"]; graph.members[0].launch.directory=self.directory.path }
        return (tab,design,id)
    }
    func testMemberChipSeparatesPlannedDisconnectedAndCoolingStates() throws {
        let chip=CollaborationMemberChip(name:"Bound",channel:UUID(),member:UUID(),bound:true)
        let planned=CollaborationMemberChip(name:"Planned",channel:UUID(),member:UUID(),bound:false)
        let now=Date()
        chip.updateStatus(nil,at:now)
        XCTAssertEqual(chip.icon,"plug")
        XCTAssertTrue(chip.toolTip?.contains(L("未连接")) == true)
        var state=AgentAvailability()
        state.connected=true
        state.agentVerified=true
        state.input = .idle
        planned.updateStatus(state,at:now)
        XCTAssertEqual(planned.icon,"user")
        XCTAssertTrue(planned.toolTip?.contains(L("计划成员 · 尚未绑定终端")) == true)
        state.cooldown.observe(.init(id:"limit",at:now,source:.structured,retryAfter:60))
        chip.updateStatus(state,at:now)
        XCTAssertEqual(chip.icon,"clock")
        let initial=chip.toolTip
        chip.updateStatus(state,at:now.addingTimeInterval(2))
        XCTAssertNotEqual(chip.toolTip,initial)
        chip.updateStatus(state,at:now.addingTimeInterval(61))
        XCTAssertEqual(chip.icon,"check")
    }
    private func compileNoticeRecorder() throws {
        let compiler = Process()
        compiler.executableURL=URL(fileURLWithPath:"/usr/bin/clang")
        compiler.arguments=["-x","c","-","-o",directory.appendingPathComponent("claude").path]
        let pipe=Pipe()
        compiler.standardInput=pipe
        try compiler.run()
        pipe.fileHandleForWriting.write(Data("""
        #include <stdio.h>
        #include <unistd.h>
        #include <sys/wait.h>
        #include <sys/select.h>
        #include <fcntl.h>
        #include <errno.h>
        #include <signal.h>

        static pid_t spawn_child(int ignore_hup,int exit_on_orphan) {
            pid_t child=fork();
            if (child==0) {
                if (ignore_hup) signal(SIGHUP,SIG_IGN);
                int ticks=0;
                while (access("release",F_OK)!=0) {
                    if (exit_on_orphan && getppid()==1) break;
                    if (++ticks>1500) break;
                    usleep(10000);
                }
                _exit(0);
            }
            return child;
        }
        static void record_line(FILE *out,const char *line,size_t length) {
            if (length && line[0]=='!') {
                pid_t child=spawn_child(0,1);
                if (child>0) waitpid(child,NULL,0);
                return;
            }
            fwrite(line,1,length,out);
            fputc('\\n',out);
            fflush(out);
        }
        int main(void) {
            FILE *out = fopen("notices", "w");
            if (!out) return 1;
            if (access("spawn_on_start",F_OK)==0) spawn_child(1,1);
            int flags=fcntl(STDIN_FILENO,F_GETFL,0);
            if (flags>=0) fcntl(STDIN_FILENO,F_SETFL,flags|O_NONBLOCK);
            char pending[16384];
            size_t used=0;
            for (;;) {
                while (waitpid(-1,NULL,WNOHANG)>0) {}
                if (access("spawn",F_OK)==0) { unlink("spawn"); spawn_child(1,0); }
                if (access("exit_parent",F_OK)==0) { unlink("exit_parent"); return 0; }
                fd_set fds; FD_ZERO(&fds); FD_SET(STDIN_FILENO,&fds);
                struct timeval timeout={0,2000};
                int ready=select(STDIN_FILENO+1,&fds,NULL,NULL,&timeout);
                if (ready<0) { if (errno==EINTR) continue; break; }
                if (ready==0 || !FD_ISSET(STDIN_FILENO,&fds)) continue;
                char buffer[4096];
                ssize_t count=read(STDIN_FILENO,buffer,sizeof buffer);
                if (count<0) { if (errno==EAGAIN||errno==EINTR) continue; break; }
                if (count==0) break;
                for (ssize_t i=0;i<count;i++) {
                    char c=buffer[i];
                    if (c=='\\n') { record_line(out,pending,used); used=0; }
                    else if (used+1<sizeof pending) pending[used++]=c;
                }
            }
            return 0;
        }
        """.utf8))
        try pipe.fileHandleForWriting.close()
        compiler.waitUntilExit()
        XCTAssertEqual(compiler.terminationStatus,0)
    }
    private func claudeDesign() throws -> (CollaborationWorkspace,UUID) {
        let (_,design,id)=try design()
        try compileNoticeRecorder()
        design.change { graph in
            graph.members[0].tool = .claude
            graph.members[0].launch.customArguments=[]
            graph.members[0].launch.variables=[.init(key:"PATH",value:self.directory.path)]
        }
        let folder=directory!
        addTeardownBlock { try? Data().write(to:folder.appendingPathComponent("release")) }
        return (design,id)
    }
    private func launchClaudeFixture(_ design:CollaborationWorkspace,_ id:UUID) throws -> (AgentTermTab,Session,AgentProcessObservation,BoardLocalRuntime.Attachment) {
        let source=try design.launchLocalMember(id)
        let leaf=try XCTUnwrap(source.ws.focusedLeaf as? AgentTermTab)
        wait { design.localRuntime.attachments[id] != nil }
        let attachment=try XCTUnwrap(design.localRuntime.attachments[id])
        let session=try XCTUnwrap(leaf.session),original=try XCTUnwrap(session.foregroundAgentProcess)
        return (leaf,session,original,attachment)
    }
    private func helloFixture(_ attachment:BoardLocalRuntime.Attachment) throws {
        let hello=Process()
        hello.executableURL=attachment.helper
        hello.arguments=["hello"]
        hello.standardOutput=FileHandle.nullDevice
        try hello.run()
        hello.waitUntilExit()
        XCTAssertEqual(hello.terminationStatus,0)
    }
    private func sendHook(_ leaf:AgentTermTab,_ process:AgentProcessObservation,_ kind:ClaudeHookEvent.Kind) {
        leaf.claudeHook?.receive(.init(session:"fixture",kind:kind),pid:pid_t(process.pid),birth:process.birth)
    }
    private func claudeCandidates(_ session:Session) -> [AgentProcessObservation] {
        session.foregroundProcesses.filter { $0.suggestedTool == .claude }
    }
    private func fixtureNotices() -> [Substring] {
        ((try? String(contentsOf:directory.appendingPathComponent("notices"),encoding:.utf8)) ?? "").split(separator:"\n")
    }
    private func spawnFixtureChild(_ session:Session,original:AgentProcessObservation) throws -> AgentProcessObservation {
        let spawn=directory.appendingPathComponent("spawn")
        try Data().write(to:spawn)
        wait { !FileManager.default.fileExists(atPath:spawn.path) }
        wait { self.claudeCandidates(session).count == 2 }
        let candidates=claudeCandidates(session)
        XCTAssertEqual(candidates.count,2)
        XCTAssertEqual(Set(candidates.map(\.name)),["claude"])
        XCTAssertEqual(Set(candidates.map(\.pid)).count,2)
        XCTAssertEqual(candidates.filter { $0.identity == original.identity }.count,1)
        XCTAssertNil(session.foregroundAgentProcess)
        return try XCTUnwrap(candidates.first { $0.identity != original.identity })
    }
    private func releaseFixtureChild(_ session:Session,original:AgentProcessObservation,child:AgentProcessObservation) throws {
        let release=directory.appendingPathComponent("release")
        try Data().write(to:release)
        wait { session.foregroundAgentProcess == original }
        wait { kill(pid_t(child.pid),0) != 0 }
        try? FileManager.default.removeItem(at:release)
    }

    func testEarlierIdleMemberTakesOverInSamePollAsLaterMembersRateLimit() throws {
        let (_,design,backup)=try design()
        try compileNoticeRecorder()
        let primary=UUID()
        let other=directory.appendingPathComponent("primary")
        try FileManager.default.createDirectory(at:other,withIntermediateDirectories:false)
        var work=CollaborationGraph.Work(name:"single")
        work.assignments=[.init(memberID:primary),.init(memberID:backup)]
        design.change { graph in
            var launch=graph.members[0].launch
            launch.customArguments=[]
            launch.variables=[.init(key:"PATH",value:self.directory.path)]
            graph.members=[.init(id:backup,name:"Backup",tool:.claude,launch:launch)]
            launch.directory=other.path
            graph.members.append(.init(id:primary,name:"Primary",tool:.claude,launch:launch))
            graph.works=[work]
            graph.edges=[]
        }
        func start(_ id:UUID) throws -> (ClaudeHookEvent.Kind)->Void {
            let source=try design.launchLocalMember(id)
            let leaf=try XCTUnwrap(source.ws.focusedLeaf as? AgentTermTab)
            wait { design.localRuntime.attachments[id] != nil }
            let hook=try XCTUnwrap(leaf.claudeHook)
            let process=try XCTUnwrap(leaf.session?.foregroundAgentProcess)
            let send:(ClaudeHookEvent.Kind)->Void = { kind in
                hook.receive(.init(session:"fixture",kind:kind),pid:pid_t(process.pid),birth:process.birth)
            }
            send(.start)
            design.synchronizeLocalRuntime()
            let hello=Process()
            hello.executableURL=try XCTUnwrap(design.localRuntime.attachments[id]?.helper)
            hello.arguments=["hello"]
            hello.standardOutput=FileHandle.nullDevice
            try hello.run()
            hello.waitUntilExit()
            XCTAssertEqual(hello.terminationStatus,0)
            return send
        }
        func notices(_ folder:URL) -> [Substring] {
            ((try? String(contentsOf:folder.appendingPathComponent("notices"),encoding:.utf8)) ?? "").split(separator:"\n")
        }
        let standby=try start(backup), owner=try start(primary)
        try design.board.setAutomatic(true)
        standby(.permission)
        standby(.idle)
        owner(.idle)
        design.synchronizeLocalRuntime()
        wait { notices(other).count == 1 }
        let first=try XCTUnwrap(design.board.snapshot.engine.runs[work.id]?.tickets.first)
        XCTAssertEqual(first.memberID,primary)
        XCTAssertTrue(notices(directory).isEmpty)
        owner(.working)
        owner(.rateLimit)
        standby(.unknown)
        standby(.idle)
        design.synchronizeLocalRuntime()
        // Assert before running the main loop, which could trigger another poll.
        let run=try XCTUnwrap(design.board.snapshot.engine.runs[work.id])
        XCTAssertEqual(run.tickets.map(\.memberID),[backup])
        let replacement=try XCTUnwrap(run.tickets.first)
        XCTAssertEqual(replacement.round,first.round)
        XCTAssertNotEqual(replacement.id,first.id)
        wait { notices(self.directory).count == 1 }
        XCTAssertTrue(notices(directory).first?.contains(replacement.id.uuidString) == true)
        for send in [standby,owner] { send(.unknown); send(.idle) }
        design.synchronizeLocalRuntime()
        pump()
        XCTAssertEqual(notices(other).count,1)
        XCTAssertEqual(notices(directory).count,1)
        XCTAssertTrue(design.board.snapshot.availability[primary]?.cooldown.active(at:Date()) == true)
    }

    func testCodeBuddyWorkspaceObservesWorkWithoutAutomaticInput() throws {
        guard let path=ProcessInfo.processInfo.environment["HARBOR_TEST_CODEBUDDY_PATH"] else {
            throw XCTSkip("Set HARBOR_TEST_CODEBUDDY_PATH")
        }
        let (_,design,id)=try design()
        let server=try LoopbackHTTPServer { _ in
            .init(status:429,headers:["Content-Type":"application/json"],
                  body:Data(#"{"error":{"message":"rate_limit_exceeded"}}"#.utf8),delay:1)
        }
        defer { server.stop() }
        let launcher=directory.appendingPathComponent("codebuddy")
        let script="""
        #!/bin/sh
        exec /usr/bin/env -i HOME='\(directory.path)' TERM=xterm-256color SHELL=/bin/bash \
          PATH='\(path.replacingOccurrences(of:"'",with:"'\\''"))' CODEBUDDY_BASE_URL='\(server.baseURL)' \
          CODEBUDDY_API_KEY=fixture CODEBUDDY_DISABLE_NONESSENTIAL_TRAFFIC=1 \
          HTTP_PROXY=http://127.0.0.1:1 HTTPS_PROXY=http://127.0.0.1:1 NO_PROXY=127.0.0.1 codebuddy "$@"
        """
        try script.write(to:launcher,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:launcher.path)
        design.change { graph in
            graph.members[0].selectTool(.codebuddy)
            graph.members[0].launch.directory=self.directory.path
            graph.members[0].launch.variables=[.init(key:"PATH",value:self.directory.path)]
            graph.members[0].launch.customArguments=["Say ok"]
        }
        let source=try design.launchLocalMember(id)
        defer { source.kill() }
        let leaf=try XCTUnwrap(source.ws.focusedLeaf as? AgentTermTab)
        let session=try XCTUnwrap(leaf.session)
        let generation=hb_session_input_generation(session.sess)
        try design.board.setAutomatic(true)
        var working=false
        let deadline=Date(timeIntervalSinceNow:16)
        while Date()<deadline,session.alive {
            pump()
            design.synchronizeLocalRuntime()
            let state=design.board.snapshot.availability[id]
            if state?.input == .working && state?.agentVerified == true { working=true }
            XCTAssertNotEqual(state?.input,.idle)
            if working && !server.requests.isEmpty && state?.input == .unknown { break }
        }
        XCTAssertTrue(working,"Foreground: \(session.foregroundProcesses.map(\.name))")
        XCTAssertFalse(server.requests.isEmpty)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        XCTAssertTrue(design.board.snapshot.engine.runs.values.allSatisfy { $0.tickets.isEmpty })
    }
    func testInteractiveWorkspaceDispatchesTicketToClaude() throws {
        guard let cli=ProcessInfo.processInfo.environment["HARBOR_TEST_CLAUDE"] else {
            throw XCTSkip("Set HARBOR_TEST_CLAUDE to the installed executable")
        }
        let (_,design,id)=try design()
        let reviewer=design.editor.graph.members[1].id
        let job=UUID(),review=UUID(),delivery=UUID(),check=UUID()
        let marker=UUID().uuidString
        design.change { graph in
            var work=CollaborationGraph.Work(id:job,name:"Workspace delivery")
            work.assignments=[.init(memberID:id,role:.backend,prompt:marker)]
            var gate=CollaborationGraph.Work(id:review,name:"Check delivery",kind:.review)
            gate.assignments=[.init(memberID:reviewer,role:.testing,prompt:"Verify delivery")]
            gate.reworkTarget=job
            graph.works=[work,gate]
            graph.edges=[.init(from:job,to:review)]
        }
        let first=try launchWorkspaceClaude(cli,design:design,id:id,workID:job,messageID:delivery,
            recipient:reviewer,marker:marker,upstream:nil)
        let second=try launchWorkspaceClaude(cli,design:design,id:reviewer,workID:review,messageID:check,
            recipient:id,marker:marker,upstream:delivery)
        XCTAssertTrue(first.0.session?.alive == true)
        XCTAssertTrue(second.0.session?.alive == true)
        XCTAssertEqual(first.0.session?.foregroundAgentProcess?.identity,first.1)
        XCTAssertNotEqual(first.1,second.1)
        let snapshot=design.board.snapshot
        XCTAssertEqual(snapshot.engine.runs[job]?.phase,.passed)
        XCTAssertEqual(snapshot.engine.runs[review]?.phase,.passed)
        XCTAssertEqual(snapshot.messages.map(\.id),[delivery,check])
        XCTAssertEqual(snapshot.messages.map(\.recipients),[[reviewer],[id]])
        XCTAssertEqual(snapshot.messages.first?.deliveries[reviewer],.acknowledged)
    }

    func testInteractiveWorkspacePermissionWaitBlocksDispatchAndOpensOriginalTerminal() throws {
        guard let cli=ProcessInfo.processInfo.environment["HARBOR_TEST_CLAUDE"] else {
            throw XCTSkip("Set HARBOR_TEST_CLAUDE to the installed executable")
        }
        let (tab,design,id)=try design()
        let job=UUID()
        design.change { graph in
            var work=CollaborationGraph.Work(id:job,name:"Waiting for confirmation")
            work.assignments=[.init(memberID:id,role:.backend,prompt:"Pending work")]
            graph.works=[work]
            graph.edges=[]
        }
        let (leaf,identity)=try launchWorkspaceClaude(cli,design:design,id:id,workID:job,
            messageID:UUID(),recipient:design.editor.graph.members[1].id,marker:"",upstream:nil,permissionTab:tab)
        XCTAssertEqual(leaf.session?.foregroundAgentProcess?.identity,identity)
        XCTAssertTrue(leaf.session?.alive == true)
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.permission)
    }

    func testInteractiveWorkspaceRateLimitTransfersTicketToStandby() throws {
        guard let cli=ProcessInfo.processInfo.environment["HARBOR_TEST_CLAUDE"] else {
            throw XCTSkip("Set HARBOR_TEST_CLAUDE to the installed executable")
        }
        let (tab,design,primary)=try design()
        let backup=design.editor.graph.members[1].id
        let reviewer=UUID(),job=UUID(),delivery=UUID(),marker=UUID().uuidString
        design.change { graph in
            graph.members.append(.init(id:reviewer,name:"Review",tool:.claude))
            graph.members[0].launch.estimatedCooldownSeconds=300
            var work=CollaborationGraph.Work(id:job,name:"Delivery")
            work.assignments=[.init(memberID:primary,role:.backend,prompt:marker),
                              .init(memberID:backup,role:.backend,prompt:marker)]
            var review=CollaborationGraph.Work(name:"Check",kind:.review)
            review.assignments=[.init(memberID:reviewer,role:.testing)]
            review.reworkTarget=job
            graph.works=[work,review]
            graph.edges=[.init(from:job,to:review.id)]
        }
        let owner=try launchWorkspaceClaude(cli,design:design,id:primary,workID:job,messageID:delivery,
            recipient:reviewer,marker:marker,upstream:nil,rateLimit:true)
        app.win.selectTab(tab)
        pump()
        let chip=try XCTUnwrap(descendants(design.view).compactMap { $0 as? CollaborationMemberChip }.first { $0.memberID == primary })
        XCTAssertEqual(chip.icon,"clock")
        let original=try XCTUnwrap(design.board.snapshot.engine.runs[job]?.dispatched?.first)
        XCTAssertEqual(original.processIdentity,owner.1)
        XCTAssertNil(design.localRuntime.attachments[backup])
        let standby=try launchWorkspaceClaude(cli,design:design,id:backup,workID:job,messageID:delivery,
            recipient:reviewer,marker:marker,upstream:nil)
        let snapshot=design.board.snapshot
        let run=try XCTUnwrap(snapshot.engine.runs[job])
        XCTAssertEqual(run.dispatched?.map(\.memberID),[primary,backup])
        XCTAssertEqual(run.dispatched?.map(\.round),[original.round,original.round])
        XCTAssertTrue(run.failures.isEmpty)
        XCTAssertEqual(snapshot.messages.map(\.sender),[backup])
        XCTAssertEqual(snapshot.availability[primary]?.cooldown.backoffLevel,1)
        XCTAssertTrue(snapshot.availability[primary]?.cooldown.active(at:Date()) == true)
        XCTAssertEqual(owner.0.session?.foregroundAgentProcess?.identity,owner.1)
        XCTAssertNotEqual(standby.1,owner.1)
    }

    private func launchWorkspaceClaude(_ cli:String,design:CollaborationWorkspace,id:UUID,workID:UUID,
                                       messageID:UUID,recipient:UUID,marker:String,upstream:UUID?,
                                       permissionTab:WsTab? = nil,rateLimit:Bool = false) throws -> (AgentTermTab,UUID) {
        let home=URL(fileURLWithPath:"/private/tmp/hb-"+UUID().uuidString),project=home.appendingPathComponent("project")
        try FileManager.default.createDirectory(at:home,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        addTeardownBlock { try? FileManager.default.removeItem(at:home) }
        try FileManager.default.createDirectory(at:project,withIntermediateDirectories:false)
        let config:[String:Any]=["hasCompletedOnboarding":true,"theme":"dark"]
        try JSONSerialization.data(withJSONObject:config).write(to:home.appendingPathComponent(".claude.json"))
        let events=[
            #"{"type":"message_start","message":{"id":"msg_local","type":"message","role":"assistant","model":"claude-sonnet-4-6","content":[],"stop_reason":null,"stop_sequence":null,"usage":{"input_tokens":12,"output_tokens":0}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"ready"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":4}}"#,
            #"{"type":"message_stop"}"#
        ]
        @Sendable func stream(_ events:[String]) throws -> String {
            try events.map { json in
                let event=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(json.utf8)) as? [String:Any])
                return "event: \(try XCTUnwrap(event["type"] as? String))\ndata: \(json)\n\n"
            }.joined()
        }
        let done=try stream(events)
        let read="./board task \(workID.uuidString)"
        let kind=upstream == nil ? "deliver" : "check --result pass"
        let deliver="./board post --id \(messageID.uuidString) --work \(workID.uuidString) --kind \(kind) --summary \(marker) --to \(recipient.uuidString) --ticket"
        let receipts=upstream.map { ["./board read \($0.uuidString)","./board ack \($0.uuidString)"] } ?? []
        @Sendable func tool(_ command:String,_ index:Int) throws -> String {
            let input=String(decoding:try JSONEncoder().encode(["command":command]),as:UTF8.self)
            let encoded=String(decoding:try JSONEncoder().encode(input),as:UTF8.self)
            return try stream([events[0],
                #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_workspace_\#(index)","name":"Bash","input":{}}}"#,
                #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":\#(encoded)}}"#,
                events[3],
                #"{"type":"message_delta","delta":{"stop_reason":"tool_use","stop_sequence":null},"usage":{"output_tokens":4}}"#,
                events[5]])
        }
        let readRequest=try tool(read,0)
        let permissionRequest=try stream([events[0],
            #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_permission","name":"Write","input":{}}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"file_path\":\"fixture.txt\",\"content\":\"fixture\"}"}}"#,
            events[3],
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use","stop_sequence":null},"usage":{"output_tokens":4}}"#,
            events[5]])
        let requestPermission=permissionTab != nil
        let server=try LoopbackHTTPServer { request in
            guard request.path.hasPrefix("/v1/messages") else { return .init(status:404) }
            if requestPermission {
                return .init(headers:["Content-Type":"text/event-stream"],body:Data(permissionRequest.utf8))
            }
            let body=String(decoding:request.body,as:UTF8.self)
            var answer=done
            if body.contains("Harbor assignment "),body.contains(workID.uuidString),
               let json=try? JSONSerialization.jsonObject(with:request.body) as? [String:Any],
               let messages=json["messages"] as? [[String:Any]] {
                if rateLimit {
                    return .init(status:429,json:#"{"type":"error","error":{"type":"rate_limit_error","message":"Rate limit exceeded"}}"#,
                                 headers:["x-should-retry":"false"])
                }
                let results=messages.compactMap { $0["content"] as? [[String:Any]] }.flatMap { $0 }
                    .filter { $0["type"] as? String == "tool_result" }
                if results.isEmpty { answer=readRequest }
                if !results.isEmpty && results.count <= receipts.count+1 {
                    let decoder=JSONDecoder()
                    decoder.dateDecodingStrategy = .secondsSince1970
                    let replies=results.compactMap { result -> BoardRPCReply? in
                        guard let text=result["content"] as? String else { return nil }
                        return try? decoder.decode(BoardRPCReply.self,from:Data(text.utf8))
                    }
                    guard replies.count == results.count,replies.allSatisfy({ $0.ok }),
                          let task=replies.first?.task,let ticket=task.ticket,ticket.memberID == id,
                          body.contains("Harbor assignment \(ticket.id.uuidString).") else { return .init(status:400) }
                    if let upstream {
                        guard task.repairTarget?.memberIDs == [recipient],task.upstreamMessageIDs == [upstream],
                              task.inputSummaries?.first?.summary == marker else { return .init(status:400) }
                        if replies.count >= 2 {
                            guard replies[1].message?.id == upstream,replies[1].message?.summary == marker else { return .init(status:400) }
                        }
                    } else {
                        guard task.assignment.prompt == marker,task.deliveryTargets?.first?.memberIDs == [recipient] else { return .init(status:400) }
                    }
                    let command=results.count <= receipts.count ? receipts[results.count-1] :
                        "\(deliver) \(ticket.id.uuidString) --round \(ticket.round)"
                    guard let next=try? tool(command,results.count) else { return .init(status:400) }
                    answer=next
                }
            }
            return .init(headers:["Content-Type":"text/event-stream"],body:Data(answer.utf8))
        }
        addTeardownBlock { server.stop() }
        let launcher=home.appendingPathComponent("claude")
        let script="""
        #!/bin/sh
        exec /usr/bin/env -i HOME='\(home.path)' CLAUDE_CONFIG_DIR='\(home.path)' TERM=xterm-256color SHELL=/bin/bash \
          PATH=/usr/bin:/bin CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
          ANTHROPIC_BASE_URL='\(server.baseURL)' ANTHROPIC_AUTH_TOKEN=local-fixture \
          '\(cli.replacingOccurrences(of:"'",with:"'\\''"))' "$@"
        """
        try script.write(to:launcher,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:launcher.path)
        design.change { graph in
            guard let index=graph.members.firstIndex(where:{ $0.id == id }) else { throw CollaborationError.invalidGraph }
            graph.members[index].tool = .claude
            graph.members[index].launch.directory=project.path
            graph.members[index].launch.modelID="claude-sonnet-4-6"
            graph.members[index].launch.customArguments=["--setting-sources","","--tools","Bash","--allowedTools"] +
                ([read]+receipts+[deliver+" * --round *"]).map { "Bash(\($0))" } + ["--","Say ready"]
            graph.members[index].launch.variables=[.init(key:"PATH",value:home.path)]
            if requestPermission {
                graph.members[index].launch.customArguments=["--setting-sources","","--tools","Write","--","Create fixture.txt"]
            }
        }
        let source=try design.launchLocalMember(id)
        let leaf=try XCTUnwrap(source.ws.focusedLeaf as? AgentTermTab)
        wait { design.localRuntime.attachments[id] != nil }
        let attachment=try XCTUnwrap(design.localRuntime.attachments[id],"Foreground \(leaf.session?.foregroundProcesses.map(\.name) ?? [])")
        try FileManager.default.createSymbolicLink(at:project.appendingPathComponent("board"),withDestinationURL:attachment.helper)
        let hello=Process()
        hello.executableURL=attachment.helper
        hello.arguments=["hello"]
        hello.standardOutput=FileHandle.nullDevice
        try hello.run()
        hello.waitUntilExit()
        XCTAssertEqual(hello.terminationStatus,0)
        try design.board.setAutomatic(true)
        let deadline=Date(timeIntervalSinceNow:85)
        var phases=[String]()
        var lastPhase=""
        let started=ProcessInfo.processInfo.systemUptime
        var confirmed=false
        while Date()<deadline, leaf.session?.alive == true {
            pump()
            if !confirmed, let text=leaf.term?.accessibilityValue() as? String {
                let prompt=text.filter { !$0.isWhitespace }
                if prompt.contains("Accessingworkspace:"+project.path),prompt.contains("Yes,Itrustthisfolder"),prompt.contains("Entertoconfirm") {
                    confirmed=true
                    hb_session_write(leaf.session?.sess,"\r",1)
                }
            }
            let snapshot=design.board.snapshot
            if let permissionTab, snapshot.availability[id]?.input == .permission {
                app.win.selectTab(permissionTab)
                let generation=hb_session_input_generation(leaf.session?.sess)
                for _ in 0..<20 {
                    design.synchronizeLocalRuntime()
                    pump()
                    XCTAssertEqual(design.board.snapshot.availability[id]?.input,.permission)
                }
                XCTAssertEqual(hb_session_input_generation(leaf.session?.sess),generation)
                XCTAssertTrue(design.board.snapshot.engine.runs[workID]?.tickets.isEmpty == true)
                XCTAssertFalse(FileManager.default.fileExists(atPath:project.appendingPathComponent("fixture.txt").path))
                let chip=try XCTUnwrap(descendants(design.view).compactMap { $0 as? CollaborationMemberChip }.first { $0.memberID == id })
                XCTAssertEqual(chip.icon,"lock")
                XCTAssertEqual(chip.iconTintToken,"red")
                XCTAssertTrue(chip.accessibilityHelp()?.contains(L("等待权限确认")) == true)
                let menu=design.memberMenu()
                let index=try XCTUnwrap(menu.items.firstIndex { $0.title.hasPrefix(L("等待权限确认")) })
                menu.performActionForItem(at:index)
                pump()
                XCTAssertTrue(app.win.tabs[app.win.selTab] === source)
                XCTAssertTrue(source.ws.focusedLeaf === leaf)
                return (leaf,attachment.processIdentity)
            }
            if let state=snapshot.availability[id] {
                if rateLimit, state.cooldown.active(at:Date()) {
                    XCTAssertEqual(state.cooldown.source,.structured)
                    XCTAssertTrue(snapshot.engine.runs[workID]?.tickets.isEmpty == true)
                    return (leaf,attachment.processIdentity)
                }
                let current=design.localRuntime.attachments[id]
                let binding=current == nil ? "missing" : current?.directory == attachment.directory ? "original" : "replaced"
                let phase="\(state.input) verified=\(state.agentVerified) hello=\(state.contractAcknowledged) binding=\(binding) tickets=\(snapshot.engine.runs[workID]?.tickets.count ?? 0)"
                if phase != lastPhase {
                    lastPhase=phase
                    let foreground=leaf.session?.foregroundAgentProcess
                    let identity=foreground == nil ? "unresolved" : foreground?.identity == attachment.processIdentity ? "original" : "replaced"
                    let ms=Int((ProcessInfo.processInfo.systemUptime-started)*1000)
                    phases.append("\(ms)ms \(phase) foreground=\(identity)")
                    if phases.count>48 { phases.removeFirst() }
                }
                if !state.agentVerified && deadline.timeIntervalSinceNow < 70 { break }
            }
            if let run=snapshot.engine.runs[workID],run.phase == .passed {
                let ticket=try XCTUnwrap(run.dispatched?.last)
                XCTAssertEqual(run.results.map(\.messageID),[messageID])
                XCTAssertEqual(snapshot.messages.last?.sender,id)
                XCTAssertEqual(snapshot.messages.last?.summary,marker)
                XCTAssertEqual(snapshot.messages.last?.round,ticket.round)
                XCTAssertEqual(snapshot.messages.last?.stale,false)
                XCTAssertEqual(ticket.processIdentity,attachment.processIdentity)
                XCTAssertEqual(leaf.session?.foregroundAgentProcess?.identity,attachment.processIdentity)
                return (leaf,attachment.processIdentity)
            }
            if deadline.timeIntervalSinceNow < 70 && server.requests.isEmpty { break }
        }
        let results=server.requests.compactMap { try? JSONSerialization.jsonObject(with:$0.body) as? [String:Any] }
            .compactMap { $0["messages"] as? [[String:Any]] }.flatMap { $0 }
            .compactMap { $0["content"] as? [[String:Any]] }.flatMap { $0 }
            .filter { $0["type"] as? String == "tool_result" }
        XCTFail("No delivery, tool results \(results.count), failures \(results.filter { $0["is_error"] as? Bool == true }.count), states \(phases)")
        throw CollaborationError.invalidMessage
    }
    func testTypingAfterNoticePasteCancelsAutomaticReturn() throws {
        let (_,design,id)=try design()
        try compileNoticeRecorder()
        design.change { graph in
            graph.members[0].tool = .claude
            graph.members[0].launch.customArguments=[]
            graph.members[0].launch.variables=[.init(key:"PATH",value:self.directory.path)]
        }
        let source=try design.launchLocalMember(id)
        let leaf=try XCTUnwrap(source.ws.focusedLeaf as? AgentTermTab)
        let file=directory.appendingPathComponent("notices")
        wait { design.localRuntime.attachments[id] != nil && FileManager.default.fileExists(atPath:file.path) }
        let attachment=try XCTUnwrap(design.localRuntime.attachments[id])
        let session=try XCTUnwrap(leaf.session),process=try XCTUnwrap(session.foregroundAgentProcess)
        let hook=try XCTUnwrap(leaf.claudeHook)
        try design.board.setAutomatic(true)
        let generation=hb_session_input_generation(session.sess)
        for kind in [ClaudeHookEvent.Kind.start,.idle] {
            hook.receive(.init(session:"fixture",kind:kind),pid:pid_t(process.pid),birth:process.birth)
            design.synchronizeLocalRuntime()
        }
        XCTAssertEqual(hb_session_input_generation(session.sess),generation+1)
        hb_session_write(session.sess,"draft",5)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.45))
        XCTAssertEqual(hb_session_input_generation(session.sess),generation+2)
        XCTAssertTrue(try Data(contentsOf:file).isEmpty)
        hb_session_write(session.sess,"\r",1)
        wait { (try? Data(contentsOf:file).isEmpty) == false }
        XCTAssertEqual(try String(contentsOf:file,encoding:.utf8),"\u{1b}[200~"+attachment.introduction+"\u{1b}[201~draft\n")
    }
    func testTransientSecondClaudePreservesHelloButCannotReceiveAutomaticInput() throws {
        let (_,design,id)=try design()
        try compileNoticeRecorder()
        design.change { graph in
            graph.members[0].tool = .claude
            graph.members[0].launch.customArguments=[]
            graph.members[0].launch.variables=[.init(key:"PATH",value:self.directory.path)]
        }
        let source=try design.launchLocalMember(id)
        let leaf=try XCTUnwrap(source.ws.focusedLeaf as? AgentTermTab)
        wait { design.localRuntime.attachments[id] != nil }
        let attachment=try XCTUnwrap(design.localRuntime.attachments[id])
        let session=try XCTUnwrap(leaf.session),original=try XCTUnwrap(session.foregroundAgentProcess)
        let hello=Process()
        hello.executableURL=attachment.helper
        hello.arguments=["hello"]
        hello.standardOutput=FileHandle.nullDevice
        try hello.run()
        hello.waitUntilExit()
        XCTAssertEqual(hello.terminationStatus,0)
        let release=directory.appendingPathComponent("release")
        defer { try? Data().write(to:release) }
        hb_session_write(session.sess,"!\r",2)
        wait { session.foregroundProcesses.filter { $0.suggestedTool == .claude }.count==2 }
        let candidates=claudeCandidates(session)
        XCTAssertEqual(candidates.count,2)
        XCTAssertEqual(Set(candidates.map(\.name)),["claude"])
        XCTAssertEqual(Set(candidates.map(\.pid)).count,2)
        XCTAssertEqual(candidates.filter { $0.identity == original.identity }.count,1)
        let child=try XCTUnwrap(candidates.first { $0.identity != original.identity })
        XCTAssertNil(session.foregroundAgentProcess)
        let generation=hb_session_input_generation(session.sess)
        try design.board.setAutomatic(true)
        let hook=try XCTUnwrap(leaf.claudeHook)
        for kind in [ClaudeHookEvent.Kind.start,.idle] {
            hook.receive(.init(session:"fixture",kind:kind),pid:pid_t(original.pid),birth:original.birth)
            design.synchronizeLocalRuntime()
        }
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.input,.idle)
        XCTAssertTrue(fixtureNotices().isEmpty)
        try design.board.setAutomatic(false)
        try Data().write(to:release)
        wait { session.foregroundAgentProcess==original }
        wait { kill(pid_t(child.pid),0) != 0 }
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.localRuntime.attachments[id],attachment)
        XCTAssertEqual(design.board.snapshot.availability[id]?.contractAcknowledged,true)
        XCTAssertTrue(session.alive)
        XCTAssertTrue(fixtureNotices().isEmpty)
    }
    func testLocalNoticesWaitForIdleAndOnlySendOnceToTheOriginalPTY() throws {
        let (tab,design,id)=try design()
        try compileNoticeRecorder()
        design.change { graph in
            graph.members[0].tool = .claude
            graph.members[0].launch.customArguments=[]
            graph.members[0].launch.variables=[.init(key:"PATH",value:self.directory.path)]
        }
        let source=try design.launchLocalMember(id)
        let leaf=try XCTUnwrap(source.ws.focusedLeaf as? AgentTermTab)
        wait { design.localRuntime.attachments[id] != nil }
        let attachment=try XCTUnwrap(design.localRuntime.attachments[id])
        let hook=try XCTUnwrap(leaf.claudeHook), process=try XCTUnwrap(leaf.session?.foregroundAgentProcess)
        func send(_ kind:ClaudeHookEvent.Kind) {
            hook.receive(.init(session:"fixture",kind:kind),pid:pid_t(process.pid),birth:process.birth)
            design.synchronizeLocalRuntime()
        }
        func lines() -> [Substring] {
            ((try? String(contentsOf:directory.appendingPathComponent("notices"),encoding:.utf8)) ?? "").split(separator:"\n")
        }
        app.win.selectTab(tab)
        let mode=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-delivery-mode" } as? NSSegmentedControl)
        XCTAssertEqual(mode.selectedSegment,0)
        let chip=try XCTUnwrap(descendants(design.view).compactMap { $0 as? CollaborationMemberChip }.first { $0.memberID == id })
        let library=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier() == "collaboration-members" } as? HBtn)
        let libraryWidth=library.bounds.width
        send(.start);send(.idle);pump()
        XCTAssertEqual(chip.icon,"check")
        let width=chip.bounds.width
        XCTAssertTrue(lines().isEmpty)
        send(.working)
        XCTAssertEqual(chip.icon,"refresh")
        mode.selectedSegment=1
        XCTAssertTrue(mode.sendAction(mode.action,to:mode.target))
        send(.start);send(.idle)
        design.synchronizeLocalRuntime();pump()
        XCTAssertEqual(chip.icon,"refresh")
        XCTAssertTrue(lines().isEmpty)
        send(.unknown);pump()
        XCTAssertEqual(chip.icon,"terminal")
        XCTAssertTrue(lines().isEmpty)
        send(.permission);send(.start);send(.notification);send(.idle);pump()
        XCTAssertEqual(chip.icon,"lock")
        XCTAssertEqual(library.icon,"lock")
        XCTAssertEqual(library.bounds.width,libraryWidth)
        let menu=design.memberMenu()
        let index=try XCTUnwrap(menu.items.firstIndex { $0.title.hasPrefix(L("等待权限确认")) })
        menu.performActionForItem(at:index)
        pump()
        XCTAssertTrue(app.win.tabs[app.win.selTab] === source)
        app.win.selectTab(tab)
        XCTAssertEqual(chip.iconTintToken,"red")
        XCTAssertEqual(chip.bounds.width,width)
        XCTAssertTrue(chip.toolTip?.contains(L("等待权限确认")) == true)
        XCTAssertTrue(chip.accessibilityHelp()?.contains(L("等待权限确认")) == true)
        let lockX=(chip.bounds.width-chip.measuredTextSize.width-6)/2
        chip.activate(at:.init(x:lockX,y:chip.bounds.midY))
        pump()
        XCTAssertTrue(app.win.tabs[app.win.selTab] === source)
        XCTAssertTrue(source.ws.focusedLeaf === leaf)
        XCTAssertEqual(leaf.session?.foregroundAgentProcess,process)
        XCTAssertTrue(lines().isEmpty)
        app.win.selectTab(tab)
        send(.unknown);send(.idle)
        wait { lines().count == 1 }
        XCTAssertEqual(library.icon,"user")
        menu.performActionForItem(at:index)
        XCTAssertTrue(app.win.tabs[app.win.selTab] === tab)
        XCTAssertEqual(lines().first.map(String.init),"\u{1b}[200~" + attachment.introduction + "\u{1b}[201~")
        send(.unknown);send(.idle);pump()
        XCTAssertEqual(lines().count,1)
        // hello.waitUntilExit pumps the RunLoop; leave the hook non-idle so a
        // timer sync cannot deliver the task notice before the explicit idle.
        send(.unknown)
        let hello=Process()
        hello.executableURL=attachment.helper
        hello.arguments=["hello"]
        hello.standardOutput=FileHandle.nullDevice
        try hello.run()
        hello.waitUntilExit()
        XCTAssertEqual(hello.terminationStatus,0)
        send(.working);send(.unknown);send(.idle)
        wait { lines().count == 2 }
        let tickets=design.board.snapshot.engine.runs.values.flatMap(\.tickets)
        let ticket=try XCTUnwrap(tickets.first { $0.memberID == id })
        XCTAssertTrue(lines().last?.contains(ticket.id.uuidString) == true)
        XCTAssertTrue(lines().last?.contains(ticket.workID.uuidString) == true)
        send(.unknown);send(.idle);pump()
        XCTAssertEqual(lines().count,2)
        XCTAssertEqual(leaf.session?.foregroundAgentProcess,process)
    }
    func testRealPTYGetsPrivateContractAndHelloUpdatesStatusWithoutReplacingFieldEditor() throws {
        let (tab,design,id)=try design(),source=try design.launchLocalMember(id),leaf=try XCTUnwrap(source.ws.focusedLeaf)
        wait { design.localRuntime.attachments[id] != nil }
        let attachment=try XCTUnwrap(design.localRuntime.attachments[id]),session=try XCTUnwrap(leaf.session)
        XCTAssertEqual(attachment.processIdentity,session.foregroundProcess?.identity)
        let peer = CollaborationGraph.Member(name:"Sender",binding:.init(tabID:UUID(),paneID:UUID()))
        var work = CollaborationGraph.Work(name:"Manual inbox")
        work.assignments = [peer.id,id].map { .init(memberID:$0) }
        design.change { graph in graph.members.append(peer); graph.works.append(work) }
        app.win.selectTab(tab)
        let chip=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier() == "collaboration-member-"+id.uuidString } as? NSButton)
        chip.performClick(nil); pump()
        let name=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier() == "collaboration-member-name" } as? NSTextField)
        name.selectText(nil); pump(); let responder=app.win.firstResponder
        let process=Process(),out=Pipe(),err=Pipe(); process.executableURL=attachment.helper; process.arguments=["hello"]; process.standardOutput=out; process.standardError=err
        try process.run(); let bytes=out.fileHandleForReading.readDataToEndOfFile(),errors=err.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus,0,String(decoding:errors,as:UTF8.self)); XCTAssertTrue(String(decoding:bytes,as:UTF8.self).contains("true"))
        pump()
        let status=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier() == "collaboration-communication-status" } as? NSTextField)
        XCTAssertEqual(status.stringValue,L("对讲机 · 契约已确认，输入状态待验证"))
        XCTAssertTrue(app.win.firstResponder === responder); XCTAssertTrue(name.currentEditor() === responder)
        XCTAssertFalse(design.board.snapshot.availability[id]?.canReceive(at:Date()) ?? true)
        let sender = try design.board.register(member:peer.id,process:UUID())
        try design.board.hello(sender)
        let message = try design.board.post(.init(channel:design.editor.graph.id,workID:work.id,round:1,
                                                  kind:.question,summary:"Read manually"),credential:sender,at:Date())
        let command = try XCTUnwrap(design.pendingCommand(id,attachment.binding))
        let copy = try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier() == "collaboration-copy-pending" } as? HBtn)
        wait { copy.isEnabled }
        let pending = Process(), result = Pipe()
        pending.executableURL = URL(fileURLWithPath:"/bin/sh")
        pending.arguments = ["-c",command]
        pending.standardOutput = result
        try pending.run()
        let response = try JSONDecoder().decode(BoardRPCReply.self,from:result.fileHandleForReading.readDataToEndOfFile())
        pending.waitUntilExit()
        XCTAssertEqual(pending.terminationStatus,0)
        XCTAssertEqual(response.messages?.map(\.id),[message.id])
        XCTAssertNotEqual(design.board.snapshot.messages.last?.deliveries[id],.acknowledged)
        XCTAssertEqual(design.pendingCommand(id,attachment.binding),command)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        design.commandPasteboard = pasteboard
        copy.performClick(nil)
        XCTAssertEqual(pasteboard.string(forType:.string),command)
        let task = try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier() == "collaboration-manual-task" } as? NSButton)
        let preview = try XCTUnwrap(design.board.manualOffer(member:id,process:attachment.processIdentity,at:Date()))
        let selectedWork = preview.ticket.workID
        XCTAssertNil(design.assignmentPrompt(id,attachment.binding))
        task.performClick(nil); pump()
        let modal = try XCTUnwrap(app.win.attachedSheet?.contentView)
        XCTAssertTrue(design.board.snapshot.engine.runs[selectedWork]?.tickets.isEmpty == true)
        let confirm = try XCTUnwrap(descendants(modal).first { $0.accessibilityIdentifier() == "collaboration-confirm-task" } as? NSButton)
        confirm.performClick(nil)
        wait { app.win.attachedSheet == nil }
        let expected = attachment.command+" task "+selectedWork.uuidString
        XCTAssertEqual(pasteboard.string(forType:.string),expected)
        let ticket = try XCTUnwrap(design.board.snapshot.engine.runs[selectedWork]?.tickets.first)
        XCTAssertEqual(ticket.ownerConfirmed,true)
        pasteboard.clearContents()
        task.performClick(nil)
        XCTAssertEqual(pasteboard.string(forType:.string),expected)
        XCTAssertEqual(design.board.snapshot.engine.runs[selectedWork]?.tickets,[ticket])
        let prompt=try XCTUnwrap(design.assignmentPrompt(id,attachment.binding))
        XCTAssertTrue(prompt.contains(expected))
        XCTAssertTrue(prompt.contains(ticket.id.uuidString))
        XCTAssertTrue(prompt.contains(attachment.contract.path))
        XCTAssertFalse(design.board.snapshot.availability[id]?.canReceive(at:Date()) ?? true)
        var rows:Int32=0,cols:Int32=0; hb_vt_size(session.vt,&rows,&cols)
        let text=hb_vt_get_text(session.vt,0,0,rows-1,cols,false); defer { free(text) }
        XCTAssertTrue(text.str.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,"Preparing a contract and receiving hello must never type into the PTY")
        source.kill(); wait { design.localRuntime.attachments[id] == nil }
        XCTAssertNil(design.assignmentPrompt(id,attachment.binding))
        XCTAssertFalse(copy.isEnabled)
        XCTAssertEqual(status.stringValue,L("对讲机 · 连接中断")); XCTAssertFalse(FileManager.default.fileExists(atPath:attachment.directory.path))
    }
    func testClosingDesignStopsSocketWithoutKillingAdoptedProcess() throws {
        let (_,design,id)=try design(),source=try design.launchLocalMember(id)
        wait { design.localRuntime.attachments[id] != nil }
        let entry=try XCTUnwrap(design.localRuntime.attachments[id]),run=entry.directory.deletingLastPathComponent()
        design.close(); XCTAssertTrue(source.ws.focusedLeaf?.session?.alive == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath:run.path)); XCTAssertTrue(design.localRuntime.attachments.isEmpty)
        pump(); design.synchronizeLocalRuntime(); XCTAssertTrue(design.localRuntime.attachments.isEmpty)
    }
    private func nodeSession() throws -> Session {
        var config=AgentLaunchConfiguration();config.directory=directory.path
        config.customArguments=["node","-e","setInterval(() => {}, 1000)"]
        let plan:AgentLaunchPlan
        do { plan=try AgentLaunchPlan.prepare(tool:.custom,configuration:config,inherited:["PATH":ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"],secret:{ _ in "" }) }
        catch AgentLaunchError.missingExecutable { throw XCTSkip("Node is required for the actual Node-process fixture") }
        let session=Session(program:plan,rows:24,cols:80,scrollback:100);wait { session.foregroundProcess?.name=="node" };return session
    }
    private func manualNode() throws -> (WsTab,CollaborationWorkspace,UUID,TermTab) {
        let (tab,design,id)=try design(),leaf=TermTab.local(rows:24,cols:80)
        leaf.session=try nodeSession();leaf.term?.session=leaf.session
        let source=WsTab(leaf:leaf);app.win.appendTransferredTab(source)
        design.change { graph in
            graph.members[0].tool = .claude;graph.members[0].binding = .init(tabID:source.id,paneID:leaf.wsLeafId)
        }
        app.win.selectTab(tab)
        try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-member-"+id.uuidString } as? NSButton).performClick(nil);pump()
        return (tab,design,id,leaf)
    }
    func testExplicitPureNodeChoiceGetsActualBoardHelloWithoutAssumingInputReadyAndRevokesOnToolChange() throws {
        let (_,design,id,leaf)=try manualNode(),session=try XCTUnwrap(leaf.session),identity=session.inputIdentity
        XCTAssertNil(session.foregroundAgentProcess);XCTAssertNil(design.localRuntime.attachments[id])
        let before=try XCTUnwrap(AgentProcessDeclaration(member:design.editor.graph.members[0],processes:session.foregroundProcesses))
        try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-process-declaration" } as? NSButton).performClick(nil);pump()
        let modal=try XCTUnwrap(app.win.attachedSheet?.contentView)
        try XCTUnwrap(descendants(modal).first { $0.accessibilityIdentifier()=="collaboration-process-confirm" } as? NSButton).performClick(nil);pump()
        let attachment=try XCTUnwrap(design.localRuntime.attachments[id]);XCTAssertEqual(attachment.processIdentity,before.observation.identity)
        let credential=try JSONDecoder().decode(CollaborationBoard.Credential.self,from:Data(contentsOf:attachment.directory.appendingPathComponent("credential.json")))
        let process=Process(),out=Pipe(),err=Pipe();process.executableURL=attachment.helper;process.arguments=["hello"];process.standardOutput=out;process.standardError=err
        try process.run();let response=out.fileHandleForReading.readDataToEndOfFile();_=err.fileHandleForReading.readDataToEndOfFile();process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus,0);XCTAssertTrue(String(decoding:response,as:UTF8.self).contains("true"));pump()
        XCTAssertTrue(design.board.snapshot.availability[id]?.contractAcknowledged == true);XCTAssertFalse(design.board.snapshot.availability[id]?.canReceive(at:Date()) ?? true)
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.unknown);XCTAssertEqual(leaf.session?.inputIdentity,identity)
        let bytes=hb_vt_get_text(session.vt,0,0,23,79,false);defer { free(bytes) };XCTAssertTrue(bytes.str.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        let revoke=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-process-declaration" } as? NSButton)
        XCTAssertEqual(revoke.title,L("撤销手动工具确认"));revoke.performClick(nil);pump();XCTAssertNil(design.localRuntime.attachments[id])
        XCTAssertThrowsError(try design.board.hello(credential));XCTAssertFalse(FileManager.default.fileExists(atPath:attachment.directory.path));XCTAssertTrue(session.alive)
        try design.declareLocalProcess(before);let renewed=try XCTUnwrap(design.localRuntime.attachments[id]);XCTAssertNotEqual(renewed.directory,attachment.directory)
        design.change { $0.members[0].tool = .gemini };XCTAssertNil(design.localRuntime.attachments[id]);XCTAssertFalse(FileManager.default.fileExists(atPath:renewed.directory.path))
        XCTAssertThrowsError(try design.board.hello(credential));XCTAssertThrowsError(try design.declareLocalProcess(before))
        design.change { $0.members[0].tool = .claude };XCTAssertNil(design.localRuntime.attachments[id],"Changing back cannot resurrect a revoked declaration")
        XCTAssertTrue(session.alive)
    }
    func testOpenConfirmationRejectsReplacementNodeAndKeepsItsOriginalProcessExplanation() throws {
        let (_,design,id,leaf)=try manualNode(),original=try XCTUnwrap(leaf.session)
        try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-process-declaration" } as? NSButton).performClick(nil);pump()
        let modal=try XCTUnwrap(app.win.attachedSheet?.contentView),confirm=try XCTUnwrap(descendants(modal).first { $0.accessibilityIdentifier()=="collaboration-process-confirm" } as? NSButton)
        original.free_();leaf.session=try nodeSession();leaf.term?.session=leaf.session;design.synchronizeLocalRuntime()
        confirm.performClick(nil);pump();XCTAssertNotNil(app.win.attachedSheet);XCTAssertNil(design.localRuntime.attachments[id])
        XCTAssertTrue(descendants(modal).compactMap { ($0 as? NSTextField)?.stringValue }.contains(L("进程或工具绑定已变化，请关闭后重新确认。")))
        (modal as? HModal)?.dismiss(false);pump()
        let fresh=try XCTUnwrap(AgentProcessDeclaration(member:design.editor.graph.members[0],processes:try XCTUnwrap(leaf.session).foregroundProcesses))
        try design.declareLocalProcess(fresh);XCTAssertEqual(design.localRuntime.attachments[id]?.processIdentity,fresh.observation.identity)
        leaf.session?.free_();leaf.session=nil;leaf.term?.session=nil;design.synchronizeLocalRuntime();XCTAssertNil(design.localRuntime.attachments[id])
    }
    func testNativePausePreservesTheLivePTYFieldEditorAndIndependentCooldown() throws {
        let (tab,design,id)=try design(),source=try design.launchLocalMember(id),session=try XCTUnwrap(source.ws.focusedLeaf?.session)
        wait { design.localRuntime.attachments[id] != nil };app.win.selectTab(tab)
        try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-member-"+id.uuidString } as? NSButton).performClick(nil);pump()
        let name=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-member-name" } as? NSTextField)
        name.selectText(nil);pump();let responder=app.win.firstResponder,identity=session.inputIdentity
        let pause=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-member-pause" } as? NSButton)
        pause.performClick(nil);pump();XCTAssertTrue(design.board.snapshot.availability[id]?.paused==true)
        XCTAssertTrue(app.win.firstResponder === responder);XCTAssertTrue(name.currentEditor() === responder)
        let now=Date();try design.board.rateLimit(member:id,event:.init(id:"fixture-native-429",at:now,source:.structured,retryAfter:120));design.synchronizeLocalRuntime()
        let cooldown=design.board.snapshot.availability[id]?.cooldown
        let availability=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-member-availability" } as? NSTextField)
        XCTAssertTrue(availability.stringValue.contains(L("已手动暂停")));XCTAssertTrue(availability.stringValue.contains(L("明确恢复时间")))
        XCTAssertEqual(pause.title,L("恢复成员"));pause.performClick(nil);pump()
        XCTAssertFalse(design.board.snapshot.availability[id]?.paused ?? true);XCTAssertEqual(design.board.snapshot.availability[id]?.cooldown,cooldown)
        XCTAssertEqual(session.inputIdentity,identity);XCTAssertTrue(session.alive);XCTAssertFalse(design.board.snapshot.availability[id]?.canReceive(at:now) ?? true)
    }
    func testTransientSecondClaudePreservesTicketReceiptsAndHello() throws {
        let (design,id)=try claudeDesign()
        let workID=design.editor.graph.works[0].id,sender=design.editor.graph.members[1].id
        design.change { graph in graph.members[1].binding = .init(tabID:UUID(),paneID:UUID()) }
        let (leaf,session,original,attachment)=try launchClaudeFixture(design,id)
        try helloFixture(attachment)
        sendHook(leaf,original,.start)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        try design.board.setAutomatic(true)
        design.synchronizeLocalRuntime()
        wait { self.fixtureNotices().count == 1 }
        let ticket=try XCTUnwrap(design.board.snapshot.engine.runs[workID]?.tickets.first { $0.memberID == id })
        XCTAssertEqual(ticket.processIdentity,original.identity)
        let senderCredential=try design.board.register(member:sender,process:UUID())
        try design.board.hello(senderCredential)
        var post=BoardPost(channel:design.editor.graph.id,workID:workID,round:1,kind:.question,summary:"Question for original member")
        post.audience = .members; post.recipients=[id]
        let message=try design.board.post(post,credential:senderCredential,at:Date())
        let credential=try JSONDecoder().decode(CollaborationBoard.Credential.self,from:Data(contentsOf:attachment.directory.appendingPathComponent("credential.json")))
        XCTAssertTrue(try design.board.acknowledge(message.id,credential:credential))
        XCTAssertEqual(design.board.snapshot.messages.first { $0.id == message.id }?.deliveries[id],.acknowledged)
        let generation=hb_session_input_generation(session.sess)
        let child=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.localRuntime.attachments[id],attachment)
        XCTAssertEqual(design.localRuntime.attachments[id]?.processIdentity,original.identity)
        XCTAssertEqual(design.board.snapshot.availability[id]?.contractAcknowledged,true)
        XCTAssertEqual(design.board.snapshot.engine.runs[workID]?.tickets.first { $0.memberID == id },ticket)
        XCTAssertEqual(design.board.snapshot.messages.first { $0.id == message.id }?.deliveries[id],.acknowledged)
        XCTAssertEqual(self.fixtureNotices().count,1)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.localRuntime.attachments[id],attachment)
        XCTAssertEqual(design.board.snapshot.availability[id]?.contractAcknowledged,true)
        XCTAssertEqual(design.board.snapshot.engine.runs[workID]?.tickets.first { $0.memberID == id },ticket)
        XCTAssertEqual(design.board.snapshot.messages.first { $0.id == message.id }?.deliveries[id],.acknowledged)
        XCTAssertEqual(self.fixtureNotices().count,1)
        XCTAssertEqual(session.foregroundAgentProcess,original)
        XCTAssertTrue(session.alive)
    }
    func testTransientSecondClaudeBlocksAutomaticTaskDispatchUntilUnique() throws {
        let (design,id)=try claudeDesign()
        let workID=design.editor.graph.works[0].id
        let (leaf,session,original,attachment)=try launchClaudeFixture(design,id)
        try helloFixture(attachment)
        sendHook(leaf,original,.start)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.idle)
        XCTAssertTrue(design.board.snapshot.engine.runs[workID]?.tickets.isEmpty == true)
        let generation=hb_session_input_generation(session.sess)
        let child=try spawnFixtureChild(session,original:original)
        try design.board.setAutomatic(true)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.localRuntime.attachments[id],attachment)
        XCTAssertEqual(design.board.snapshot.availability[id]?.contractAcknowledged,true)
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.input,.idle)
        XCTAssertTrue(design.board.snapshot.engine.runs[workID]?.tickets.isEmpty == true)
        XCTAssertTrue(fixtureNotices().isEmpty)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.unknown); sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        wait { self.fixtureNotices().count == 1 }
        let ticket=try XCTUnwrap(design.board.snapshot.engine.runs[workID]?.tickets.first { $0.memberID == id })
        XCTAssertEqual(ticket.processIdentity,original.identity)
        XCTAssertTrue(fixtureNotices().first?.contains(ticket.id.uuidString) == true)
    }
    func testTransientSecondClaudeBlocksPendingMessageUntilUnique() throws {
        let (design,id)=try claudeDesign()
        let workID=design.editor.graph.works[0].id,sender=design.editor.graph.members[1].id
        design.change { graph in
            graph.members[1].binding = .init(tabID:UUID(),paneID:UUID())
            graph.members[1].tool = .codex
            graph.works[0].assignments = [.init(memberID:sender)]
            graph.edges=[]
        }
        let (leaf,session,original,attachment)=try launchClaudeFixture(design,id)
        try helloFixture(attachment)
        let senderCredential=try design.board.register(member:sender,process:UUID())
        try design.board.hello(senderCredential)
        let round=try XCTUnwrap(design.board.snapshot.engine.runs[workID]?.round)
        var post=BoardPost(channel:design.editor.graph.id,workID:workID,round:round,kind:.question,summary:"Pending question")
        post.audience = .members; post.recipients=[id]
        let message=try design.board.post(post,credential:senderCredential,at:Date())
        XCTAssertEqual(design.board.snapshot.messages.first { $0.id == message.id }?.deliveries[id],.queued)
        sendHook(leaf,original,.start)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.idle)
        let generation=hb_session_input_generation(session.sess)
        let child=try spawnFixtureChild(session,original:original)
        try design.board.setAutomatic(true)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.localRuntime.attachments[id],attachment)
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.input,.idle)
        XCTAssertEqual(design.board.snapshot.messages.first { $0.id == message.id }?.deliveries[id],.queued)
        XCTAssertTrue(design.board.snapshot.engine.runs[workID]?.tickets.isEmpty == true)
        XCTAssertTrue(fixtureNotices().isEmpty)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.unknown); sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        wait { self.fixtureNotices().count == 1 }
        XCTAssertTrue(fixtureNotices().first?.contains(message.id.uuidString) == true)
        XCTAssertEqual(design.board.snapshot.messages.first { $0.id == message.id }?.deliveries[id],.delivered)
    }
    func testInitialMultipleClaudeCandidatesRefuseAutomaticBinding() throws {
        let (design,id)=try claudeDesign()
        try Data().write(to:directory.appendingPathComponent("spawn_on_start"))
        let source=try design.launchLocalMember(id)
        let leaf=try XCTUnwrap(source.ws.focusedLeaf as? AgentTermTab)
        let session=try XCTUnwrap(leaf.session)
        // Keep the runloop stopped until both initial candidates exist so no
        // timer-driven sync can observe the leader alone first.
        let deadline=Date(timeIntervalSinceNow:4)
        while claudeCandidates(session).count != 2, Date()<deadline { usleep(10_000) }
        let candidates=claudeCandidates(session)
        XCTAssertEqual(Set(candidates.map(\.name)),["claude"])
        XCTAssertEqual(Set(candidates.map(\.pid)).count,2)
        XCTAssertNil(session.foregroundAgentProcess)
        let leader=try XCTUnwrap(session.foregroundProcess)
        XCTAssertEqual(leader.suggestedTool,.claude)
        let original=try XCTUnwrap(candidates.first { $0.pid == leader.pid })
        let child=try XCTUnwrap(candidates.first { $0.identity != original.identity })
        let generation=hb_session_input_generation(session.sess)
        design.synchronizeLocalRuntime()
        pump()
        XCTAssertNil(design.localRuntime.attachments[id])
        XCTAssertNil(design.board.snapshot.availability[id]?.processIdentity)
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.contractAcknowledged,true)
        XCTAssertTrue(fixtureNotices().isEmpty)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        XCTAssertTrue(session.alive)
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        let attachment=try XCTUnwrap(design.localRuntime.attachments[id])
        XCTAssertEqual(attachment.processIdentity,original.identity)
        XCTAssertEqual(attachment.tool,.claude)
        XCTAssertFalse(design.board.snapshot.availability[id]?.contractAcknowledged ?? true)
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.unknown)
        XCTAssertTrue(session.alive)
        XCTAssertEqual(session.foregroundAgentProcess,original)
    }
    func testOriginalExitWithRemainingSameNameChildRevokesAttachmentAndAuthorization() throws {
        let (design,id)=try claudeDesign()
        let workID=design.editor.graph.works[0].id
        let (leaf,session,original,attachment)=try launchClaudeFixture(design,id)
        try helloFixture(attachment)
        let credential=try JSONDecoder().decode(CollaborationBoard.Credential.self,from:Data(contentsOf:attachment.directory.appendingPathComponent("credential.json")))
        sendHook(leaf,original,.start)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        try design.board.setAutomatic(true)
        design.synchronizeLocalRuntime()
        wait { self.fixtureNotices().count == 1 }
        let ticket=try XCTUnwrap(design.board.snapshot.engine.runs[workID]?.tickets.first { $0.memberID == id })
        XCTAssertEqual(ticket.processIdentity,original.identity)
        let child=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.localRuntime.attachments[id],attachment)
        try Data().write(to:directory.appendingPathComponent("exit_parent"))
        wait { !session.foregroundProcesses.contains { $0.identity == original.identity } }
        design.synchronizeLocalRuntime()
        XCTAssertNil(design.localRuntime.attachments[id])
        XCTAssertFalse(FileManager.default.fileExists(atPath:attachment.directory.path))
        XCTAssertThrowsError(try design.board.hello(credential))
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.contractAcknowledged,true)
        XCTAssertEqual(design.board.snapshot.availability[id]?.connected,false)
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.ended)
        XCTAssertTrue(design.board.snapshot.engine.runs[workID]?.tickets.isEmpty == true)
        XCTAssertEqual(kill(pid_t(child.pid),0),0)
        design.synchronizeLocalRuntime()
        XCTAssertNil(design.localRuntime.attachments[id])
        let release=directory.appendingPathComponent("release")
        try Data().write(to:release)
        wait { kill(pid_t(child.pid),0) != 0 }
        try? FileManager.default.removeItem(at:release)
        XCTAssertEqual(self.fixtureNotices().count,1)
    }
    func testAmbiguityPreservesBusyPermissionPausedAndCooldownStates() throws {
        let (design,id)=try claudeDesign()
        let workID=design.editor.graph.works[0].id
        let (leaf,session,original,attachment)=try launchClaudeFixture(design,id)
        try helloFixture(attachment)
        try design.board.setAutomatic(true)
        let generation=hb_session_input_generation(session.sess)
        func assertNoInput(_ label:String) {
            XCTAssertEqual(design.localRuntime.attachments[id],attachment,label)
            XCTAssertTrue(self.fixtureNotices().isEmpty,label)
            XCTAssertEqual(hb_session_input_generation(session.sess),generation,label)
            XCTAssertTrue(design.board.snapshot.engine.runs[workID]?.tickets.isEmpty == true,label)
        }
        sendHook(leaf,original,.start); sendHook(leaf,original,.working)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.working)
        var child=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.working)
        assertNoInput("busy")
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.working)
        sendHook(leaf,original,.permission)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.permission)
        child=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.permission)
        assertNoInput("permission")
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.permission)
        let member=design.editor.graph.members[0]
        try design.board.setPaused(member:member,paused:true,at:Date())
        sendHook(leaf,original,.unknown); sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.idle)
        XCTAssertTrue(design.board.snapshot.availability[id]?.paused == true)
        child=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.input,.idle)
        XCTAssertTrue(design.board.snapshot.availability[id]?.paused == true)
        assertNoInput("paused")
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        XCTAssertTrue(design.board.snapshot.availability[id]?.paused == true)
        XCTAssertFalse(design.board.snapshot.availability[id]?.canReceive(at:Date()) ?? true)
        assertNoInput("paused-recovered")
        try design.board.setPaused(member:member,paused:false,at:Date())
        try design.board.rateLimit(member:id,event:.init(id:"fixture-429",at:Date(),source:.structured,retryAfter:120))
        sendHook(leaf,original,.unknown); sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.idle)
        XCTAssertTrue(design.board.snapshot.availability[id]?.cooldown.active(at:Date()) == true)
        child=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.input,.idle)
        let cooldown=design.board.snapshot.availability[id]?.cooldown
        XCTAssertTrue(cooldown?.active(at:Date()) == true)
        XCTAssertEqual(cooldown?.backoffLevel,1)
        XCTAssertEqual(cooldown?.source,.structured)
        assertNoInput("cooldown")
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        XCTAssertTrue(design.board.snapshot.availability[id]?.cooldown.active(at:Date()) == true)
        XCTAssertEqual(design.board.snapshot.availability[id]?.cooldown,cooldown)
        XCTAssertTrue(design.board.snapshot.availability[id]?.paused == false)
        XCTAssertFalse(design.board.snapshot.availability[id]?.canReceive(at:Date()) ?? true)
        assertNoInput("cooldown-recovered")
    }
    func testPasteCancelledWhenSecondCandidateAppearsBeforeReturn() throws {
        let (design,id)=try claudeDesign()
        let (leaf,session,original,attachment)=try launchClaudeFixture(design,id)
        sendHook(leaf,original,.start)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.idle)
        XCTAssertFalse(design.board.snapshot.availability[id]?.contractAcknowledged ?? true)
        try design.board.setAutomatic(true)
        let generation=hb_session_input_generation(session.sess)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(hb_session_input_generation(session.sess),generation+1)
        XCTAssertTrue(fixtureNotices().isEmpty)
        let child=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.localRuntime.attachments[id],attachment)
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.input,.idle)
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.35))
        XCTAssertEqual(hb_session_input_generation(session.sess),generation+1)
        XCTAssertTrue(fixtureNotices().isEmpty)
        XCTAssertEqual(design.localRuntime.attachments[id],attachment)
        XCTAssertEqual(session.foregroundAgentProcess,original)
        XCTAssertTrue(session.alive)
        XCTAssertFalse(design.board.snapshot.availability[id]?.contractAcknowledged ?? true)
        sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.3))
        XCTAssertEqual(hb_session_input_generation(session.sess),generation+1)
        XCTAssertTrue(fixtureNotices().isEmpty)
    }
    func testCandidateRecoveryRechecksInputGeneration() throws {
        let (design,id)=try claudeDesign()
        let workID=design.editor.graph.works[0].id
        let (leaf,session,original,attachment)=try launchClaudeFixture(design,id)
        try helloFixture(attachment)
        sendHook(leaf,original,.start)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.idle)
        let firstChild=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.input,.idle)
        let generation=hb_session_input_generation(session.sess)
        try design.board.setAutomatic(true)
        try releaseFixtureChild(session,original:original,child:firstChild)
        design.synchronizeLocalRuntime()
        // Recovery without a fresh official idle event must not reuse cached idle.
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.input,.idle)
        XCTAssertTrue(design.board.snapshot.engine.runs[workID]?.tickets.isEmpty == true)
        XCTAssertTrue(fixtureNotices().isEmpty)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        let child=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.idle)
        hb_session_write(session.sess,"x",1)
        let changed=hb_session_input_generation(session.sess)
        XCTAssertEqual(changed,generation+1)
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.input,.idle)
        XCTAssertTrue(design.board.snapshot.engine.runs[workID]?.tickets.isEmpty == true)
        XCTAssertTrue(fixtureNotices().isEmpty)
        XCTAssertEqual(hb_session_input_generation(session.sess),changed)
        XCTAssertEqual(session.foregroundAgentProcess,original)
        XCTAssertTrue(session.alive)
        sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        wait { self.fixtureNotices().count == 1 }
        let ticket=try XCTUnwrap(design.board.snapshot.engine.runs[workID]?.tickets.first { $0.memberID == id })
        XCTAssertEqual(ticket.processIdentity,original.identity)
    }
    func testIdleReceivedDuringAmbiguityCannotDispatchAfterRecovery() throws {
        let (design,id)=try claudeDesign()
        let workID=design.editor.graph.works[0].id
        let (leaf,session,original,attachment)=try launchClaudeFixture(design,id)
        try helloFixture(attachment)
        sendHook(leaf,original,.start)
        design.synchronizeLocalRuntime()
        let child=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        try design.board.setAutomatic(true)
        let generation=hb_session_input_generation(session.sess)
        // Official idle arrives while both candidates remain, after the last
        // ambiguity sync and before recovery. Do not sync again here.
        sendHook(leaf,original,.idle)
        let release=directory.appendingPathComponent("release")
        try Data().write(to:release)
        // Wait for child exit without driving the RunLoop, so no timer sync runs.
        let deadline=Date(timeIntervalSinceNow:4)
        while session.foregroundAgentProcess != original, Date()<deadline { usleep(10_000) }
        XCTAssertEqual(session.foregroundAgentProcess,original)
        let gone=Date(timeIntervalSinceNow:4)
        while kill(pid_t(child.pid),0)==0, Date()<gone { usleep(10_000) }
        XCTAssertNotEqual(kill(pid_t(child.pid),0),0)
        try? FileManager.default.removeItem(at:release)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        XCTAssertTrue(fixtureNotices().isEmpty)
        XCTAssertTrue(design.board.snapshot.engine.runs[workID]?.tickets.isEmpty == true)
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.input,.idle)
        // Only a fresh official idle received after recovery may dispatch.
        sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        wait { self.fixtureNotices().count == 1 }
        let ticket=try XCTUnwrap(design.board.snapshot.engine.runs[workID]?.tickets.first { $0.memberID == id })
        XCTAssertEqual(ticket.processIdentity,original.identity)
        XCTAssertGreaterThan(hb_session_input_generation(session.sess),generation)
        XCTAssertTrue(session.alive)
    }
    func testAmbiguityRetainsEventsReceivedDuringAmbiguity() throws {
        let (design,id)=try claudeDesign()
        let (leaf,session,original,attachment)=try launchClaudeFixture(design,id)
        try helloFixture(attachment)
        sendHook(leaf,original,.start)
        design.synchronizeLocalRuntime()
        var child=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.permission)
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.localRuntime.attachments[id],attachment)
        XCTAssertEqual(design.board.snapshot.availability[id]?.contractAcknowledged,true)
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.permission)
        child=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.rateLimit)
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        let limited=try XCTUnwrap(design.board.snapshot.availability[id])
        XCTAssertEqual(design.localRuntime.attachments[id],attachment)
        XCTAssertEqual(limited.input,.unknown)
        XCTAssertNotNil(limited.cooldown.last429At)
        XCTAssertTrue(limited.cooldown.active(at:Date()))
        child=try spawnFixtureChild(session,original:original)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.ended)
        try releaseFixtureChild(session,original:original,child:child)
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.localRuntime.attachments[id],attachment)
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.ended)
        XCTAssertFalse(design.board.snapshot.availability[id]?.canReceive(at:Date()) ?? true)
        XCTAssertTrue(session.alive)
    }
    func testChangingMemberToolRevokesAttachmentAndNeverInheritsHello() throws {
        let (design,id)=try claudeDesign()
        let workID=design.editor.graph.works[0].id
        let (leaf,session,original,attachment)=try launchClaudeFixture(design,id)
        try helloFixture(attachment)
        XCTAssertEqual(design.board.snapshot.availability[id]?.contractAcknowledged,true)
        sendHook(leaf,original,.start)
        design.synchronizeLocalRuntime()
        sendHook(leaf,original,.idle)
        design.synchronizeLocalRuntime()
        try design.board.setAutomatic(true)
        design.synchronizeLocalRuntime()
        wait { self.fixtureNotices().count == 1 }
        let ticket=try XCTUnwrap(design.board.snapshot.engine.runs[workID]?.tickets.first { $0.memberID == id })
        XCTAssertEqual(ticket.processIdentity,original.identity)
        let credential=try JSONDecoder().decode(CollaborationBoard.Credential.self,from:Data(contentsOf:attachment.directory.appendingPathComponent("credential.json")))
        let generation=hb_session_input_generation(session.sess)
        design.change { $0.members[0].tool = .codex }
        XCTAssertNil(design.localRuntime.attachments[id])
        XCTAssertFalse(FileManager.default.fileExists(atPath:attachment.directory.path))
        XCTAssertThrowsError(try design.board.hello(credential))
        XCTAssertNotEqual(design.board.snapshot.availability[id]?.contractAcknowledged,true)
        XCTAssertEqual(design.board.snapshot.availability[id]?.connected,false)
        XCTAssertEqual(design.board.snapshot.availability[id]?.input,.ended)
        XCTAssertTrue(design.board.snapshot.engine.runs[workID]?.tickets.isEmpty == true)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        XCTAssertEqual(self.fixtureNotices().count,1)
        XCTAssertTrue(session.alive)
        XCTAssertEqual(session.foregroundAgentProcess,original)
        design.change { $0.members[0].tool = .claude }
        let renewed=try XCTUnwrap(design.localRuntime.attachments[id])
        XCTAssertNotEqual(renewed.directory,attachment.directory)
        XCTAssertEqual(renewed.processIdentity,original.identity)
        XCTAssertEqual(renewed.tool,.claude)
        XCTAssertFalse(design.board.snapshot.availability[id]?.contractAcknowledged ?? true)
        XCTAssertThrowsError(try design.board.hello(credential))
        let renewedCredential=try JSONDecoder().decode(CollaborationBoard.Credential.self,from:Data(contentsOf:renewed.directory.appendingPathComponent("credential.json")))
        try helloFixture(renewed)
        XCTAssertTrue(design.board.snapshot.availability[id]?.contractAcknowledged == true)
        XCTAssertTrue(design.board.snapshot.engine.runs[workID]?.tickets.isEmpty == true)
        design.change { $0.members[0].tool = .custom }
        let custom=try XCTUnwrap(design.localRuntime.attachments[id])
        XCTAssertNotEqual(custom.directory,renewed.directory)
        XCTAssertEqual(custom.tool,.custom)
        XCTAssertFalse(design.board.snapshot.availability[id]?.contractAcknowledged ?? true)
        XCTAssertThrowsError(try design.board.hello(renewedCredential))
        XCTAssertThrowsError(try design.board.hello(credential))
        XCTAssertTrue(session.alive)
        XCTAssertEqual(session.foregroundAgentProcess,original)
    }
}
