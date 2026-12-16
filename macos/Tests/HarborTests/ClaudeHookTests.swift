import Darwin
import XCTest
import HarborNetworkTestSupport
@testable import HarborKit

final class ClaudeHookTests: XCTestCase {
    func testCodeBuddyObservationDoesNotEnableAutomaticInput() throws {
        let hook=try ClaudeHook(tool:.codebuddy)
        let process=try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:41,birth:12,name:"node"))
        func send(_ kind:AgentLifecycleEvent) { hook.receive(.init(session:"s",kind:kind),pid:41,birth:12) }
        send(.working)
        send(.start)
        XCTAssertEqual(hook.sample(process,inputGeneration:0)?.input,.working)
        send(.permission)
        send(.completed)
        send(.idle)
        XCTAssertEqual(hook.sample(process,inputGeneration:0)?.input,.permission)
        send(.unknown)
        send(.idle)
        XCTAssertEqual(hook.sample(process,inputGeneration:0)?.input,.unknown)
        XCTAssertNil(hook.beginPaste(generation:0) { XCTFail();return true })
        let failed=try ClaudeHookEvent.parse(Data(#"{"hook_event_name":"Stop","session_id":"s","stop_reason":"failed"}"#.utf8))
        XCTAssertEqual(failed.kind,.unknown)
    }

    func testCodeBuddyLiveHook() throws {
        let env=ProcessInfo.processInfo.environment
        guard let app=env["HARBOR_TEST_EXECUTABLE"],let path=env["HARBOR_TEST_CODEBUDDY_PATH"] else {
            throw XCTSkip("Set the CodeBuddy test path and Harbor executable")
        }
        let home=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:home,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:home) }
        let server=try LoopbackHTTPServer { _ in
            .init(status:429,headers:["Content-Type":"application/json"],body:Data(#"{"error":{"message":"rate_limit_exceeded"}}"#.utf8),delay:1)
        }
        defer { server.stop() }
        var launch=AgentLaunchConfiguration()
        launch.directory=home.path
        launch.customArguments=["--print","Say ok"]
        let plan=try AgentLaunchPlan.prepare(tool:.codebuddy,configuration:launch,inherited:[
            "HOME":home.path,"PATH":path,"CODEBUDDY_BASE_URL":server.baseURL,"CODEBUDDY_API_KEY":"fixture",
            "CODEBUDDY_DISABLE_NONESSENTIAL_TRAFFIC":"1","HTTP_PROXY":"http://127.0.0.1:1",
            "HTTPS_PROXY":"http://127.0.0.1:1","NO_PROXY":"127.0.0.1"],secret:{ _ in "" })
        let hook=try ClaudeHook(tool:.codebuddy)
        let actual=try hook.configure(plan,executable:app)
        let child=Process()
        child.executableURL=URL(fileURLWithPath:actual.arguments[0])
        child.arguments=Array(actual.arguments.dropFirst())
        child.environment=actual.environment
        child.currentDirectoryURL=home
        child.standardInput=FileHandle.nullDevice
        child.standardOutput=FileHandle.nullDevice
        try child.run()
        defer { if child.isRunning { child.terminate() }; child.waitUntilExit() }
        var seen=false
        let end=Date(timeIntervalSinceNow:15)
        while child.isRunning && Date()<end {
            if let bound=hook.boundIdentity,let process=AgentProcessObservation(sessionID:UUID(),pid:Int64(child.processIdentifier),birth:bound.birth,name:"node") {
                let state=hook.sample(process,inputGeneration:0)
                if state?.input == .working { seen=true }
                XCTAssertNotEqual(state?.input,.idle)
                XCTAssertNil(state?.completedAt)
            }
            usleep(20_000)
        }
        XCTAssertTrue(seen)
        XCTAssertFalse(child.isRunning)
        XCTAssertFalse(server.requests.isEmpty)
    }
    func testMinimalEvents() throws {
        let data = Data(#"{"hook_event_name":"StopFailure","error":"rate_limit","session_id":"private","error_details":"sensitive","prompt":"secret"}"#.utf8)
        let event = try ClaudeHookEvent.parse(data)
        XCTAssertEqual(event.kind,.rateLimit)
        let encoded = String(decoding:try JSONEncoder().encode(event),as:UTF8.self)
        for text in ["private","sensitive","secret"] { XCTAssertFalse(encoded.contains(text)) }
        XCTAssertThrowsError(try ClaudeHookEvent.parse(Data(#"{"hook_event_name":"Notification","notification_type":"idle_prompt","agent_id":"child","session_id":"private"}"#.utf8)))
        XCTAssertThrowsError(try ClaudeHookEvent.parse(Data(repeating:32,count:1024*1024+1)))
        let idle = try ClaudeHookEvent.parse(Data(#"{"hook_event_name":"Notification","notification_type":"idle_prompt","session_id":"private"}"#.utf8))
        XCTAssertEqual(idle.kind,.idle)
        XCTAssertEqual(try ClaudeHookEvent.parse(Data(#"{"hook_event_name":"Stop","session_id":"private"}"#.utf8)).kind,.completed)
    }

    func testUnrelatedNotificationCannotUnlockPermissionOrBusyTurn() throws {
        let hook = try ClaudeHook()
        let process = try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:41,birth:12,name:"claude"))
        let notice = try ClaudeHookEvent.parse(Data(#"{"hook_event_name":"Notification","notification_type":"auth_success","session_id":"test"}"#.utf8))
        func send(_ kind: ClaudeHookEvent.Kind) {
            hook.receive(.init(session:notice.session,kind:kind),pid:41,birth:12)
        }
        func sample() -> AgentAvailability.Input? { hook.sample(process,inputGeneration:0)?.input }
        send(.start)
        XCTAssertEqual(sample(),.unknown)
        send(.working)
        send(notice.kind)
        send(.idle)
        XCTAssertEqual(sample(),.working)
        send(.permission)
        send(notice.kind)
        send(.idle)
        XCTAssertEqual(sample(),.permission)
        send(.toolActivity)
        send(.completed)
        send(.idle)
        XCTAssertEqual(sample(),.idle)
        send(notice.kind)
        XCTAssertEqual(sample(),.unknown)
    }

    func testPasteCannotSubmitTwiceOrAcrossNewHookEvents() throws {
        let hook=try ClaudeHook()
        let process=try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:41,birth:12,name:"claude.exe"))
        func send(_ kind:ClaudeHookEvent.Kind) {
            hook.receive(.init(session:"a",kind:kind),pid:41,birth:12)
        }
        send(.start)
        _=hook.sample(process,inputGeneration:1)
        send(.idle)
        XCTAssertNil(hook.beginPaste(generation:2) { XCTFail(); return true })
        let first=try XCTUnwrap(hook.beginPaste(generation:1) { true })
        XCTAssertTrue(hook.submitPaste(first) { true })
        XCTAssertFalse(hook.submitPaste(first) { XCTFail(); return true })
        send(.unknown)
        send(.idle)
        let cancelled=try XCTUnwrap(hook.beginPaste(generation:1) { true })
        hook.setAmbiguity(true)
        XCTAssertFalse(hook.submitPaste(cancelled) { XCTFail(); return true })
        hook.setAmbiguity(false)
        for kind in [ClaudeHookEvent.Kind.permission,.working,.notification,.rateLimit,.ended] {
            send(.unknown)
            send(.idle)
            let paste=try XCTUnwrap(hook.beginPaste(generation:1) { true })
            send(kind)
            XCTAssertFalse(hook.submitPaste(paste) { XCTFail(); return true })
        }
    }
    func testSharedLifecycleWireNamesAndInputGuards() throws {
        let names=["start","working","toolActivity","permission","idle","notification","unknown","completed","rateLimit","ended"]
        XCTAssertEqual(AgentLifecycleEvent.allCases.map(\.rawValue),names)
        for event in AgentLifecycleEvent.allCases {
            let data=try JSONEncoder().encode(event)
            XCTAssertEqual(try JSONDecoder().decode(RemoteAgentStateEvent.Kind.self,from:data),event)
            XCTAssertEqual(event.transition(from:.ended),.ended)
        }
        for event in [AgentLifecycleEvent.idle,.start,.completed,.notification] {
            XCTAssertEqual(event.transition(from:.permission),.permission)
        }
        XCTAssertEqual(AgentLifecycleEvent.idle.transition(from:.unknown,ambiguous:true),.unknown)
        XCTAssertEqual(AgentLifecycleEvent.toolActivity.transition(from:.unknown,suppressToolActivity:true),.unknown)
        XCTAssertEqual(AgentLifecycleEvent.completed.transition(from:.working),.unknown)
        XCTAssertEqual(AgentLifecycleEvent.idle.transition(from:.unknown),.idle)
    }
    func testIdentityAndIdleInvalidation() throws {
        let hook = try ClaudeHook()
        let process = try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:41,birth:12,name:"claude"))
        func send(_ kind: ClaudeHookEvent.Kind) {
            hook.receive(.init(session:"a",kind:kind),pid:41,birth:12)
        }
        func sample(_ generation:UInt64 = 0) -> AgentAvailability.Input? {
            hook.sample(process,inputGeneration:generation)?.input
        }
        send(.idle)
        XCTAssertNil(sample())
        send(.start)
        XCTAssertEqual(sample(),.unknown)
        send(.working)
        send(.idle)
        XCTAssertEqual(sample(),.working)
        send(.permission)
        send(.idle)
        XCTAssertEqual(sample(),.permission)
        send(.completed)
        send(.idle)
        XCTAssertEqual(sample(),.permission)
        send(.unknown)
        send(.idle)
        XCTAssertEqual(sample(),.idle)
        XCTAssertEqual(sample(1),.unknown)
        send(.idle)
        XCTAssertEqual(sample(1),.idle)
        hook.setAmbiguity(true)
        XCTAssertEqual(sample(1),.unknown)
        send(.idle)
        XCTAssertEqual(sample(1),.unknown)
        hook.setAmbiguity(false)
        send(.idle)
        XCTAssertEqual(sample(1),.idle)
        hook.setAmbiguity(false)
        XCTAssertEqual(sample(1),.idle)
        send(.rateLimit)
        XCTAssertEqual(hook.sample(process,inputGeneration:1)?.limit?.source,.structured)
        send(.completed)
        XCTAssertNil(hook.sample(process,inputGeneration:1)?.completedAt)
        send(.working)
        send(.completed)
        XCTAssertNotNil(hook.sample(process,inputGeneration:1)?.completedAt)
        XCTAssertEqual(sample(1),.unknown)
        let other = try XCTUnwrap(AgentProcessObservation(sessionID:process.sessionID,pid:41,birth:13,name:"claude"))
        XCTAssertNil(hook.sample(other,inputGeneration:1))
        send(.ended)
        send(.idle)
        XCTAssertEqual(sample(),.ended)
    }

    func testRateLimitCountsOncePerTurnIncludingLateFailures() throws {
        let hook=try ClaudeHook()
        let process=try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:41,birth:12,name:"claude"))
        func send(_ kind:ClaudeHookEvent.Kind) {
            hook.receive(.init(session:"a",kind:kind),pid:41,birth:12)
        }
        send(.start); send(.working); send(.rateLimit)
        let first=try XCTUnwrap(hook.sample(process,inputGeneration:0)?.limit)
        for name in ["PreToolUse","PostToolUse"] {
            let event=try ClaudeHookEvent.parse(Data("{\"hook_event_name\":\"\(name)\",\"session_id\":\"a\"}".utf8))
            send(event.kind)
            XCTAssertEqual(hook.sample(process,inputGeneration:0)?.input,.unknown)
        }
        send(.unknown); send(.rateLimit)
        XCTAssertEqual(hook.sample(process,inputGeneration:0)?.limit,first)
        send(.working); send(.ended); send(.completed); send(.rateLimit)
        let second=try XCTUnwrap(hook.sample(process,inputGeneration:0)?.limit)
        XCTAssertNotEqual(second.id,first.id)
        send(.rateLimit); send(.completed); send(.idle)
        let sample=try XCTUnwrap(hook.sample(process,inputGeneration:0))
        XCTAssertEqual(sample.limit,second)
        XCTAssertEqual(sample.input,.ended)
        XCTAssertNil(sample.completedAt)
    }

    func testLimitAfterSessionEndDoesNotReviveProcess() throws {
        let hook = try ClaudeHook()
        let process = try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:41,birth:12,name:"claude"))
        for kind in [ClaudeHookEvent.Kind.start,.working,.ended,.rateLimit,.idle] {
            hook.receive(.init(session:"a",kind:kind),pid:41,birth:12)
        }
        let sample = try XCTUnwrap(hook.sample(process,inputGeneration:0))
        XCTAssertEqual(sample.input,.ended)
        let event = try XCTUnwrap(sample.limit)
        hook.receive(.init(session:"a",kind:.rateLimit),pid:41,birth:12)
        XCTAssertEqual(hook.sample(process,inputGeneration:0)?.limit,event)
    }

    func testInteractiveClaudePermissionWait() throws {
        try runInteractiveClaude(awaitIdle:false)
    }

    func testInteractiveClaudeIdleThenPermissionWait() throws {
        try runInteractiveClaude(awaitIdle:true)
    }

    func testInteractiveClaudeReadsAndAcknowledgesBoardMessage() throws {
        try runInteractiveClaude(awaitIdle:false,receipt:true)
    }

    private struct Question {
        let board: CollaborationBoard
        let sender: CollaborationGraph.Member
        let recipient: CollaborationGraph.Member
        let work: CollaborationGraph.Work
        let messageID: UUID
        let marker: String
        var resumeReply: UUID? = nil
    }

    func testInteractiveAutomaticHandoffAfterRateLimit() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        var graph=CollaborationGraph()
        graph.members=["Primary","Backup"].map { name in
            var member=CollaborationGraph.Member(name:name,binding:.init(tabID:UUID(),paneID:UUID()))
            member.tool = .claude
            member.launch.estimatedCooldownSeconds=300
            return member
        }
        let template=AgentPromptTemplate(name:"Review",role:.backend,prompt:"Check the API contract")
        var work=CollaborationGraph.Work(name:"API contract")
        work.concurrency=1
        work.assignments=graph.members.map { .init(memberID:$0.id,role:template.role,prompt:template.prompt,
            templateVersion:template.version,templateID:template.id,templateName:template.name) }
        graph.works=[work]
        let board=try CollaborationBoard(directory:directory,initialGraph:graph)
        defer { board.close() }
        let handoff=Handoff(board:board,work:work,template:template,primary:graph.members[0],backup:graph.members[1])
        try runInteractiveClaude(awaitIdle:true,handoff:handoff)
        let run=try XCTUnwrap(board.snapshot.engine.runs[work.id])
        let tickets=try XCTUnwrap(run.dispatched)
        XCTAssertEqual(tickets.map(\.memberID),graph.members.map(\.id))
        XCTAssertEqual(tickets.map(\.round),[1,1])
        XCTAssertTrue(tickets.allSatisfy { $0.ownerConfirmed != true })
        XCTAssertNotEqual(tickets.first?.processIdentity,tickets.last?.processIdentity)
    }

    private struct Handoff {
        let board: CollaborationBoard
        let work: CollaborationGraph.Work
        let template: AgentPromptTemplate
        let primary, backup: CollaborationGraph.Member
    }

    private func runInteractiveClaude(awaitIdle:Bool,receipt:Bool = false,question:Question? = nil,
                                      handoff:Handoff? = nil,isBackup:Bool = false) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["HARBOR_TEST_CLAUDE"], let harbor = env["HARBOR_TEST_EXECUTABLE"] else {
            throw XCTSkip("Set HARBOR_TEST_CLAUDE and HARBOR_TEST_EXECUTABLE to test the installed CLI")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let home = directory.resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at:home) }
        let project = home.appendingPathComponent("project")
        try FileManager.default.createDirectory(at:project,withIntermediateDirectories:false)
        let canonical = try XCTUnwrap(realpath(project.path,nil))
        defer { free(canonical) }
        let workspace = String(cString:canonical)
        let config: [String:Any] = ["hasCompletedOnboarding":true,"theme":"dark"]
        try JSONSerialization.data(withJSONObject:config).write(to:home.appendingPathComponent(".claude.json"))
        let hook = try ClaudeHook()
        let startEvent =
            #"{"type":"message_start","message":{"id":"msg_local","type":"message","role":"assistant","model":"claude-sonnet-4-6","content":[],"stop_reason":null,"stop_sequence":null,"usage":{"input_tokens":12,"output_tokens":0}}}"#
        func response(_ events:[String]) throws -> String {
            try ([startEvent] + events + [#"{"type":"message_stop"}"#]).map { json in
                let event = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(json.utf8)) as? [String:Any])
                return "event: \(try XCTUnwrap(event["type"] as? String))\ndata: \(json)\n\n"
            }.joined()
        }
        let stream = try response([
            #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_local","name":"Write","input":{}}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"file_path\":\"fixture.txt\",\"content\":\"fixture\"}"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use","stop_sequence":null},"usage":{"output_tokens":4}}"#,
        ])
        let reply = try response([
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"ready"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":4}}"#
        ])
        let messageID = question?.messageID ?? UUID()
        let template = handoff?.template ?? AgentPromptTemplate(name:"Fixture review",role:.backend,prompt:"Review \(UUID().uuidString)")
        let marker = question?.marker ?? UUID().uuidString
        let replyID = UUID()
        var work = handoff?.work ?? question?.work ?? CollaborationGraph.Work(name:"Review fixture")
        let ack = "./board ack \(messageID.uuidString)"
        let postReply = "./board post --id \(replyID.uuidString) --work \(work.id.uuidString) --round 1 --kind reply --summary received --reply-to \(messageID.uuidString) --to work"
        let postQuestion = "./board post --id \(messageID.uuidString) --work \(work.id.uuidString) --round 1 --kind question --summary \(marker) --to work"
        let commands: [String]
        if awaitIdle {
            commands = ["./board task \(work.id.uuidString)"]
        } else if let id = question?.resumeReply {
            commands = ["./board hello","./board pending","./board read \(id.uuidString)","./board ack \(id.uuidString)","./board pending"]
        } else if question != nil {
            commands = ["./board hello",postQuestion]
        } else {
            commands = ["./board hello","./board read \(messageID.uuidString)",ack,ack,postReply,postReply,"./board pending"]
        }
        let resumeID = question?.resumeReply
        let calls = try commands.enumerated().map { index, command in
            let input = String(decoding:try JSONEncoder().encode(["command":command]),as:UTF8.self)
            let encoded = String(decoding:try JSONEncoder().encode(input),as:UTF8.self)
            return try response([
                #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_board_\#(index)","name":"Bash","input":{}}}"#,
                #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":\#(encoded)}}"#,
                #"{"type":"content_block_stop","index":0}"#,
                #"{"type":"message_delta","delta":{"stop_reason":"tool_use","stop_sequence":null},"usage":{"output_tokens":4}}"#
            ])
        }
        let server = try LoopbackHTTPServer { request in
            guard request.path.hasPrefix("/v1/messages") else { return .init(status:404) }
            if receipt || awaitIdle {
                guard let json = try? JSONSerialization.jsonObject(with:request.body) as? [String:Any],
                      let messages = json["messages"] as? [[String:Any]] else { return .init(status:400) }
                let results = messages.compactMap { $0["content"] as? [[String:Any]] }.flatMap { $0 }
                    .filter { $0["type"] as? String == "tool_result" }
                let step = results.count
                let valid = results.enumerated().allSatisfy { index, result in
                    result["tool_use_id"] as? String == "toolu_board_\(index)" && result["is_error"] as? Bool != true
                }
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .secondsSince1970
                let replies = results.compactMap { result -> BoardRPCReply? in
                    guard let text = result["content"] as? String else { return nil }
                    return try? decoder.decode(BoardRPCReply.self,from:Data(text.utf8))
                }
                let succeeded = replies.count == step && replies.allSatisfy { $0.ok && $0.version == 1 }
                if awaitIdle {
                    let text = String(decoding:request.body,as:UTF8.self)
                    guard text.contains("Harbor assignment ") else {
                        return .init(headers:["Content-Type":"text/event-stream"],body:Data(reply.utf8))
                    }
                    if handoff != nil && !isBackup {
                        return .init(status:429,json:#"{"type":"error","error":{"type":"rate_limit_error","message":"Rate limit exceeded"}}"#,
                                     headers:["x-should-retry":"false"])
                    }
                    if step == 0 {
                        return .init(headers:["Content-Type":"text/event-stream"],body:Data(calls[0].utf8))
                    }
                    guard valid, succeeded, step == 1, let task = replies.first?.task, let ticket = task.ticket,
                          task.assignment.templateID == template.id, task.assignment.templateVersion == template.version,
                          task.assignment.role == template.role, task.assignment.prompt == template.prompt,
                          ticket.memberID == task.assignment.memberID, text.contains("Harbor assignment \(ticket.id.uuidString).")
                    else { return .init(status:400) }
                    return .init(headers:["Content-Type":"text/event-stream"],body:Data(stream.utf8))
                }
                var proceed = valid && succeeded && step < calls.count
                if proceed, let resumeID {
                    if step >= 2 { proceed = replies[1].messages?.map(\.id) == [resumeID] }
                    if step >= 3 {
                        proceed = proceed && replies[2].message?.id == resumeID && replies[2].message?.replyTo == messageID
                    }
                } else if proceed {
                    if step >= 2 { proceed = replies[1].message?.id == messageID && replies[1].message?.summary == marker }
                    if step >= 5 { proceed = proceed && replies[4].message?.id == replyID }
                    if step >= 6 { proceed = proceed && replies[5].message == replies[4].message }
                }
                let answer = proceed ? calls[step] : reply
                return .init(headers:["Content-Type":"text/event-stream"],body:Data(answer.utf8))
            }
            return .init(headers:["Content-Type":"text/event-stream"],body:Data(stream.utf8))
        }
        defer { server.stop() }
        var launch = AgentLaunchConfiguration()
        launch.directory = project.path
        launch.modelID = "claude-sonnet-4-6"
        launch.customArguments = ["--setting-sources","","--tools","Write","--","Create fixture.txt"]
        if awaitIdle {
            launch.customArguments = ["--setting-sources","","--tools","Write,Bash","--allowedTools","Bash(\(commands[0]))","--","Say ready"]
        }
        if receipt {
            launch.customArguments = ["--setting-sources","","--tools","Bash","--allowedTools"] +
                commands.map { "Bash(\($0))" } + ["--",question == nil ? "Receive the local fixture message" : "Send the local fixture question"]
        }
        let bin = URL(fileURLWithPath:executable).deletingLastPathComponent().path
        let plan = try AgentLaunchPlan.prepare(tool:.claude,configuration:launch,
            inherited:["HOME":home.path,"CLAUDE_CONFIG_DIR":home.path,"PATH":bin+":/usr/bin:/bin",
                       "TERM":"xterm-256color","CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1"],
            profile:[.init(key:"ANTHROPIC_BASE_URL",value:server.baseURL),.init(key:"ANTHROPIC_AUTH_TOKEN",secretID:"test")],
            secret:{ _ in "local-fixture" })
        let configured = try hook.configure(plan,executable:harbor)
        var master:Int32 = -1, slave:Int32 = -1
        var size = winsize(ws_row:40,ws_col:120,ws_xpixel:0,ws_ypixel:0)
        guard openpty(&master,&slave,nil,nil,&size) == 0 else { throw POSIXError(.EIO) }
        defer { close(master); close(slave) }
        let terminal = FileHandle(fileDescriptor:slave,closeOnDealloc:false)
        let child = Process()
        child.executableURL = URL(fileURLWithPath:executable)
        child.currentDirectoryURL = project
        child.arguments = Array(configured.arguments.dropFirst())
        child.environment = configured.environment
        child.standardInput = terminal
        child.standardOutput = terminal
        child.standardError = terminal
        try child.run()
        defer {
            if child.isRunning { kill(child.processIdentifier,SIGKILL) }
            child.waitUntilExit()
        }
        var mib: [Int32] = [CTL_KERN,KERN_PROC,KERN_PROC_PID,child.processIdentifier]
        var info = kinfo_proc(), count = MemoryLayout<kinfo_proc>.size
        XCTAssertEqual(sysctl(&mib,4,&info,&count,nil,0),0)
        let start = info.kp_proc.p_starttime
        let process = try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:Int64(child.processIdentifier),
            birth:UInt64(start.tv_sec)*1_000_000 + UInt64(start.tv_usec),name:"claude"))
        var fd = pollfd(fd:master,events:Int16(POLLIN),revents:0)
        var buffer = [UInt8](repeating:0,count:8192)
        var generation: UInt64 = 0
        var member = question?.sender ?? CollaborationGraph.Member(name:"Interactive",binding:.init(tabID:UUID(),paneID:UUID()))
        if let handoff { member = isBackup ? handoff.backup : handoff.primary }
        member.tool = .claude
        var sender = CollaborationGraph.Member(name:"Sender",binding:.init(tabID:UUID(),paneID:UUID()))
        sender.tool = .claude
        let board: CollaborationBoard
        if let handoff {
            board = handoff.board
        } else if let question {
            board = question.board
        } else {
            var graph = CollaborationGraph()
            graph.members = receipt ? [member,sender] : [member]
            work.assignments = graph.members.map { .init(memberID:$0.id) }
            if awaitIdle {
                work.assignments = [.init(memberID:member.id,role:template.role,prompt:template.prompt,
                    templateVersion:template.version,templateID:template.id,templateName:template.name)]
            }
            graph.works = [work]
            board = try CollaborationBoard(directory:home.appendingPathComponent("board"),initialGraph:graph)
        }
        defer { if question == nil && handoff == nil { board.close() } }
        let runtime = BoardLocalRuntime(board:board,executable:URL(fileURLWithPath:harbor))
        defer { runtime.stop() }
        var expectedLine: String?
        if receipt {
            try runtime.synchronize([member.id:process])
            let helper = try XCTUnwrap(runtime.attachments[member.id]?.helper)
            try FileManager.default.createSymbolicLink(at:project.appendingPathComponent("board"),withDestinationURL:helper)
            if question == nil {
                try runInteractiveClaude(awaitIdle:false,receipt:true,question:Question(board:board,
                    sender:sender,recipient:member,work:work,messageID:messageID,marker:marker))
                XCTAssertTrue(child.isRunning)
                XCTAssertFalse(board.snapshot.availability[sender.id]?.connected == true)
            }
        }
        if awaitIdle {
            try runtime.synchronize([member.id:process])
            let hello = Process()
            hello.executableURL = try XCTUnwrap(runtime.attachments[member.id]?.helper)
            try FileManager.default.createSymbolicLink(at:project.appendingPathComponent("board"),withDestinationURL:try XCTUnwrap(hello.executableURL))
            hello.arguments = ["hello"]
            hello.standardOutput = FileHandle.nullDevice
            try hello.run()
            hello.waitUntilExit()
            XCTAssertEqual(hello.terminationStatus,0)
            try board.setAutomatic(true)
            XCTAssertNil(try board.notice(member:member.id,process:process.identity,manual:false,alreadySent:[],at:Date()))
        }
        let deadline = ContinuousClock.now + .seconds(awaitIdle ? 80 : 12)
        var transcript = Data()
        var confirmed = false
        var permissionSince: ContinuousClock.Instant?
        while child.isRunning && ContinuousClock.now < deadline {
            if poll(&fd,1,50) > 0 {
                let n = read(master,&buffer,buffer.count)
                if n > 0 && !confirmed {
                    transcript.append(contentsOf:buffer.prefix(n))
                    guard transcript.count < 65536 else { return XCTFail("Unexpected startup output") }
                }
                if !confirmed {
                    let text = String(decoding:transcript,as:UTF8.self)
                        .replacingOccurrences(of:#"\x1b\[[0-9;?]*[A-Za-z]"#,with:"",options:.regularExpression)
                        .filter { !$0.isWhitespace }
                    if text.contains("Accessingworkspace:"+workspace), text.contains("Yes,Itrustthisfolder"),
                       text.contains("Entertoconfirm") {
                        confirmed = true
                        Thread.sleep(forTimeInterval:0.4)
                        XCTAssertEqual(write(master,"\r",1),1)
                    }
                }
            }
            let observation = hook.sample(process,inputGeneration:generation)
            let state = observation?.input
            if let handoff,!isBackup,let limit=observation?.limit {
                XCTAssertEqual(generation,1)
                XCTAssertEqual(limit.source,.structured)
                try board.rateLimit(member:member.id,event:limit)
                XCTAssertTrue(board.snapshot.engine.runs[work.id]?.tickets.isEmpty == true)
                try runInteractiveClaude(awaitIdle:true,handoff:handoff,isBackup:true)
                XCTAssertTrue(child.isRunning)
                XCTAssertTrue(board.snapshot.availability[member.id]?.cooldown.active(at:Date()) == true)
                return
            }
            if receipt {
                if observation?.completedAt != nil {
                    let snapshot = board.snapshot
                    XCTAssertEqual(snapshot.availability[member.id]?.contractAcknowledged,true)
                    let message = try XCTUnwrap(snapshot.messages.first { $0.id == messageID })
                    if let question, resumeID == nil {
                        XCTAssertEqual(message.sender,member.id)
                        XCTAssertEqual(message.recipients,[question.recipient.id])
                        XCTAssertEqual(message.summary,marker)
                        XCTAssertEqual(message.deliveries[question.recipient.id],.queued)
                        XCTAssertNotEqual(snapshot.availability[question.recipient.id]?.processIdentity,process.identity)
                        return
                    }
                    let recipient = question?.recipient.id ?? member.id
                    let author = question?.sender.id ?? sender.id
                    XCTAssertEqual(message.deliveries[recipient],.acknowledged)
                    XCTAssertEqual(snapshot.messages.count,2)
                    let response = try XCTUnwrap(snapshot.messages.first { $0.id == (resumeID ?? replyID) })
                    XCTAssertEqual(response.replyTo,messageID)
                    XCTAssertEqual(response.sender,recipient)
                    XCTAssertEqual(response.recipients,[author])
                    XCTAssertEqual(response.deliveries[author],resumeID == nil ? .queued : .acknowledged)
                    let last = try XCTUnwrap(server.requests.last { $0.path.hasPrefix("/v1/messages") })
                    let json = try XCTUnwrap(JSONSerialization.jsonObject(with:last.body) as? [String:Any])
                    let history = try XCTUnwrap(json["messages"] as? [[String:Any]])
                    let blocks = try XCTUnwrap(history.last?["content"] as? [[String:Any]])
                    let pending = try XCTUnwrap(blocks.first { $0["tool_use_id"] as? String == "toolu_board_\(commands.count-1)" })
                    let text = try XCTUnwrap(pending["content"] as? String)
                    let result = try JSONDecoder().decode(BoardRPCReply.self,from:Data(text.utf8))
                    XCTAssertTrue(result.ok)
                    XCTAssertEqual(result.messages,[])
                    if question == nil {
                        try runInteractiveClaude(awaitIdle:false,receipt:true,question:Question(board:board,
                            sender:sender,recipient:member,work:work,messageID:messageID,marker:marker,resumeReply:replyID))
                        XCTAssertTrue(child.isRunning)
                        XCTAssertEqual(board.snapshot.availability[member.id]?.processIdentity,process.identity)
                    }
                    return
                }
                continue
            }
            if awaitIdle && generation == 0 && state == .idle {
                XCTAssertNotNil(observation?.completedAt)
                var state = try XCTUnwrap(board.snapshot.availability[member.id])
                state.input = .idle
                state.agentVerified = true
                try board.updateAvailability(member:member.id,state,at:Date())
                let notice = try XCTUnwrap(board.notice(member:member.id,process:process.identity,manual:false,alreadySent:[],at:Date()))
                let ticket = try XCTUnwrap(board.snapshot.engine.runs[work.id]?.tickets.first)
                XCTAssertEqual(notice,.task(work:work.id,ticket:ticket.id))
                let attachment = try XCTUnwrap(runtime.attachments[member.id])
                expectedLine = attachment.noticeText(notice)
                let prompt = Data(try XCTUnwrap(attachment.claudeNoticeLine(notice)).utf8)
                let paste = prompt.dropLast()
                XCTAssertEqual(paste.withUnsafeBytes { write(master,$0.baseAddress,paste.count) },paste.count)
                XCTAssertNil(try board.notice(member:member.id,process:process.identity,manual:false,alreadySent:[notice],at:Date()))
                generation += 1
                XCTAssertNotEqual(hook.sample(process,inputGeneration:generation)?.input,.idle)
                // Match the owner: send Return separately so Claude submits the paste.
                Thread.sleep(forTimeInterval:0.2)
                XCTAssertEqual(write(master,"\r",1),1)
            }
            if let permissionSince {
                guard state == .permission else { return XCTFail("Permission wait cleared without a decision") }
                guard ContinuousClock.now - permissionSince >= .seconds(1) else { continue }
                XCTAssertEqual(generation,awaitIdle ? 1 : 0)
                if let expectedLine {
                    let messages = try server.requests.filter { $0.path.hasPrefix("/v1/messages") }.map {
                        let json = try XCTUnwrap(JSONSerialization.jsonObject(with:$0.body) as? [String:Any])
                        return String(describing:json["messages"] ?? "")
                    }
                    XCTAssertTrue(messages.contains { $0.contains(expectedLine) })
                    XCTAssertEqual(board.snapshot.engine.runs[work.id]?.tickets.count,1)
                }
                XCTAssertFalse(FileManager.default.fileExists(atPath:project.appendingPathComponent("fixture.txt").path))
                return
            }
            if state == .permission {
                if awaitIdle {
                    XCTAssertTrue(server.requests.contains { String(decoding:$0.body,as:UTF8.self).contains(template.prompt) })
                }
                permissionSince = .now
            }
        }
        XCTFail("No sustained permission wait. Messages: \(server.requests.filter { $0.path.hasPrefix("/v1/messages") }.count), workspace confirmed: \(confirmed), CLI running: \(child.isRunning), generation: \(generation), state: \(String(describing:hook.sample(process,inputGeneration:generation)?.input))")
    }

    func testLocalClaudeStartup() throws {
        try runLocalClaude(rateLimited:true)
    }

    func testLocalClaudeSuccessfulTurn() throws {
        try runLocalClaude(rateLimited:false)
    }

    func testTwoClaudeProcessesHandOffOneManualTaskAfterRateLimit() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        var graph=CollaborationGraph()
        graph.members=["First","Backup"].map { .init(name:$0,binding:.init(tabID:UUID(),paneID:UUID())) }
        var work=CollaborationGraph.Work(name:"API contract")
        work.concurrency=1
        work.assignments=graph.members.map {
            .init(memberID:$0.id,role:.backend,prompt:"Check API for \($0.name)",templateID:UUID(),templateName:$0.name)
        }
        graph.works=[work]
        let board=try CollaborationBoard(directory:directory,initialGraph:graph)
        defer { board.close() }
        try runLocalClaude(rateLimited:true,shared:board)
        let first=try XCTUnwrap(board.snapshot.engine.runs[work.id]?.dispatched?.first)
        let state=try XCTUnwrap(board.snapshot.availability[first.memberID])
        XCTAssertTrue(state.cooldown.active(at:Date()))
        XCTAssertTrue(board.snapshot.engine.runs[work.id]?.tickets.isEmpty == true)
        try runLocalClaude(rateLimited:false,shared:board)
        let run=try XCTUnwrap(board.snapshot.engine.runs[work.id])
        let tickets=try XCTUnwrap(run.dispatched)
        XCTAssertEqual(tickets.map(\.memberID),graph.members.map(\.id))
        XCTAssertEqual(tickets.map(\.round),[1,1])
        XCTAssertNotEqual(first.processIdentity,tickets.last?.processIdentity)
        XCTAssertEqual(run.results.map(\.memberID),[graph.members[1].id])
        XCTAssertEqual(run.phase,.passed)
    }

    func testManualClaudeReviewReturnsWorkThenAcceptsSecondRound() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        var graph=CollaborationGraph()
        graph.members=["Implementer","Reviewer","Unrelated"].map { .init(name:$0,tool:.claude,binding:.init(tabID:UUID(),paneID:UUID())) }
        var job=CollaborationGraph.Work(name:"Implement API")
        job.assignments=[.init(memberID:graph.members[0].id,role:.backend,prompt:"Implement the API contract.")]
        var review=CollaborationGraph.Work(name:"Review API",kind:.review)
        review.assignments=[.init(memberID:graph.members[1].id,role:.testing,prompt:"Verify the API contract.")]
        review.reworkTarget=job.id
        graph.works=[job,review]
        graph.edges=[.init(from:job.id,to:review.id)]
        let board=try CollaborationBoard(directory:directory,initialGraph:graph)
        defer { board.close() }
        for round in 1...2 {
            try runLocalClaude(rateLimited:false,shared:board,work:job)
            XCTAssertEqual(board.snapshot.engine.runs[job.id]?.round,round)
            try runLocalClaude(rateLimited:false,shared:board,work:review,reject:round == 1)
            let run=try XCTUnwrap(board.snapshot.engine.runs[job.id])
            XCTAssertEqual(run.round,2)
            XCTAssertEqual(run.history.count,1)
            XCTAssertEqual(run.results.count,round-1)
        }
        XCTAssertEqual(board.snapshot.engine.runs[review.id]?.phase,.passed)
        let messages=board.snapshot.messages
        XCTAssertEqual(messages.map(\.recipients),[1,0,1,0].map { [graph.members[$0].id] })
        let observer=try board.register(member:graph.members[2].id,process:UUID())
        try board.hello(observer)
        XCTAssertTrue(try board.messages(observer).isEmpty)
    }

    private func runLocalClaude(rateLimited:Bool,shared:CollaborationBoard? = nil,
                                work:CollaborationGraph.Work? = nil,reject:Bool = false) throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["HARBOR_TEST_CLAUDE"], let harbor = env["HARBOR_TEST_EXECUTABLE"] else {
            throw XCTSkip("Set HARBOR_TEST_CLAUDE and HARBOR_TEST_EXECUTABLE to test the installed CLI")
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:home,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:home) }
        let hook = try ClaudeHook()
        struct Event:Decodable { let type:String }
        let response=reject ? "missing-api-field" : "harbor-loopback-ok"
        let stream = try [
            #"{"type":"message_start","message":{"id":"msg_local","type":"message","role":"assistant","model":"claude-sonnet-4-6","content":[],"stop_reason":null,"stop_sequence":null,"usage":{"input_tokens":12,"output_tokens":0}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(response)"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":4}}"#,
            #"{"type":"message_stop"}"#
        ].map { json in
            let event = try JSONDecoder().decode(Event.self,from:Data(json.utf8))
            return "event: \(event.type)\ndata: \(json)\n\n"
        }.joined()
        let server = try LoopbackHTTPServer { request in
            guard request.path.hasPrefix("/v1/messages") else { return .init(status:404) }
            if !rateLimited { return .init(headers:["Content-Type":"text/event-stream"],body:Data(stream.utf8)) }
            return .init(status:429,json:#"{"type":"error","error":{"type":"rate_limit_error","message":"Rate limit exceeded"}}"#,
                  headers:["x-should-retry":"false"])
        }
        defer { server.stop() }
        var config=AgentLaunchConfiguration()
        config.directory=home.path
        config.modelID="claude-sonnet-4-6"
        let template=AgentPromptTemplate(name:"Review API",role:.backend,prompt:"Review the Harbor fixture API contract.")
        try template.validate()
        config.customArguments=["-p","--setting-sources","","--no-session-persistence","--tools",""]
        let bin=URL(fileURLWithPath:executable).deletingLastPathComponent().path
        let plan=try AgentLaunchPlan.prepare(tool:.claude,configuration:config,
            inherited:["HOME":home.path,"CLAUDE_CONFIG_DIR":home.path,"PATH":bin+":/usr/bin:/bin",
                       "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1"],
            profile:[.init(key:"ANTHROPIC_BASE_URL",value:server.baseURL),.init(key:"ANTHROPIC_API_KEY",secretID:"test")],
            secret:{ _ in "local-fixture" })
        let configured = try hook.configure(plan,executable:harbor)
        let child = Process()
        child.executableURL = URL(fileURLWithPath:executable)
        child.currentDirectoryURL = home
        child.arguments = Array(configured.arguments.dropFirst())
        child.environment = configured.environment
        let input=Pipe()
        child.standardInput = input
        let output=Pipe()
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        try child.run()
        defer {
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }
        var mib: [Int32] = [CTL_KERN,KERN_PROC,KERN_PROC_PID,child.processIdentifier]
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.size
        XCTAssertEqual(sysctl(&mib,4,&info,&size,nil,0),0)
        let start = info.kp_proc.p_starttime
        let process = try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:Int64(child.processIdentifier),
            birth:UInt64(start.tv_sec)*1_000_000 + UInt64(start.tv_usec),name:"claude"))
        var workflow=CollaborationGraph()
        var actor=CollaborationGraph.Member(name:"API reviewer",binding:.init(tabID:UUID(),paneID:UUID()))
        var job=CollaborationGraph.Work(name:"Check local API")
        job.assignments=[.init(memberID:actor.id,role:template.role,prompt:template.prompt,
                               templateVersion:template.version,templateID:template.id,templateName:template.name)]
        workflow.members=[actor]
        workflow.works=[job]
        if let shared {
            workflow=shared.snapshot.engine.graph
            job=work ?? workflow.works[0]
            let memberID=work?.assignments.first?.memberID ?? workflow.members[rateLimited ? 0 : 1].id
            actor=try XCTUnwrap(workflow.members.first { $0.id == memberID })
        }
        let inbox=try shared ?? CollaborationBoard(directory:home.appendingPathComponent("inbox"),initialGraph:workflow)
        defer { if shared == nil { inbox.close() } }
        let identity=try inbox.register(member:actor.id,process:process.identity)
        var observation=AgentAvailability()
        observation.connected=true
        observation.processIdentity=process.identity
        try inbox.updateAvailability(member:actor.id,observation,at:Date())
        try inbox.hello(identity)
        let preview=try XCTUnwrap(inbox.manualOffer(member:actor.id,process:process.identity,at:Date()))
        let ticket=try inbox.confirmManual(preview,at:Date())
        let task=try inbox.task(job.id,credential:identity)
        let expected=try XCTUnwrap(job.assignments.first { $0.memberID == actor.id })
        XCTAssertEqual(task.assignment,expected)
        XCTAssertEqual(task.ticket?.id,ticket.id)
        if shared != nil, work == nil, !rateLimited {
            let first=workflow.members[0].id
            let status=try XCTUnwrap(inbox.snapshot.availability[first])
            let expired=try XCTUnwrap(status.cooldown.availableAt).addingTimeInterval(1)
            XCTAssertNil(try inbox.manualOffer(member:first,process:try XCTUnwrap(status.processIdentity),at:expired))
            XCTAssertEqual(inbox.snapshot.engine.runs[job.id]?.tickets,[ticket])
        }
        // The test harness carries the manual task to the print-mode CLI.
        var prompt=try JSONEncoder().encode(task)
        var previous:BoardMessage?
        if work != nil, job.kind == .review || ticket.round > 1 {
            let ids=try XCTUnwrap(job.kind == .review ? task.upstreamMessageIDs : task.repairMessageIDs)
            XCTAssertEqual(ids.count,1)
            let message=try inbox.read(XCTUnwrap(ids.first),credential:identity).0
            XCTAssertEqual(message.kind,job.kind == .review ? .deliver : .check)
            XCTAssertEqual(message.round,job.kind == .review ? ticket.round : ticket.round-1)
            prompt.append(10)
            prompt.append(try JSONEncoder().encode(message))
            previous=message
        }
        input.fileHandleForWriting.write(prompt)
        input.fileHandleForWriting.closeFile()
        let deadline = Date().addingTimeInterval(12)
        var working = false
        while Date() < deadline, child.isRunning {
            let sample = hook.sample(process,inputGeneration:0)
            if sample?.input == .working { working = true }
            if sample?.limit != nil { break }
            Thread.sleep(forTimeInterval:0.01)
        }
        XCTAssertTrue(working)
        if !rateLimited {
            guard !child.isRunning else { return XCTFail("CLI did not finish a loopback turn") }
            XCTAssertEqual(child.terminationStatus,0)
            let answer=String(decoding:output.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
            XCTAssertEqual(answer,response)
            let request=try XCTUnwrap(server.requests.first { $0.path.hasPrefix("/v1/messages") })
            let body=try XCTUnwrap(JSONSerialization.jsonObject(with:request.body) as? [String:Any])
            XCTAssertEqual(body["model"] as? String,config.modelID)
            let messages=try XCTUnwrap(body["messages"] as? [[String:Any]])
            let user=try XCTUnwrap(messages.last { $0["role"] as? String == "user" })
            let text=String(decoding:try JSONSerialization.data(withJSONObject:user),as:UTF8.self)
            XCTAssertTrue(text.contains(expected.prompt))
            for other in job.assignments where other.memberID != actor.id {
                XCTAssertFalse(text.contains(other.prompt))
            }
            XCTAssertTrue(text.contains(ticket.id.uuidString))
            if let previous {
                XCTAssertTrue(text.contains(previous.id.uuidString))
                XCTAssertTrue(text.contains(previous.summary))
                XCTAssertTrue(try inbox.acknowledge(previous.id,credential:identity))
                XCTAssertFalse(try inbox.acknowledge(previous.id,credential:identity))
            }
            XCTAssertFalse(text.contains(identity.token))
            let sample=try XCTUnwrap(hook.sample(process,inputGeneration:0))
            XCTAssertNotNil(sample.completedAt)
            XCTAssertNil(sample.limit)
            XCTAssertNotEqual(sample.input,.idle)
            var delivery=BoardPost(channel:workflow.id,workID:job.id,round:ticket.round,
                                   kind:job.kind == .review ? .check : .deliver,summary:answer)
            if work != nil {
                delivery.audience = .members
                let target=try XCTUnwrap(job.kind == .review ? task.repairTarget : task.deliveryTargets?.first)
                delivery.recipients=target.memberIDs
            }
            if job.kind == .review {
                delivery.result = answer == "missing-api-field" ? .fail : .pass
                let target=try XCTUnwrap(job.reworkTarget)
                let result=try XCTUnwrap(inbox.snapshot.engine.runs[target]?.results.first)
                delivery.evidence=[.init(kind:.message,location:result.messageID.uuidString)]
            }
            delivery.ticketID=ticket.id
            try inbox.post(delivery,credential:identity,at:Date())
            if !reject { XCTAssertEqual(inbox.snapshot.engine.runs[job.id]?.phase,.passed) }
            return
        }
        let limit = try XCTUnwrap(hook.sample(process,inputGeneration:0)?.limit)
        XCTAssertEqual(limit.source,.structured)
        if shared != nil {
            try inbox.rateLimit(member:actor.id,event:limit)
            return
        }
        var graph = CollaborationGraph()
        let member = CollaborationGraph.Member(name:"Local Claude",binding:.init(tabID:UUID(),paneID:UUID()))
        let backup = CollaborationGraph.Member(name:"Fixture backup",binding:.init(tabID:UUID(),paneID:UUID()))
        graph.members = [member,backup]
        var work = CollaborationGraph.Work(name:"Quota handoff")
        work.assignments = graph.members.map { .init(memberID:$0.id) }
        work.concurrency = 1
        graph.works = [work]
        let board = try CollaborationBoard(directory:home.appendingPathComponent("board"),initialGraph:graph)
        defer { board.close() }
        // Replay the observed event against a prepared board. No CLI idle
        // assertion or prompt delivery is inferred from the headless process.
        func ready(_ id:UUID,_ identity:UUID) throws {
            let credential = try board.register(member:id,process:identity)
            var state = AgentAvailability()
            state.processIdentity = identity
            state.connected = true
            state.agentVerified = true
            state.input = .idle
            try board.updateAvailability(member:id,state,at:limit.at)
            try board.hello(credential)
        }
        try ready(member.id,process.identity)
        let original = try XCTUnwrap(try board.claim(at:limit.at).first)
        XCTAssertEqual(original.memberID,member.id)
        try ready(backup.id,UUID())
        try board.rateLimit(member:member.id,event:limit)
        let takeover = try XCTUnwrap(try board.claim(at:limit.at).first)
        XCTAssertEqual(takeover.memberID,backup.id)
        XCTAssertEqual(takeover.workID,original.workID)
        XCTAssertEqual(takeover.round,original.round)
        let cooldown = try XCTUnwrap(board.snapshot.availability[member.id]?.cooldown)
        XCTAssertTrue(cooldown.estimated)
        XCTAssertTrue(cooldown.active(at:limit.at))
        try board.rateLimit(member:member.id,event:limit)
        XCTAssertEqual(board.snapshot.availability[member.id]?.cooldown,cooldown)
        XCTAssertEqual(board.snapshot.engine.runs[work.id]?.tickets,[takeover])
    }
}
