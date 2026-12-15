import Foundation
import XCTest
@testable import HarborKit

final class RemoteClaudeStateTests:XCTestCase {
    private let now = Date(timeIntervalSince1970:1_800_000_000)

    private var sequence:Int64 = 0
    private func event(_ kind:RemoteAgentStateEvent.Kind,session:String = String(repeating:"a",count:64),
                       pid:Int64 = 4242,start:String = "Tue Dec 15 11:00:00 2026",
                       name:String = "claude",sequence:Int64? = nil) -> RemoteAgentStateEvent {
        self.sequence += 1
        let value = sequence ?? self.sequence
        if value > self.sequence { self.sequence = value }
        return .init(session:session,kind:kind,pid:pid,start:start,name:name,sequence:value)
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
        XCTAssertEqual(try call(channel,.state,state:event(.start,sequence:0),credential:local).error,"invalid_message")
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
        // Pre-start events cannot be trusted as input evidence until SessionStart.
        XCTAssertTrue(try send(event(.working)).ok)
        XCTAssertNil(try status().remoteAgent)
        XCTAssertEqual(try status().remoteOrderingGap,true)
        XCTAssertTrue(try send(event(.start)).ok)
        XCTAssertNotEqual(try status().remoteOrderingGap,true)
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
        // Late events from a retired instance consume channel order but cannot affect state.
        XCTAssertFalse(try board.remoteState(event(.working),credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(event(.ended),credential:credential,at:now))
        // An unseen process without SessionStart is held in recovery, never adopted.
        XCTAssertTrue(try board.remoteState(event(.working,pid:4244),credential:credential,at:now))
        let retiredStatus = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(retiredStatus.remoteAgent?.id,second.id)
        XCTAssertEqual(retiredStatus.remoteOrderingGap,true)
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
        XCTAssertTrue(try call(replacement,.state,state:event(.working),credential:local).ok)
        XCTAssertEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertTrue(try call(replacement,.state,state:event(.start),credential:local).ok)
        XCTAssertNotEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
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
        func send(_ event:RemoteAgentStateEvent,at date:Date = now) throws -> Bool {
            try board.remoteState(event,credential:credential,at:date)
        }
        XCTAssertTrue(try send(event(.start)))
        XCTAssertTrue(try send(event(.working)))
        let staleCompletion = event(.completed)
        XCTAssertTrue(try send(staleCompletion))
        XCTAssertTrue(try send(event(.working)))
        XCTAssertTrue(try send(event(.permission)))
        // The Stop from the previous turn is delivered late. Its sequence is
        // older than the permission event, so it cannot clear the wait.
        XCTAssertFalse(try send(staleCompletion))
        XCTAssertEqual(try XCTUnwrap(board.snapshot.availability[member]).input,.permission)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        // Even a current Stop does not release a permission wait without a
        // turn identity; only a newer prompt, tool activity or interrupt can.
        XCTAssertFalse(try send(event(.completed)))
        XCTAssertEqual(try XCTUnwrap(board.snapshot.availability[member]).input,.permission)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        XCTAssertTrue(board.snapshot.engine.runs.values.allSatisfy { $0.tickets.isEmpty })
    }

    func testRetiredStartCannotReplaceCurrentInstanceAfterHistoryLimit() throws {
        var (graph,board,local) = try fixture()
        _ = local
        let member = graph.members[0].id
        graph.works[0].assignments = [.init(memberID:member)]
        try board.updateGraph(graph)
        let binding = try XCTUnwrap(graph.members[0].binding)
        let process = UUID()
        let credential = try board.registerSSH(member:member,binding:binding,process:process)
        try board.hello(credential)
        let first = event(.start,pid:4242)
        XCTAssertTrue(try board.remoteState(first,credential:credential,at:now))
        for pid in Int64(4243)...4307 {
            XCTAssertTrue(try board.remoteState(event(.start,pid:pid),credential:credential,at:now))
        }
        let current = try XCTUnwrap(board.snapshot.availability[member]?.remoteAgent)
        XCTAssertEqual(current.pid,4307)
        let offer = try XCTUnwrap(board.manualOffer(member:member,process:process,at:now))
        let ticket = try board.confirmManual(offer,at:now)
        XCTAssertTrue(board.snapshot.engine.runs.values.contains { run in run.tickets.contains { $0.id == ticket.id } })
        let cooldown = try XCTUnwrap(board.snapshot.availability[member]?.cooldown)
        // Replaying the exact first start must not retire the current instance or its ticket.
        XCTAssertFalse(try board.remoteState(first,credential:credential,at:now))
        // A forged sequence so far beyond the reorder window cannot be trusted;
        // it must enter recovery instead of silently advancing or ignoring the gap.
        XCTAssertTrue(try board.remoteState(event(.start,pid:4242,sequence:10_000_000),
                                            credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertEqual(board.snapshot.availability[member]?.remoteAgent?.id,current.id)
        XCTAssertEqual(board.snapshot.availability[member]?.remoteAgent?.pid,4307)
        XCTAssertTrue(board.snapshot.engine.runs.values.contains { run in run.tickets.contains { $0.id == ticket.id } })
        let after = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertTrue(after.contractAcknowledged)
        XCTAssertEqual(after.cooldown,cooldown)
    }

    func testDuplicateStartPreservesCurrentTicket() throws {
        var (graph,board,local) = try fixture()
        _ = local
        let member = graph.members[0].id
        graph.works[0].assignments = [.init(memberID:member)]
        try board.updateGraph(graph)
        let binding = try XCTUnwrap(graph.members[0].binding)
        let process = UUID()
        let credential = try board.registerSSH(member:member,binding:binding,process:process)
        try board.hello(credential)
        XCTAssertTrue(try board.remoteState(event(.start),credential:credential,at:now))
        let instance = try XCTUnwrap(board.snapshot.availability[member]?.remoteAgent)
        let offer = try XCTUnwrap(board.manualOffer(member:member,process:process,at:now))
        let ticket = try board.confirmManual(offer,at:now)
        _ = try board.remoteState(event(.start),credential:credential,at:now)
        XCTAssertEqual(board.snapshot.availability[member]?.remoteAgent?.id,instance.id)
        XCTAssertTrue(board.snapshot.engine.runs.values.contains { run in run.tickets.contains { $0.id == ticket.id } })
    }

    func testLateRateLimitFromReplacedInstanceDoesNotAffectCurrent() throws {
        let (graph,board,local) = try fixture()
        _ = local
        let member = graph.members[0].id
        let binding = try XCTUnwrap(graph.members[0].binding)
        let process = UUID()
        let credential = try board.registerSSH(member:member,binding:binding,process:process)
        try board.hello(credential)
        let old = event(.start,pid:4242)
        XCTAssertTrue(try board.remoteState(old,credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.start,pid:4307),credential:credential,at:now))
        let current = try XCTUnwrap(board.snapshot.availability[member]?.remoteAgent)
        let cooldown = try XCTUnwrap(board.snapshot.availability[member]?.cooldown)
        // The original event has its original, older sequence.
        XCTAssertFalse(try board.remoteState(event(.rateLimit,pid:4242,sequence:old.sequence),
                                             credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteAgent?.id,current.id)
        XCTAssertEqual(board.snapshot.availability[member]?.cooldown,cooldown)
        // A forged-newer sequence cannot reactivate a non-current instance and is
        // outside the reorder window, so it places the channel in recovery.
        XCTAssertTrue(try board.remoteState(event(.rateLimit,pid:4242,sequence:10_000_000),
                                            credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertEqual(board.snapshot.availability[member]?.remoteAgent?.id,current.id)
        XCTAssertEqual(board.snapshot.availability[member]?.cooldown,cooldown)
    }

    func testEndedIgnoresLateWorkingAndIdleEvents() throws {
        let (graph,board,local) = try fixture()
        _ = local
        let member = graph.members[0].id
        let binding = try XCTUnwrap(graph.members[0].binding)
        let credential = try board.registerSSH(member:member,binding:binding,process:UUID())
        try board.hello(credential)
        XCTAssertTrue(try board.remoteState(event(.start),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.ended),credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(event(.working),credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(event(.idle),credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(event(.toolActivity),credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.input,.ended)
    }

    func testReconnectRejectsOldChannelAfterFreshHello() throws {
        let (graph,board,local) = try fixture()
        _ = local
        let member = graph.members[0].id
        let binding = try XCTUnwrap(graph.members[0].binding)
        let first = try SSHBoardChannel(board:board,member:member,binding:binding,process:UUID())
        XCTAssertTrue(try call(first,.hello,credential:local).ok)
        XCTAssertTrue(try call(first,.state,state:event(.start),credential:local).ok)
        try first.close()
        let replacement = try SSHBoardChannel(board:board,member:member,binding:binding,process:UUID())
        defer { try? replacement.close() }
        XCTAssertTrue(try call(replacement,.hello,credential:local).ok)
        XCTAssertTrue(try call(replacement,.state,state:event(.start),credential:local).ok)
        XCTAssertEqual(try call(first,.state,state:event(.start),credential:local).error,"unauthorized")
        XCTAssertEqual(board.snapshot.availability[member]?.remoteAgent?.pid,4242)
    }

    func testSamePIDWithNewStartTimeIsALegalReplacement() throws {
        var (graph,board,local) = try fixture()
        _ = local
        let member = graph.members[0].id
        graph.works[0].assignments = [.init(memberID:member)]
        try board.updateGraph(graph)
        let binding = try XCTUnwrap(graph.members[0].binding)
        let process = UUID()
        let credential = try board.registerSSH(member:member,binding:binding,process:process)
        try board.hello(credential)
        XCTAssertTrue(try board.remoteState(event(.start,pid:4242,start:"Tue Dec 15 11:00:00 2026"),
                                            credential:credential,at:now))
        let first = try XCTUnwrap(board.snapshot.availability[member]?.remoteAgent)
        let offer = try XCTUnwrap(board.manualOffer(member:member,process:process,at:now))
        let ticket = try board.confirmManual(offer,at:now)
        XCTAssertTrue(try board.remoteState(event(.start,pid:4242,start:"Tue Dec 15 11:05:00 2026"),
                                            credential:credential,at:now))
        let second = try XCTUnwrap(board.snapshot.availability[member]?.remoteAgent)
        XCTAssertNotEqual(first.id,second.id)
        XCTAssertEqual(second.pid,4242)
        XCTAssertEqual(second.start,"Tue Dec 15 11:05:00 2026")
        XCTAssertFalse(board.snapshot.engine.runs.values.contains { run in run.tickets.contains { $0.id == ticket.id } })
    }

    func testOldTurnEventsCannotChangeTheNewTurn() throws {
        let (graph,board,local) = try fixture()
        _ = local
        let member = graph.members[0].id
        let binding = try XCTUnwrap(graph.members[0].binding)
        let credential = try board.registerSSH(member:member,binding:binding,process:UUID())
        try board.hello(credential)
        XCTAssertTrue(try board.remoteState(event(.start),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.working),credential:credential,at:now))
        let oldCompletion = event(.completed)
        XCTAssertTrue(try board.remoteState(oldCompletion,credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.working),credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(oldCompletion,credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.input,.working)
        let oldPermission = event(.permission)
        XCTAssertTrue(try board.remoteState(oldPermission,credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.unknown),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.working),credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(oldPermission,credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.input,.working)
    }

    func testManyInstanceSwitchesKeepAConstantReplayFence() throws {
        let (graph,board,local) = try fixture()
        _ = local
        let member = graph.members[0].id
        let binding = try XCTUnwrap(graph.members[0].binding)
        let credential = try board.registerSSH(member:member,binding:binding,process:UUID())
        try board.hello(credential)
        let first = event(.start,pid:1)
        XCTAssertTrue(try board.remoteState(first,credential:credential,at:now))
        for pid in Int64(2)...512 {
            XCTAssertTrue(try board.remoteState(event(.start,pid:pid),credential:credential,at:now))
        }
        XCTAssertEqual(board.snapshot.availability[member]?.remoteAgent?.pid,512)
        XCTAssertFalse(try board.remoteState(first,credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.start,pid:1,sequence:10_000_000),
                                            credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertEqual(board.snapshot.availability[member]?.remoteAgent?.pid,512)
        XCTAssertLessThanOrEqual(RemoteInstanceReplayFilter.byteCount,8_192)
        XCTAssertEqual(RemoteInstanceReplayFilter.byteCount,RemoteInstanceReplayFilter.bitCount/8)
    }

    private func remoteFixture() throws -> (CollaborationGraph,CollaborationBoard,UUID,UUID,CollaborationBoard.Credential) {
        var (graph,board,local) = try fixture()
        _ = local
        let member = graph.members[0].id
        graph.works[0].assignments = [.init(memberID:member)]
        try board.updateGraph(graph)
        let binding = try XCTUnwrap(graph.members[0].binding)
        let process = UUID()
        let credential = try board.registerSSH(member:member,binding:binding,process:process)
        try board.hello(credential)
        return (graph,board,member,process,credential)
    }

    func testOutOfOrderNotificationCannotClearPermission() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        let start=event(.start,sequence:1),permission=event(.permission,sequence:2),notification=event(.notification,sequence:3)
        XCTAssertTrue(try board.remoteState(start,credential:credential,at:now))
        _ = try board.remoteState(notification,credential:credential,at:now)
        _ = try board.remoteState(permission,credential:credential,at:now)
        XCTAssertEqual(board.snapshot.availability[member]?.input,.permission)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testOutOfOrderIdleCannotReviveEndedProcess() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        let start=event(.start,sequence:1),ended=event(.ended,sequence:2),idle=event(.idle,sequence:3)
        XCTAssertTrue(try board.remoteState(start,credential:credential,at:now))
        _ = try board.remoteState(idle,credential:credential,at:now)
        _ = try board.remoteState(ended,credential:credential,at:now)
        XCTAssertEqual(board.snapshot.availability[member]?.input,.ended)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testMissingSequenceBlocksManualAssignmentUntilItArrives() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,sequence:1),credential:credential,at:now))
        _ = try board.remoteState(event(.permission,sequence:3),credential:credential,at:now)
        XCTAssertEqual(board.snapshot.availability[member]?.input,.unknown)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        XCTAssertTrue(try board.remoteState(event(.notification,sequence:2),credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.input,.permission)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testOutOfOrderRateLimitAndCompletionRecordsTheLimit() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,sequence:1),credential:credential,at:now))
        _ = try board.remoteState(event(.completed,sequence:3),credential:credential,at:now)
        _ = try board.remoteState(event(.rateLimit,sequence:2),credential:credential,at:now)
        let state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.input,.unknown)
        XCTAssertTrue(state.cooldown.active(at:now))
        XCTAssertEqual(state.cooldown.source,.structured)
        XCTAssertNotEqual(state.remoteOrderingGap,true)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testOutOfOrderWorkingCannotReviveEndedProcess() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,sequence:1),credential:credential,at:now))
        _ = try board.remoteState(event(.working,sequence:3),credential:credential,at:now)
        _ = try board.remoteState(event(.ended,sequence:2),credential:credential,at:now)
        XCTAssertEqual(board.snapshot.availability[member]?.input,.ended)
        XCTAssertNotEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testDuplicateSequenceIsAppliedOnce() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        let start=event(.start,sequence:1),working=event(.working,sequence:2)
        XCTAssertTrue(try board.remoteState(start,credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(working,credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(working,credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(start,credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.input,.working)
        XCTAssertNotEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testPermanentSequenceGapBlocksUntilFreshInstanceStarts() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,sequence:1),credential:credential,at:now))
        _ = try board.remoteState(event(.permission,sequence:3),credential:credential,at:now)
        var state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.input,.unknown)
        XCTAssertEqual(state.remoteOrderingGap,true)
        XCTAssertEqual(board.remotePendingEventCount,1)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        // A fresh CLI instance is an explicit resynchronization boundary.
        XCTAssertTrue(try board.remoteState(event(.start,pid:4307,sequence:4),credential:credential,at:now))
        state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,4307)
        XCTAssertEqual(state.input,.unknown)
        XCTAssertNotEqual(state.remoteOrderingGap,true)
        XCTAssertEqual(board.remotePendingEventCount,0)
        XCTAssertNotNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testManyOutOfOrderEventsKeepTheReorderBufferBounded() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,sequence:1),credential:credential,at:now))
        for sequence in Int64(3)...200 {
            _ = try board.remoteState(event(.notification,sequence:sequence),credential:credential,at:now)
        }
        XCTAssertLessThanOrEqual(board.remotePendingEventCount,CollaborationBoard.remoteReorderLimit)
        let state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteOrderingGap,true)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        // Recovery does not depend on the lost events.
        XCTAssertTrue(try board.remoteState(event(.start,pid:4307,sequence:2000),credential:credential,at:now))
        XCTAssertEqual(board.remotePendingEventCount,0)
        XCTAssertNotEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
    }

    func testOrderingGapInvalidatesOpenManualOffer() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,sequence:1),credential:credential,at:now))
        let offer=try XCTUnwrap(board.manualOffer(member:member,process:process,at:now))
        _ = try board.remoteState(event(.permission,sequence:3),credential:credential,at:now)
        XCTAssertEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        XCTAssertThrowsError(try board.confirmManual(offer,at:now))
        XCTAssertTrue(try board.claim(at:now).isEmpty)
    }

    func testDuplicatePendingSequenceDoesNotCorruptReordering() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,sequence:1),credential:credential,at:now))
        let permission=event(.permission,sequence:3),notification=event(.notification,sequence:2)
        _ = try board.remoteState(permission,credential:credential,at:now)
        _ = try board.remoteState(permission,credential:credential,at:now)
        XCTAssertEqual(board.remotePendingEventCount,1)
        _ = try board.remoteState(notification,credential:credential,at:now)
        XCTAssertEqual(board.snapshot.availability[member]?.input,.permission)
        XCTAssertNotEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testOrderingGapKeepsAnExistingTicket() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,sequence:1),credential:credential,at:now))
        let offer=try XCTUnwrap(board.manualOffer(member:member,process:process,at:now))
        let ticket=try board.confirmManual(offer,at:now)
        _ = try board.remoteState(event(.permission,sequence:3),credential:credential,at:now)
        XCTAssertEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertTrue(board.snapshot.engine.runs.values.contains { run in run.tickets.contains { $0.id == ticket.id } })
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
    }

    private func assertRemoteEventBeforeStartRecovers(_ kind:RemoteAgentStateEvent.Kind) throws {
        let (_,board,member,process,credential) = try remoteFixture()
        let start=event(.start,sequence:1),later=event(kind,sequence:2)
        XCTAssertTrue(try board.remoteState(later,credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        XCTAssertTrue(try board.remoteState(start,credential:credential,at:now))
        let state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertNotEqual(state.remoteOrderingGap,true)
        XCTAssertEqual(board.remotePendingEventCount,0)
        switch kind {
        case .permission: XCTAssertEqual(state.input,.permission)
        case .working: XCTAssertEqual(state.input,.working)
        case .ended: XCTAssertEqual(state.input,.ended)
        case .rateLimit:
            XCTAssertEqual(state.input,.unknown)
            XCTAssertTrue(state.cooldown.active(at:now))
            XCTAssertEqual(state.cooldown.source,.structured)
        default: XCTFail("Unsupported event kind \(kind)")
        }
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testEventsBeforeStartRecoverWhenStartArrives() throws {
        for kind in [RemoteAgentStateEvent.Kind.permission,.working,.ended,.rateLimit] {
            try assertRemoteEventBeforeStartRecovers(kind)
        }
    }

    func testRetiredEventDoesNotBlockCurrentSequence() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        let first=event(.start,pid:101,sequence:1),second=event(.start,pid:202,sequence:2)
        let oldEnd=event(.ended,pid:101,sequence:3),currentPrompt=event(.permission,pid:202,sequence:4)
        XCTAssertTrue(try board.remoteState(first,credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(second,credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(oldEnd,credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(currentPrompt,credential:credential,at:now))
        let state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,202)
        XCTAssertEqual(state.input,.permission)
        XCTAssertNotEqual(state.remoteOrderingGap,true)
        XCTAssertEqual(board.remotePendingEventCount,0)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testStaleIdentityResolvesOldPendingEvent() throws {
        let (_,board,member,_,credential) = try remoteFixture()
        let first=event(.start,pid:101,sequence:1),second=event(.start,pid:202,sequence:2)
        let oldEnd=event(.ended,pid:101,sequence:3),currentPrompt=event(.permission,pid:202,sequence:4)
        XCTAssertTrue(try board.remoteState(second,credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(oldEnd,credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        // Resolving the stale identity closes the pending gap, so the call changes
        // the ordering status even though no lifecycle state is applied.
        XCTAssertTrue(try board.remoteState(first,credential:credential,at:now))
        XCTAssertNotEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertTrue(try board.remoteState(currentPrompt,credential:credential,at:now))
        let state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,202)
        XCTAssertEqual(state.input,.permission)
        XCTAssertEqual(board.remotePendingEventCount,0)
    }

    private func remotePermutationEvents() -> [RemoteAgentStateEvent] {
        let first="Tue Dec 15 11:00:00 2026",second="Tue Dec 15 11:05:00 2026"
        return [
            event(.start,pid:101,start:first,sequence:1),
            event(.working,pid:101,start:first,sequence:2),
            event(.start,pid:202,start:second,sequence:3),
            event(.ended,pid:101,start:first,sequence:4),
            event(.permission,pid:202,start:second,sequence:5),
            event(.working,pid:202,start:second,sequence:6),
            event(.completed,pid:202,start:second,sequence:7),
            event(.idle,pid:202,start:second,sequence:8)
        ]
    }

    private func remotePermutationOutcome(_ events:[RemoteAgentStateEvent]) throws -> String {
        let (_,board,member,_,credential) = try remoteFixture()
        for item in events { _=try board.remoteState(item,credential:credential,at:now) }
        let state=try XCTUnwrap(board.snapshot.availability[member])
        return [state.input.rawValue,(state.remoteAgent?.pid).map(String.init) ?? "nil",
                String(state.agentVerified),String(state.remoteOrderingGap == true),
                String(board.remotePendingEventCount)].joined(separator:"|")
    }

    func testRemoteLifecyclePermutationsMatchTheInOrderResult() throws {
        let events=remotePermutationEvents()
        let expected=try remotePermutationOutcome(events)
        XCTAssertTrue(expected.hasPrefix("idle|202|true|false|0"))
        var permutations:[[Int]] = [Array(events.indices),Array(events.indices.reversed())]
        var rng:UInt64 = 0x9e3779b97f4a7c15
        func nextIndex(_ upper:Int) -> Int {
            rng = rng &* 6_364_136_223_846_793_005 &+ 14_426_950_408_889_634_07
            return Int((rng >> 33) % UInt64(upper))
        }
        for _ in 0..<20 {
            var indices=Array(events.indices)
            for offset in stride(from:indices.count - 1,through:1,by:-1) {
                indices.swapAt(offset,nextIndex(offset + 1))
            }
            permutations.append(indices)
        }
        var seen = Set<String>()
        for indices in permutations {
            let key=indices.map(String.init).joined(separator:",")
            if seen.contains(key) { continue }
            seen.insert(key)
            let actual=try remotePermutationOutcome(indices.map { events[$0] })
            XCTAssertEqual(actual,expected,"permutation \(indices)")
        }
    }

    func testConflictingPendingSequenceRequiresResynchronization() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,sequence:1),credential:credential,at:now))
        _ = try board.remoteState(event(.working,sequence:3),credential:credential,at:now)
        XCTAssertTrue(try board.remoteState(event(.permission,sequence:3),credential:credential,at:now))
        var state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.input,.unknown)
        XCTAssertEqual(state.remoteOrderingGap,true)
        XCTAssertEqual(board.remotePendingEventCount,0)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        XCTAssertTrue(try board.remoteState(event(.start,pid:4307,sequence:4),credential:credential,at:now))
        state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,4307)
        XCTAssertEqual(state.input,.unknown)
        XCTAssertNotEqual(state.remoteOrderingGap,true)
        XCTAssertEqual(board.remotePendingEventCount,0)
        XCTAssertNotNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testEventsFromUnseenInstanceRemainBlockedUntilFreshStart() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,pid:101,sequence:1),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.permission,pid:202,sequence:3),credential:credential,at:now))
        var state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,101)
        XCTAssertEqual(state.remoteOrderingGap,true)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        XCTAssertTrue(try board.remoteState(event(.start,pid:202,sequence:4),credential:credential,at:now))
        state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,202)
        XCTAssertEqual(state.input,.unknown)
        XCTAssertNotEqual(state.remoteOrderingGap,true)
        XCTAssertNotNil(try board.manualOffer(member:member,process:process,at:now))
    }

    private func allRemoteArrivalOrders(of count:Int) -> [[Int]] {
        var result = [[Int]]()
        var indices = Array(0..<count)
        func visit(_ size:Int) {
            if size == 1 {
                result.append(indices)
                return
            }
            for offset in 0..<size {
                visit(size - 1)
                if size % 2 == 1 {
                    indices.swapAt(0,size - 1)
                } else {
                    indices.swapAt(offset,size - 1)
                }
            }
        }
        visit(count)
        return result
    }

    private func fiveRemoteLifecycleEvents() -> [RemoteAgentStateEvent] {
        let first = "Tue Dec 15 11:00:00 2026", second = "Tue Dec 15 11:05:00 2026"
        return [
            event(.start,pid:101,start:first,sequence:1),
            event(.start,pid:202,start:second,sequence:2),
            event(.working,pid:202,start:second,sequence:3),
            event(.ended,pid:101,start:first,sequence:4),
            event(.permission,pid:202,start:second,sequence:5)
        ]
    }

    func testAllFiveRemoteEventArrivalOrdersMatchTheInOrderResult() throws {
        let events = fiveRemoteLifecycleEvents()
        let expected = try remotePermutationOutcome(events)
        XCTAssertEqual(expected,"permission|202|true|false|0")
        let orders = allRemoteArrivalOrders(of:events.count)
        XCTAssertEqual(orders.count,120)
        for order in orders {
            let actual = try remotePermutationOutcome(order.map { events[$0] })
            XCTAssertEqual(actual,expected,"arrival order \(order)")
        }
    }

    func testMultipleRetiredEventsInterleaveWithoutBlockingCurrentInstance() throws {
        let first = "Tue Dec 15 11:00:00 2026", second = "Tue Dec 15 11:05:00 2026"
        let third = "Tue Dec 15 11:10:00 2026"
        let events = [
            event(.start,pid:101,start:first,sequence:1),
            event(.working,pid:101,start:first,sequence:2),
            event(.start,pid:202,start:second,sequence:3),
            event(.start,pid:303,start:third,sequence:4),
            event(.ended,pid:101,start:first,sequence:5),
            event(.working,pid:202,start:second,sequence:6),
            event(.ended,pid:202,start:second,sequence:7),
            event(.permission,pid:303,start:third,sequence:8)
        ]
        let expected = try remotePermutationOutcome(events)
        XCTAssertEqual(expected,"permission|303|true|false|0")
        let actual = try remotePermutationOutcome([0,2,3,4,5,6,1,7].map { events[$0] })
        XCTAssertEqual(actual,expected)
    }

    func testThreeInstanceSwitchesPreserveEveryRetiredChannelPosition() throws {
        let first = "Tue Dec 15 11:00:00 2026", second = "Tue Dec 15 11:05:00 2026"
        let third = "Tue Dec 15 11:10:00 2026"
        let events = [
            event(.start,pid:101,start:first,sequence:1),
            event(.working,pid:101,start:first,sequence:2),
            event(.start,pid:202,start:second,sequence:3),
            event(.working,pid:202,start:second,sequence:4),
            event(.ended,pid:101,start:first,sequence:5),
            event(.start,pid:303,start:third,sequence:6),
            event(.ended,pid:202,start:second,sequence:7),
            event(.permission,pid:303,start:third,sequence:8)
        ]
        let expected = try remotePermutationOutcome(events)
        XCTAssertEqual(expected,"permission|303|true|false|0")
        let actual = try remotePermutationOutcome([2,0,3,6,5,1,4,7].map { events[$0] })
        XCTAssertEqual(actual,expected)
    }

    func testDuplicateRetiredEventStillConsumesItsChannelPosition() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        let events = fiveRemoteLifecycleEvents()
        XCTAssertTrue(try board.remoteState(events[0],credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(events[1],credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(events[3],credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(events[3],credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(events[2],credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(events[4],credential:credential,at:now))
        let state = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,202)
        XCTAssertEqual(state.input,.permission)
        XCTAssertNotEqual(state.remoteOrderingGap,true)
        XCTAssertEqual(board.remotePendingEventCount,0)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testRetiredEventCannotHideAPermanentMissingSequence() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        let first = "Tue Dec 15 11:00:00 2026", second = "Tue Dec 15 11:05:00 2026"
        let third = "Tue Dec 15 11:10:00 2026"
        XCTAssertTrue(try board.remoteState(event(.start,pid:101,start:first,sequence:1),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.start,pid:202,start:second,sequence:2),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.ended,pid:101,start:first,sequence:4),credential:credential,at:now))
        // The channel is already in a gap; adding another pending position does not
        // change the visible state a second time.
        XCTAssertFalse(try board.remoteState(event(.permission,pid:202,start:second,sequence:5),credential:credential,at:now))
        var state = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,202)
        XCTAssertEqual(state.input,.unknown)
        XCTAssertEqual(state.remoteOrderingGap,true)
        XCTAssertEqual(board.remotePendingEventCount,2)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        // A fresh CLI instance is the only valid recovery boundary for the
        // permanently missing position, while both retired and current buffered
        // events are discarded rather than allowed to guess seq=3.
        XCTAssertTrue(try board.remoteState(event(.start,pid:303,start:third,sequence:6),credential:credential,at:now))
        state = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,303)
        XCTAssertNotEqual(state.remoteOrderingGap,true)
        XCTAssertEqual(board.remotePendingEventCount,0)
    }

    func testRetiredEventsCannotChangeTicketPermissionOrCooldown() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        let first = "Tue Dec 15 11:00:00 2026", second = "Tue Dec 15 11:05:00 2026"
        XCTAssertTrue(try board.remoteState(event(.start,pid:101,start:first,sequence:1),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.start,pid:202,start:second,sequence:2),credential:credential,at:now))
        let offer = try XCTUnwrap(board.manualOffer(member:member,process:process,at:now))
        let ticket = try board.confirmManual(offer,at:now)
        let before = try XCTUnwrap(board.snapshot.availability[member])
        _ = try board.remoteState(event(.ended,pid:101,start:first,sequence:4),credential:credential,at:now)
        _ = try board.remoteState(event(.rateLimit,pid:101,start:first,sequence:5),credential:credential,at:now)
        _ = try board.remoteState(event(.permission,pid:202,start:second,sequence:3),credential:credential,at:now)
        let after = try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(after.remoteAgent?.pid,202)
        XCTAssertEqual(after.input,.permission)
        XCTAssertNotEqual(after.remoteOrderingGap,true)
        XCTAssertEqual(after.cooldown,before.cooldown)
        XCTAssertTrue(board.snapshot.engine.runs.values.contains { run in run.tickets.contains { $0.id == ticket.id } })
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testLostRemoteOrderingIgnoresStartsOlderThanHighestLostSequence() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,pid:101,sequence:1),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.permission,pid:202,sequence:66),credential:credential,at:now))
        var state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,101)
        XCTAssertEqual(state.remoteOrderingGap,true)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        // seq65 cannot prove it is newer than the discarded seq66.
        XCTAssertFalse(try board.remoteState(event(.start,pid:202,sequence:65),credential:credential,at:now))
        state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,101)
        XCTAssertEqual(state.remoteOrderingGap,true)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        XCTAssertTrue(try board.remoteState(event(.start,pid:202,sequence:67),credential:credential,at:now))
        state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,202)
        XCTAssertEqual(state.input,.unknown)
        XCTAssertNotEqual(state.remoteOrderingGap,true)
        XCTAssertNotNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testLaterUnreliableEventsRaiseTheResynchronizationHighWaterMark() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,pid:101,sequence:1),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.permission,pid:202,sequence:66),credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(event(.working,pid:101,sequence:100),credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertFalse(try board.remoteState(event(.start,pid:202,sequence:67),credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteAgent?.pid,101)
        XCTAssertTrue(try board.remoteState(event(.start,pid:303,sequence:101),credential:credential,at:now))
        let state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,303)
        XCTAssertNotEqual(state.remoteOrderingGap,true)
        XCTAssertNotNil(try board.manualOffer(member:member,process:process,at:now))
    }

    func testConflictingSequenceCannotBeRecoveredByCurrentOrOlderStart() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,pid:101,sequence:1),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.permission,pid:202,sequence:3),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.working,pid:202,sequence:3),credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertFalse(try board.remoteState(event(.start,pid:101,sequence:4),credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteAgent?.pid,101)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        XCTAssertTrue(try board.remoteState(event(.start,pid:202,sequence:5),credential:credential,at:now))
        let state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,202)
        XCTAssertNotEqual(state.remoteOrderingGap,true)
    }

    func testRetiredIdentityCannotResynchronizeAfterRemoteOrderingLoss() throws {
        let (_,board,member,process,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,pid:101,sequence:1),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.start,pid:202,sequence:2),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.permission,pid:303,sequence:67),credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(event(.start,pid:101,sequence:68),credential:credential,at:now))
        let state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,202)
        XCTAssertEqual(state.remoteOrderingGap,true)
        XCTAssertNil(try board.manualOffer(member:member,process:process,at:now))
        XCTAssertTrue(try board.remoteState(event(.start,pid:303,sequence:69),credential:credential,at:now))
        XCTAssertNotNil(board.snapshot.availability[member]?.remoteAgent?.id)
    }

    func testDuplicateCurrentStartCannotResynchronizeAfterRemoteOrderingLoss() throws {
        let (_,board,member,_,credential) = try remoteFixture()
        XCTAssertTrue(try board.remoteState(event(.start,pid:101,sequence:1),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.permission,pid:202,sequence:66),credential:credential,at:now))
        XCTAssertFalse(try board.remoteState(event(.start,pid:101,sequence:67),credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        XCTAssertTrue(try board.remoteState(event(.start,pid:202,sequence:68),credential:credential,at:now))
        XCTAssertNotEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
    }

    func testAuthenticatedSSHReconnectClearsRemoteOrderingProtection() throws {
        let (graph,board,member,_,credential) = try remoteFixture()
        let binding = try XCTUnwrap(graph.members[0].binding)
        XCTAssertTrue(try board.remoteState(event(.start,pid:101,sequence:1),credential:credential,at:now))
        XCTAssertTrue(try board.remoteState(event(.permission,pid:202,sequence:66),credential:credential,at:now))
        XCTAssertEqual(board.snapshot.availability[member]?.remoteOrderingGap,true)
        try board.disconnectSSH(credential)
        let replacementProcess = UUID()
        let replacement = try board.registerSSH(member:member,binding:binding,process:replacementProcess)
        try board.hello(replacement)
        XCTAssertTrue(try board.remoteState(event(.start,pid:101,sequence:1),credential:replacement,at:now))
        let state=try XCTUnwrap(board.snapshot.availability[member])
        XCTAssertEqual(state.remoteAgent?.pid,101)
        XCTAssertNotEqual(state.remoteOrderingGap,true)
        XCTAssertNotNil(try board.manualOffer(member:member,process:replacementProcess,at:now))
    }
}
