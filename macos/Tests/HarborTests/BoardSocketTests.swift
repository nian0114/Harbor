import Foundation
import Darwin
import XCTest
import HarborNetworkTestSupport
@testable import HarborKit

final class BoardSocketTests:XCTestCase {
    func testCodexQuotaAndTransportErrorsDoNotTransferTheTicket() throws {
        guard let app=ProcessInfo.processInfo.environment["HARBOR_TEST_EXECUTABLE"],
              let path=ProcessInfo.processInfo.environment["HARBOR_TEST_CODEX_PATH"] else {
            throw XCTSkip("Set HARBOR_TEST_EXECUTABLE and HARBOR_TEST_CODEX_PATH")
        }
        try assertBatchLimits(app:app,path:path,tool:.codex)
    }
    func testCodeBuddyQuotaAndTransportErrorsDoNotTransferTheTicket() throws {
        guard let app=ProcessInfo.processInfo.environment["HARBOR_TEST_EXECUTABLE"],
              let path=ProcessInfo.processInfo.environment["HARBOR_TEST_CODEBUDDY_PATH"] else {
            throw XCTSkip("Set HARBOR_TEST_EXECUTABLE and HARBOR_TEST_CODEBUDDY_PATH")
        }
        try assertBatchLimits(app:app,path:path,tool:.codebuddy)
    }
    func testCodexHandoffToOpenCode() throws { try mixedHandoff(.codex) }
    func testCodeBuddyHandoffToOpenCode() throws { try mixedHandoff(.codebuddy) }

