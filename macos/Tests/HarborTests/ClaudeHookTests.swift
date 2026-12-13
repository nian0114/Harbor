import XCTest
import HarborNetworkTestSupport
@testable import HarborKit

final class ClaudeHookTests: XCTestCase {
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
        send(.unknown)
        send(.idle)
        XCTAssertEqual(sample(),.idle)
        XCTAssertEqual(sample(1),.unknown)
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

    func testLocalClaudeStartup() throws {
        let env = ProcessInfo.processInfo.environment
        guard let executable = env["HARBOR_TEST_CLAUDE"], let harbor = env["HARBOR_TEST_EXECUTABLE"] else {
            throw XCTSkip("Set HARBOR_TEST_CLAUDE and HARBOR_TEST_EXECUTABLE to test the installed CLI")
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:home,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:home) }
        let hook = try ClaudeHook()
        let server = try LoopbackHTTPServer { _ in
            .init(status:429,json:#"{"type":"error","error":{"type":"rate_limit_error","message":"Rate limit exceeded"}}"#,
                  headers:["x-should-retry":"false"])
        }
        defer { server.stop() }
        let plan = AgentLaunchPlan(arguments:[executable,"-p","--setting-sources","","--no-session-persistence","hello"],
                                   environment:["HOME":home.path,"CLAUDE_CONFIG_DIR":home.path,
                                                "PATH":"/usr/bin:/bin","ANTHROPIC_BASE_URL":server.baseURL,
                                                "ANTHROPIC_API_KEY":"local-fixture","CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1"],
                                   directory:home.path)
        let configured = try hook.configure(plan,executable:harbor)
        let child = Process()
        child.executableURL = URL(fileURLWithPath:executable)
        child.currentDirectoryURL = home
        child.arguments = Array(configured.arguments.dropFirst())
        child.environment = configured.environment
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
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
        let deadline = Date().addingTimeInterval(12)
        var working = false
        while Date() < deadline, child.isRunning {
            let sample = hook.sample(process,inputGeneration:0)
            if sample?.input == .working { working = true }
            if sample?.limit != nil { break }
            Thread.sleep(forTimeInterval:0.01)
        }
        XCTAssertTrue(working)
        let limit = try XCTUnwrap(hook.sample(process,inputGeneration:0)?.limit)
        XCTAssertEqual(limit.source,.structured)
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
