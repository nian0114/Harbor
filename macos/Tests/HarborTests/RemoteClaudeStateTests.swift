import Foundation
import XCTest
@testable import HarborKit

final class RemoteClaudeStateTests:XCTestCase {
    private let now = Date(timeIntervalSince1970:1_800_000_000)

    private func event(_ kind:RemoteAgentStateEvent.Kind,session:String = String(repeating:"a",count:64),
                       pid:Int64 = 4242,start:String = "Tue Dec 15 11:00:00 2026",
                       name:String = "claude") -> RemoteAgentStateEvent {
        .init(session:session,kind:kind,pid:pid,start:start,name:name)
    }

    private func fixture(remoteTool:CollaborationGraph.Tool = .claude) throws
        -> (CollaborationGraph,CollaborationBoard,CollaborationBoard.Credential) {
        var graph = CollaborationGraph()
        let remoteBinding = CollaborationGraph.Binding(tabID:UUID(),paneID:UUID(),hostID:"remote-host")
        let remote = CollaborationGraph.Member(name:"Remote",tool:remoteTool,binding:remoteBinding)
        let local = CollaborationGraph.Member(name:"Local",tool:.claude,binding:.init(tabID:UUID(),paneID:UUID()))
        graph.members = [remote,local]
        var work = CollaborationGraph.Work(name:"Implementation")
        work.assignments = graph.members.map { .init(memberID:$0.id) }
        graph.works = [work]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at:directory) }
        let board = try CollaborationBoard(directory:directory,initialGraph:graph)
        addTeardownBlock { board.close() }
        let localProcess = UUID()
        let localCredential = try board.register(member:local.id,process:localProcess)
        var state = AgentAvailability()
        state.connected = true; state.agentVerified = true; state.processIdentity = localProcess; state.input = .idle
        try board.updateAvailability(member:local.id,state,at:now)
        try board.hello(localCredential)
        return (graph,board,localCredential)
    }

    private func call(_ channel:SSHBoardChannel,_ operation:BoardRPCRequest.Operation,
                      state:RemoteAgentStateEvent? = nil,credential:CollaborationBoard.Credential) throws -> BoardRPCReply {
        var request = BoardRPCRequest(operation:operation,credential:credential)
        request.state = state
        let bytes = channel.handle(try JSONEncoder().encode(request))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(BoardRPCReply.self,from:bytes)
    }

    func testRemoteStateRequiresHelloRemoteClaudeBindingAndMinimalFields() throws {
        var (graph,board,local) = try fixture()
        let member = graph.members[0].id
        let binding = try XCTUnwrap(graph.members[0].binding)
        let channel = try SSHBoardChannel(board:board,member:member,binding:binding,process:UUID())
        defer { try? channel.close() }
        XCTAssertEqual(try call(channel,.state,state:event(.start),credential:local).error,"unauthorized")
        XCTAssertTrue(try call(channel,.hello,credential:local).ok)
        XCTAssertEqual(try call(channel,.state,state:event(.start,name:"python3"),credential:local).error,"invalid_message")
        XCTAssertEqual(try call(channel,.state,state:event(.start,session:"short"),credential:local).error,"invalid_message")
        XCTAssertEqual(try call(channel,.state,state:event(.start,session:String(repeating:"A",count:64)),credential:local).error,"invalid_message")
        XCTAssertEqual(try call(channel,.state,state:event(.start,pid:0),credential:local).error,"invalid_message")
        XCTAssertEqual(try call(channel,.state,state:event(.start,start:""),credential:local).error,"invalid_message")
        XCTAssertEqual(try call(channel,.state,state:event(.start,name:"claude\n"),credential:local).error,"invalid_message")
        XCTAssertEqual(try call(channel,.state,state:event(.start,name:"../claude"),credential:local).error,"invalid_message")
        XCTAssertEqual(try call(channel,.state,state:nil,credential:local).error,"invalid_message")
        XCTAssertTrue(try call(channel,.state,state:event(.start),credential:local).ok)
        // The local capability is never accepted as a remote state sender.
        XCTAssertThrowsError(try board.remoteState(event(.working),credential:local,at:now))
        // Unbound RPC cannot submit state at all.
        var raw = BoardRPCRequest(operation:.state,credential:local)
        raw.state = event(.working)
        let reply = try JSONDecoder().decode(BoardRPCReply.self,from:BoardRPC(board:board).handle(try JSONEncoder().encode(raw)))
        XCTAssertEqual(reply.error,"unauthorized")
        // A non-Claude remote member is rejected even with a valid SSH channel.
        var other = graph
        other.members[0].tool = .codex
        try board.updateGraph(other)
        let codexChannel = try SSHBoardChannel(board:board,member:member,binding:binding,process:UUID())
        defer { try? codexChannel.close() }
        XCTAssertTrue(try call(codexChannel,.hello,credential:local).ok)
        XCTAssertEqual(try call(codexChannel,.state,state:event(.start),credential:local).error,"unauthorized")
    }

    func testRemoteLifecycleTransitionsRejectOutOfOrderAndLateEvents() throws {
        let (graph,board,local) = try fixture()
        let member = graph.members[0].id
        let binding = try XCTUnwrap(graph.members[0].binding)
        let channel = try SSHBoardChannel(board:board,member:member,binding:binding,process:UUID())
        defer { try? channel.close() }
        XCTAssertTrue(try call(channel,.hello,credential:local).ok)
        func send(_ event:RemoteAgentStateEvent) throws -> BoardRPCReply {
            try call(channel,.state,state:event,credential:local)
        }
        func status() throws -> AgentAvailability {
            try XCTUnwrap(board.snapshot.availability[member])
        }
        // A new instance must begin with SessionStart.
        XCTAssertEqual(try send(event(.working)).error,"unauthorized")
        XCTAssertNil(try status().remoteAgent)
        XCTAssertTrue(try send(event(.start)).ok)
        var state = try status()
        XCTAssertNotNil(state.remoteAgent)
        XCTAssertEqual(state.remoteAgent?.session,String(repeating:"a",count:64))
        XCTAssertEqual(state.remoteAgent?.pid,4242)
        XCTAssertEqual(state.remoteAgent?.start,"Tue Dec 15 11:00:00 2026")
        XCTAssertTrue(state.agentVerified)
        XCTAssertTrue(state.connected)
        XCTAssertTrue(state.contractAcknowledged)
        XCTAssertEqual(state.input,.unknown)
        let instance = try XCTUnwrap(state.remoteAgent)
        // Duplicate start and idle from unknown only.
        XCTAssertTrue(try send(event(.idle)).ok)
        XCTAssertEqual(try status().input,.idle)
        XCTAssertTrue(try send(event(.idle)).ok)
        XCTAssertEqual(try status().input,.idle)
        XCTAssertTrue(try send(event(.start)).ok)
        XCTAssertEqual(try status().input,.unknown)
        XCTAssertTrue(try send(event(.working)).ok)
        XCTAssertEqual(try status().input,.working)
        XCTAssertTrue(try send(event(.toolActivity)).ok)
        XCTAssertEqual(try status().input,.working)
        XCTAssertTrue(try send(event(.permission)).ok)
        XCTAssertEqual(try status().input,.permission)
        // idle_prompt after a permission prompt must not claim input safety.
        XCTAssertTrue(try send(event(.idle)).ok)
        XCTAssertEqual(try status().input,.permission)
        XCTAssertTrue(try send(event(.unknown)).ok)
        XCTAssertEqual(try status().input,.unknown)
        XCTAssertTrue(try send(event(.idle)).ok)
        XCTAssertEqual(try status().input,.idle)
        XCTAssertTrue(try send(event(.notification)).ok)
        XCTAssertEqual(try status().input,.unknown)
        XCTAssertTrue(try send(event(.idle)).ok)
        XCTAssertEqual(try status().input,.idle)
        XCTAssertTrue(try send(event(.working)).ok)
        XCTAssertTrue(try send(event(.completed)).ok)
        XCTAssertEqual(try status().input,.unknown)
        XCTAssertEqual(try status().remoteAgent,instance)
        XCTAssertTrue(try send(event(.ended)).ok)
        XCTAssertEqual(try status().input,.ended)
        XCTAssertTrue(try send(event(.working)).ok)
        XCTAssertTrue(try send(event(.permission)).ok)
        XCTAssertTrue(try send(event(.ended)).ok)
        XCTAssertEqual(try status().input,.ended)
        XCTAssertEqual(try status().remoteAgent,instance)
    }

    func testRateLimitCooldownIsDeduplicatedPerInstanceAndRecovers() throws {
        var (graph,board,local) = try fixture()
        graph.members[0].launch.estimatedCooldownSeconds = 120
        try board.updateGraph(graph)
        let member = graph.members[0].id
        let binding = try XCTUnwrap(graph.members[0].binding)
        let credential = try board.registerSSH(member:member,binding:binding,process:UUID())
        try board.hello(credential)
        func send(_ event:RemoteAgentStateEvent,at date:Date) throws -> Bool {
            try board.remoteState(event,credential:credential,at:date)
        }
        XCTAssertTrue(try send(event(.start),at:now))
        XCTAssertTrue(try send(event(.working),at:now))
        let limitAt = now.addingTimeInterval(10)
        XCTAssertTrue(try send(event(.rateLimit),at:limitAt))
        var state = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertTrue(state.cooldown.active(at:limitAt.addingTimeInterval(1)))
        XCTAssertEqual(state.cooldown.source,.structured)
        XCTAssertEqual(state.input,.unknown)
        let deadline = try XCTUnwrap(state.cooldown.availableAt)
        XCTAssertEqual(deadline.timeIntervalSince1970,limitAt.addingTimeInterval(120).timeIntervalSince1970,accuracy:0.001)
        // A repeated 429 for the same CLI instance neither extends nor duplicates cooldown.
        XCTAssertFalse(try send(event(.rateLimit),at:limitAt.addingTimeInterval(5)))
        state = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.cooldown.availableAt,deadline)
        // Late duplicate rate limit after exit does not revive the process.
        XCTAssertTrue(try send(event(.ended),at:limitAt.addingTimeInterval(6)))
        XCTAssertFalse(try send(event(.rateLimit),at:limitAt.addingTimeInterval(7)))
        state = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.input,.ended)
        XCTAssertFalse(try send(event(.working),at:deadline.addingTimeInterval(1)))
        // A new instance clears the per-instance limit and can report work again.
        XCTAssertTrue(try send(event(.start,pid:4243,start:"Tue Dec 15 11:05:00 2026"),at:deadline.addingTimeInterval(2)))
        state = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.input,.unknown)
        XCTAssertEqual(state.remoteAgent?.pid,4243)
        let replacement = event(.working,pid:4243,start:"Tue Dec 15 11:05:00 2026")
        XCTAssertTrue(try send(replacement,at:deadline.addingTimeInterval(3)))
        XCTAssertTrue(try send(event(.completed,pid:4243,start:"Tue Dec 15 11:05:00 2026"),at:deadline.addingTimeInterval(4)))
        let recovered = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(recovered.input,.unknown)
        XCTAssertEqual(recovered.cooldown.backoffLevel,0)
    }

    func testReplacementInstanceRetiresOldIdentityAndInvalidatesOldTicket() throws {
        var (graph,board,local) = try fixture()
        graph.members[0].launch.estimatedCooldownSeconds = 60
        try board.updateGraph(graph)
        let member = graph.members[0].id
        let binding = try XCTUnwrap(graph.members[0].binding)
        let process = UUID()
        let credential = try board.registerSSH(member:member,binding:binding,process:process)
        try board.hello(credential)
        XCTAssertTrue(try board.remoteState(event(.start),credential:credential,at:now))
        let first = try XCTUnwrap(board.snapshot.availability[member]?.remoteAgent)
        // Owner-confirmed manual assignment is allowed once state is unknown/idle.
        let offer = try XCTUnwrap(board.manualOffer(member:member,process:process,at:now))
        let ticket = try board.confirmManual(offer,at:now)
        XCTAssertTrue(ticket.ownerConfirmed == true)
        XCTAssertTrue(board.snapshot.engine.runs.values.contains { $0.tickets.contains { $0.id == ticket.id } })
        // Same executable name but a different process start is a distinct instance.
        XCTAssertTrue(try board.remoteState(event(.start,pid:4243,start:"Tue Dec 15 11:05:00 2026"),credential:credential,at:now))
        let second = try XCTUnwrap(board.snapshot.availability[member]?.remoteAgent)
        XCTAssertNotEqual(first.id,second.id)
        XCTAssertEqual(second.pid,4243)
        XCTAssertFalse(board.snapshot.engine.runs.values.contains { $0.tickets.contains { $0.id == ticket.id } })
        // Late events from the retired instance are rejected.
        XCTAssertThrowsError(try board.remoteState(event(.working),credential:credential,at:now))
        XCTAssertThrowsError(try board.remoteState(event(.ended),credential:credential,at:now))
        // A replacement that does not announce SessionStart is rejected.
        XCTAssertThrowsError(try board.remoteState(event(.working,pid:4244),credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteAgent?.id,second.id)
        XCTAssertEqual(local.memberID,graph.members[1].id)
    }

    func testRemoteAutomaticDispatchStaysDisabledWhileManualConfirmationWorks() throws {
        var (graph,board,local) = try fixture()
        let member = graph.members[0].id
        graph.works[0].assignments = [.init(memberID:member)]
        try board.updateGraph(graph)
        let binding = try XCTUnwrap(graph.members[0].binding)
        let process = UUID()
        let credential = try board.registerSSH(member:member,binding:binding,process:process)
        try board.hello(credential)
        XCTAssertTrue(try board.remoteState(event(.start),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.idle),credential:credential,at:now))
        let state = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.input,.idle)
        XCTAssertTrue(state.canReceive(at:now))
        try board.setAutomatic(true)
        // Even a fully idle verified remote member is never auto-dispatched.
        XCTAssertNil(try board.notice(member:member,process:process,manual:false,alreadySent:[],at:now))
        XCTAssertTrue(try board.claim(at:now).isEmpty)
        XCTAssertTrue(board.snapshot.engine.runs.values.allSatisfy { $0.tickets.isEmpty })
        // Manual offer is available for idle and unknown input, but not while busy/blocked.
        XCTAssertNotNil(try board.manualOffer(member:member,process:process,at:now))
        for kind in [RemoteAgentStateEvent.Kind.working,.permission] {
            XCTAssertTrue(try board.remoteState(event(kind),credential:credential,at:now))
            XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
            XCTAssertTrue(try board.claim(at:now).isEmpty)
        }
        XCTAssertTrue(try board.remoteState(event(.ended),credential:credential,at:now))
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        XCTAssertTrue(try board.claim(at:now).isEmpty)
        XCTAssertEqual(local.memberID,graph.members[1].id)
    }

    func testReconnectRequiresFreshHelloAndNeverInheritsRemoteInputPermission() throws {
        let (graph,board,local) = try fixture()
        let member = graph.members[0].id
        let binding = try XCTUnwrap(graph.members[0].binding)
        let process = UUID()
        let first = try SSHBoardChannel(board:board,member:member,binding:binding,process:process)
        XCTAssertTrue(try call(first,.hello,credential:local).ok)
        XCTAssertTrue(try call(first,.state,state:event(.start),credential:local).ok)
        XCTAssertTrue(try call(first,.state,state:event(.idle),credential:local).ok)
        XCTAssertEqual(board.snapshot.availability[member]?.input,.idle)
        try first.close()
        var state = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertFalse(state.connected)
        XCTAssertFalse(state.contractAcknowledged)
        XCTAssertFalse(state.agentVerified)
        XCTAssertEqual(state.input,.ended)
        XCTAssertNil(state.remoteAgent)
        // A replacement attachment has no inherited hello or input safety.
        let replacement = try SSHBoardChannel(board:board,member:member,binding:binding,process:UUID())
        defer { try? replacement.close() }
        XCTAssertEqual(try call(replacement,.state,state:event(.start),credential:local).error,"unauthorized")
        XCTAssertTrue(try call(replacement,.hello,credential:local).ok)
        XCTAssertEqual(try call(replacement,.state,state:event(.working),credential:local).error,"unauthorized")
        XCTAssertTrue(try call(replacement,.state,state:event(.start),credential:local).ok)
        state = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertTrue(state.agentVerified)
        XCTAssertEqual(state.input,.unknown)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        XCTAssertNotNil(try board.manualOffer(member:member,process:try XCTUnwrap(state.processIdentity),at:now))
    }

    func testLateCompletionCannotClearPermission() throws {
        var (graph,board,local) = try fixture()
        _ = local
        let member = graph.members[0].id
        graph.works[0].assignments = [.init(memberID:member)]
        try board.updateGraph(graph)
        let binding = try XCTUnwrap(graph.members[0].binding)
        let process = UUID()
        let credential = try board.registerSSH(member:member,binding:binding,process:process)
        try board.hello(credential)
        func send(_ event:RemoteAgentStateEvent) throws -> Bool {
            try board.remoteState(event,credential:credential,at:now)
        }
        XCTAssertTrue(try send(event(.start)))
        XCTAssertTrue(try send(event(.working)))
        XCTAssertTrue(try send(event(.completed)))
        XCTAssertTrue(try send(event(.working)))
        XCTAssertTrue(try send(event(.permission)))
        // A Stop from an earlier turn cannot clear the prompt. Even a current
        // Stop is not proof of permission release without a turn identity.
        XCTAssertFalse(try send(event(.completed)))
        XCTAssertEqual(try XCTUnwrap(board.snapshot.availability[member]).input,.permission)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        XCTAssertTrue(board.snapshot.engine.runs.values.allSatisfy { $0.tickets.isEmpty })
    }
}