    private func mixedHandoff(_ tool:CollaborationGraph.Tool) throws {
        let env=ProcessInfo.processInfo.environment
        guard let app=env["HARBOR_TEST_EXECUTABLE"],let backup=env["HARBOR_TEST_OPENCODE_PATH"],
              let path=env["HARBOR_TEST_"+tool.rawValue.uppercased()+"_PATH"] else {
            throw XCTSkip("Set CLI test paths and HARBOR_TEST_EXECUTABLE")
        }
        try assertBatchLimits(app:app,path:path,tool:tool,openCode:backup)
    }
    private func assertBatchLimits(app:String,path:String,tool:CollaborationGraph.Tool,openCode:String?=nil) throws {
        let h=try Harness(tool:tool,backup:openCode == nil ? .codex : .opencode)
        defer { h.stop() }
        var graph=h.graph
        graph.works[0].concurrency=1
        try h.board.updateGraph(graph)
        for credential in h.credentials {
            var state=AgentAvailability()
            state.connected=true
            state.processIdentity=credential.processIdentity
            try h.board.updateAvailability(member:credential.memberID,state,at:Date())
            try h.board.hello(credential)
        }
        let owner=h.credentials[0],backup=h.credentials[1]
        func claim(_ c:CollaborationBoard.Credential) throws -> CollaborationEngine.Ticket {
            let offer=try XCTUnwrap(h.board.manualOffer(member:c.memberID,process:c.processIdentity,at:Date()))
            return try h.board.confirmManual(offer,at:Date())
        }
        let ticket=try claim(owner)
        XCTAssertNotEqual(invoke([tool.rawValue+"Limit",ticket.id.uuidString],h:h,member:1).0,0)
        let script=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("remote/harbor_batch.py")
        for (status,code) in [(401,"invalid_api_key"),(503,"server_error"),(429,"unspecified"),(429,"insufficient_quota"),(429,"rate_limit_exceeded")] {
            if openCode != nil && code != "rate_limit_exceeded" { continue }
            if tool == .codex && code == "unspecified" { continue }
            let server=try LoopbackHTTPServer { _ in
                .init(status:status,json:"{\"error\":{\"message\":\"\(code)\",\"type\":\"\(code)\",\"code\":\"\(code)\"}}",headers:["Retry-After":"1"])
            }
            defer { server.stop() }
            let child=Process()
            child.currentDirectoryURL=h.root
            child.environment=["PATH":path,"HOME":h.root.path,"CODEX_HOME":h.root.path]
            child.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
            let base=["-I",script.path,tool.rawValue,ticket.workID.uuidString,ticket.id.uuidString,app,"board",
                             "--socket",h.path,"--credential",h.files[0].path,"--"]
            if tool == .codebuddy {
                child.environment?["CODEBUDDY_API_KEY"]="local-fixture"
                child.environment?["CODEBUDDY_BASE_URL"]=server.baseURL
                child.environment?["CODEBUDDY_DISABLE_NONESSENTIAL_TRAFFIC"]="1"
                child.environment?["HTTP_PROXY"]="http://127.0.0.1:1"
                child.environment?["HTTPS_PROXY"]="http://127.0.0.1:1"
                child.environment?["NO_PROXY"]="127.0.0.1"
                child.arguments=base+["Say ok"]
            } else {
                child.arguments=base+["--skip-git-repo-check",
                             "-c","model_provider=\"fixture\"","-c",
                             "model_providers.fixture={name=\"fixture\",base_url=\"\(server.baseURL)/v1\",wire_api=\"responses\",request_max_retries=0,stream_max_retries=0}",
                             "-m","gpt-5","Say ok"]
            }
            child.standardInput=FileHandle.nullDevice
            child.standardOutput=FileHandle.nullDevice
            try child.run()
            child.waitUntilExit()
            XCTAssertEqual(child.terminationStatus,tool == .codebuddy ? 0 : 1)
            XCTAssertFalse(server.requests.isEmpty,code)
            let state=try XCTUnwrap(h.board.snapshot.availability[owner.memberID])
            XCTAssertEqual(state.cooldown.active(at:Date()),code=="rate_limit_exceeded",code)
            if code != "rate_limit_exceeded" {
                XCTAssertEqual(h.board.snapshot.engine.runs[ticket.workID]?.tickets,[ticket])
            }
        }
        let cooldown=try XCTUnwrap(h.board.snapshot.availability[owner.memberID]?.cooldown)
        XCTAssertTrue(cooldown.estimated)
        XCTAssertNotEqual(invoke([tool.rawValue+"Limit",ticket.id.uuidString],h:h).0,0)
        XCTAssertEqual(h.board.snapshot.availability[owner.memberID]?.cooldown,cooldown)
        let next=try claim(backup)
        XCTAssertEqual(next.round,ticket.round)
        XCTAssertEqual(next.workID,ticket.workID)
        if let openCode {
            XCTAssertNotEqual(next.id,ticket.id)
            try finishWithOpenCode(h,app:app,path:openCode,script:script,ticket:next)
        }
    }
    private func finishWithOpenCode(_ h:Harness,app:String,path:String,script:URL,
                                    ticket:CollaborationEngine.Ticket) throws {
        let id=UUID()
        let board="./board"
        let program="""
        #!/bin/sh
        exec "$TEST_APP" board --socket "$TEST_SOCKET" --credential "$TEST_FILE" "$@"
        """
        let helper=h.root.appendingPathComponent("board")
        try program.write(to:helper,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:helper.path)
        let server=try LoopbackHTTPServer { request in
            guard let body=try? JSONSerialization.jsonObject(with:request.body) as? [String:Any],
                  let messages=body["messages"] as? [[String:Any]] else { return .init(status:400) }
            let tools=messages.filter { $0["role"] as? String == "tool" }
            let commands=[
                "\(board) task \(ticket.workID)",
                "printf '%s\\n' 'def double(n):' '    return n * 2' > arithmetic.py && python3 -c 'from arithmetic import double; assert double(-7) == -14; print(\"TEST_OK\")'",
                "\(board) post --id \(id) --work \(ticket.workID) --round \(ticket.round) --kind deliver --ticket \(ticket.id) --summary 'double verified' --to work"
            ]
            let step=tools.count
            let output=tools.last?["content"] as? String ?? ""
            let ready=step == 0 || (step == 1 && output.lowercased().contains(ticket.id.uuidString.lowercased())) ||
                (step == 2 && output.contains("TEST_OK"))
            let call=body["tools"] != nil && ready && step < commands.count
            var delta:[String:Any]=["role":"assistant","content":"Done"]
            if call {
                let input=["command":commands[step],"description":"Check the assigned work"]
                guard let data=try? JSONEncoder().encode(input) else { return .init(status:500) }
                let function=["name":"bash","arguments":String(decoding:data,as:UTF8.self)]
                let invocation:[String:Any]=["index":0,"id":"call_\(step)","type":"function","function":function]
                delta=["role":"assistant","tool_calls":[invocation]]
            }
            var stream=""
            for final in [false,true] {
                var choice:[String:Any]=["index":0,"delta":final ? [:] : delta]
                if final { choice["finish_reason"]=call ? "tool_calls" : "stop" }
                let chunk:[String:Any]=["object":"chat.completion.chunk","id":"fixture","created":1234567890,"model":"model","choices":[choice]]
                guard let data=try? JSONSerialization.data(withJSONObject:chunk) else { return .init(status:500) }
                stream+="data: "+String(decoding:data,as:UTF8.self)+"\n\n"
            }
            return .init(headers:["Content-Type":"text/event-stream"],body:Data((stream+"data: [DONE]\n\n").utf8))
        }
        defer { server.stop() }
        let config="""
        {"enabled_providers":["fixture"],"provider":{"fixture":{"npm":"@ai-sdk/openai-compatible","name":"Fixture","options":{"baseURL":"\(server.baseURL)/v1","apiKey":"local-fixture"},"models":{"model":{"name":"model"}}}}}
        """
        let child=Process()
        child.currentDirectoryURL=h.root
        child.environment=["HOME":h.root.path,"PATH":path,"TEST_APP":app,"TEST_SOCKET":h.path,"TEST_FILE":h.files[1].path,
                           "OPENCODE_DISABLE_MODELS_FETCH":"true","OPENCODE_DISABLE_AUTOUPDATE":"true","OPENCODE_CONFIG_CONTENT":config]
        child.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        child.arguments=["-I",script.path,"opencode",ticket.workID.uuidString,ticket.id.uuidString,board,
                         "--","--model","fixture/model","Read the ticket, implement double, verify and deliver."]
        child.standardInput=FileHandle.nullDevice
        child.standardOutput=FileHandle.nullDevice
        try child.run()
        child.waitUntilExit()
        XCTAssertEqual(child.terminationStatus,0)
        XCTAssertEqual(try String(contentsOf:h.root.appendingPathComponent("arithmetic.py"),encoding:.utf8),
                       "def double(n):\n    return n * 2\n")
        let message=try XCTUnwrap(h.board.snapshot.messages.first)
        XCTAssertEqual(message.id,id)
        XCTAssertEqual(message.sender,h.credentials[1].memberID)
        XCTAssertEqual(message.round,ticket.round)
        XCTAssertFalse(message.stale)
        XCTAssertEqual(h.board.snapshot.engine.runs[ticket.workID]?.phase,.passed)
        try h.board.acknowledge(id,credential:h.credentials[0])
        XCTAssertEqual(h.board.snapshot.messages.first?.deliveries[h.credentials[0].memberID],.acknowledged)
    }
    func testSSHCloseInterruptsPartialGreeting() throws {
        let h=try Harness()
        defer { h.stop() }
        var pair=[Int32](repeating:-1,count:2)
        guard socketpair(AF_UNIX,SOCK_STREAM,0,&pair)==0 else { return XCTFail("socketpair") }
        defer { Darwin.close(pair[1]) }
        let member=h.graph.members[0]
        let link=SSHBoardLink(fd:pair[0],board:h.board,member:member.id,
            binding:try XCTUnwrap(member.binding),sessionID:UUID(),endpoint:"test",tool:member.tool)
        defer { link.close() }
        var header=UInt32(128).bigEndian
        XCTAssertEqual(Darwin.write(pair[1],&header,4),4)
        var reader=pollfd(fd:pair[0],events:Int16(POLLIN),revents:0)
        let deadline=Date(timeIntervalSinceNow:1)
        repeat {
            usleep(1000)
        } while poll(&reader,1,0)>0 && Date()<deadline
        XCTAssertEqual(poll(&reader,1,0),0)
        link.close()
        var poller=pollfd(fd:pair[1],events:Int16(POLLIN),revents:0)
        XCTAssertEqual(poll(&poller,1,500),1)
        XCTAssertEqual(link.state,.closed)
    }

    private final class Harness {
        let root:URL,graph:CollaborationGraph,board:CollaborationBoard,rpc:BoardRPC,socket = BoardSocket()
        let credentials:[CollaborationBoard.Credential],files:[URL],path:String
        init(tool:CollaborationGraph.Tool = .codex,backup:CollaborationGraph.Tool = .codex) throws {
            let runtimeRoot = URL(fileURLWithPath:"/tmp/hbbs-"+String(UUID().uuidString.prefix(12))); root = runtimeRoot
            try FileManager.default.createDirectory(at:runtimeRoot,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            var design = CollaborationGraph()
            design.members = (0..<2).map { .init(name:"Member \($0)",binding:.init(tabID:UUID(),paneID:UUID())) }
            design.members[0].tool=tool
            design.members[1].tool=backup
            var work = CollaborationGraph.Work(name:"Implementation")
            work.assignments = design.members.map { .init(memberID:$0.id,prompt:"Role \($0.name)") }; design.works = [work]; graph = design
            let owner = try CollaborationBoard(directory:runtimeRoot.appendingPathComponent("state"),initialGraph:design); board = owner
            let issued = try design.members.map { try owner.register(member:$0.id,process:UUID()) }; credentials = issued
            let credentialFiles = issued.map { runtimeRoot.appendingPathComponent($0.memberID.uuidString+".json") }; files = credentialFiles
            for (credential,file) in zip(issued,credentialFiles) { try BoardCommand.writeCredential(credential,to:file) }
            let protocolHandler = BoardRPC(board:owner); rpc = protocolHandler; path = runtimeRoot.appendingPathComponent("b.sock").path
            try socket.start(path:path) { _,bytes in protocolHandler.handle(bytes) }
        }
        func stop() { socket.stop(); board.close(); try? FileManager.default.removeItem(at:root) }
        deinit { stop() }
    }
    private func invoke(_ args:[String],h:Harness,member:Int = 0) -> (Int32,Data,Data) {
        var output = Data(),error = Data()
        let code = BoardCommand.run(arguments:args,environment:["HARBOR_BOARD_SOCKET":h.path,"HARBOR_BOARD_CREDENTIAL":h.files[member].path],output:{ output.append($0) },errorOutput:{ error.append($0) })
        return (code,output,error)
    }
    private func reply(_ bytes:Data) throws -> BoardRPCReply {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(BoardRPCReply.self,from:bytes)
    }
    func testPrivateSocketAuthenticatesPeerAndRejectsMalformedFramesWithoutLosingListener() throws {
        let h = try Harness(); defer { h.stop() }
        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath:h.path)[.posixPermissions] as? NSNumber)
        XCTAssertEqual(mode.intValue & 0o777,0o600)
        let invalid = try BoardSocket.request(path:h.path,payload:Data("{".utf8))
        XCTAssertFalse(try reply(invalid).ok)
        XCTAssertThrowsError(try BoardSocket.request(path:h.path,payload:Data(repeating:32,count:BoardSocket.maximumBytes+1)))
        let valid = invoke(["hello"],h:h); XCTAssertEqual(valid.0,0); XCTAssertTrue(try reply(valid.1).ok)
        let second = BoardSocket()
        XCTAssertThrowsError(try second.start(path:h.path) { _,_ in Data() })
        XCTAssertEqual(invoke(["status"],h:h).0,0,"A failed second bind must not unlink the live socket")
        let peerSocket = BoardSocket(),peerPath = h.root.appendingPathComponent("peer.sock").path
        defer { peerSocket.stop() }
        try peerSocket.start(path:peerPath) { pid,_ in Data(String(pid).utf8) }
        let pid = try BoardSocket.request(path:peerPath,payload:Data("peer".utf8))
        XCTAssertEqual(String(data:pid,encoding:.utf8),String(getpid()))
    }
    func testCLIPostDetailReadAckAndPaginationUseRealSocketAndNeverPrintCapability() throws {
        let h = try Harness(); defer { h.stop() }
        let file = h.root.appendingPathComponent("context.md"),detail = String(repeating:"# Context\nprivate project text\n",count:3000)
        try Data(detail.utf8).write(to:file)
        var ids:[UUID] = []
        for i in 0..<11 {
            var args = ["post","--work",h.graph.works[0].id.uuidString,"--round","1","--kind","propose","--summary","Proposal \(i)"]
            if i == 0 { args += ["--detail-file",file.path] }
            let result = invoke(args,h:h); XCTAssertEqual(result.0,0,String(decoding:result.2,as:UTF8.self))
            ids.append(try XCTUnwrap(try reply(result.1).message?.id))
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with:result.1) as? [String:Any]),message = try XCTUnwrap(object["message"] as? [String:Any])
            XCTAssertEqual(try XCTUnwrap(message["createdAt"] as? Double),Date().timeIntervalSince1970,accuracy:5)
            XCTAssertFalse(String(decoding:result.1,as:UTF8.self).contains(h.credentials[0].token))
        }
        let listed = try reply(invoke(["list"],h:h,member:1).1)
        XCTAssertEqual(listed.messages?.count,10)
        let after = try reply(invoke(["list","--after",ids[9].uuidString],h:h,member:1).1)
        XCTAssertEqual(after.messages?.map(\.id),[ids[10]])
        let read = try reply(invoke(["read",ids[0].uuidString],h:h,member:1).1)
        XCTAssertEqual(read.detail,detail)
        XCTAssertEqual(invoke(["ack",ids[0].uuidString],h:h,member:1).0,0)
        XCTAssertEqual(h.board.snapshot.messages[0].deliveries[h.credentials[1].memberID],.acknowledged)
        let task = try reply(invoke(["task",h.graph.works[0].id.uuidString],h:h).1)
        XCTAssertEqual(task.task?.work.assignments.count,1)
        XCTAssertEqual(task.task?.assignment.memberID,h.credentials[0].memberID)
    }
    func testCLIRejectsUnsafePrivateFilesAndInvalidSchemaBeforePublishing() throws {
        let h = try Harness(); defer { h.stop() }
        let work = h.graph.works[0].id.uuidString
        let invalid = invoke(["post","--work",work,"--round","1","--kind","reject","--summary","No evidence"],h:h)
        XCTAssertNotEqual(invalid.0,0); XCTAssertTrue(h.board.snapshot.messages.isEmpty)
        let unknown = invoke(["status","--shell","anything"],h:h); XCTAssertNotEqual(unknown.0,0)
        try FileManager.default.setAttributes([.posixPermissions:0o644],ofItemAtPath:h.files[0].path)
        XCTAssertNotEqual(invoke(["hello"],h:h).0,0)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:h.files[0].path)
        let link = h.root.appendingPathComponent("credential-link")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:h.files[0])
        XCTAssertNotEqual(invoke(["hello","--credential",link.path],h:h).0,0)
        let fake = CollaborationBoard.Credential(channel:h.credentials[0].channel,memberID:h.credentials[0].memberID,processIdentity:h.credentials[0].processIdentity,token:"forged-capability")
        var request = BoardRPCRequest(operation:.status,credential:fake)
        let denied = try reply(BoardSocket.request(path:h.path,payload:JSONEncoder().encode(request)))
        XCTAssertEqual(denied.error,"unauthorized")
        request.version = 99
        XCTAssertEqual(try reply(BoardSocket.request(path:h.path,payload:JSONEncoder().encode(request))).error,"invalid_message")
        XCTAssertFalse(String(decoding:invalid.2,as:UTF8.self).contains(h.credentials[0].token))
    }
    func testActualExecutableBoardEntryExitsWithoutOpeningAppOrVault() throws {
        let h = try Harness(); defer { h.stop() }
        let executable = Bundle(for:Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Harbor")
        guard FileManager.default.isExecutableFile(atPath:executable.path) else { throw XCTSkip("Harbor executable was not built") }
        var environment = ProcessInfo.processInfo.environment
        let absentData = h.root.appendingPathComponent("must-not-create-vault")
        environment["HARBOR_DATA_DIR"] = absentData.path; environment["HARBOR_AGENT_ASKPASS"] = "1"
        func child(_ arguments:[String],member:Int = 0) throws -> BoardRPCReply {
            let process = Process(),output = Pipe(),error = Pipe()
            process.executableURL = executable; process.arguments = ["board","--socket",h.path,"--credential",h.files[member].path]+arguments
            process.environment = environment; process.standardOutput = output; process.standardError = error
            try process.run()
            let bytes = output.fileHandleForReading.readDataToEndOfFile(),errors = error.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit(); XCTAssertEqual(process.terminationStatus,0,String(decoding:errors,as:UTF8.self))
            return try reply(bytes)
        }
        XCTAssertTrue(try child(["hello"]).ok)
        let detail = "# Actual subprocess context\n"+String(repeating:"Independent CLI readback.\n",count:4000),file = h.root.appendingPathComponent("child-detail.md")
        try Data(detail.utf8).write(to:file)
        let sent = try child(["post","--work",h.graph.works[0].id.uuidString,"--round","1","--kind","propose","--summary","Actual child post","--detail-file",file.path])
        let id = try XCTUnwrap(sent.message?.id)
        XCTAssertEqual(try child(["read",id.uuidString],member:1).detail,detail)
        XCTAssertTrue(try child(["ack",id.uuidString],member:1).ok)
        XCTAssertEqual(h.board.snapshot.messages[0].deliveries[h.credentials[1].memberID],.acknowledged)
        XCTAssertFalse(FileManager.default.fileExists(atPath:absentData.path))
        XCTAssertTrue(h.board.snapshot.availability[h.credentials[0].memberID]?.contractAcknowledged == true)
    }
}
