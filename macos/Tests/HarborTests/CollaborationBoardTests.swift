import Foundation
import XCTest
@testable import HarborKit

final class CollaborationBoardTests:XCTestCase {
    func testTerminalResultsJoinAndReworkWithoutTerminalText() throws {
        var (graph,_,board,_)=try fixture()
        let job=graph.works[0],a=graph.members[0],b=graph.members[1]
        var review=CollaborationGraph.Work(name:"Review",kind:.review)
        review.reworkTarget=job.id
        review.assignments=[.init(memberID:graph.members[2].id)]
        graph.works.append(review)
        try graph.connect(.init(from:job.id,to:review.id))
        try board.updateGraph(graph)
        func result(_ work:CollaborationGraph.Work,_ index:Int,_ verdict:CollaborationEngine.Verdict) throws {
            try board.recordTerminalResult(graph:graph,workID:work.id,round:1,member:graph.members[index].id,
                                           receipt:UUID(),verdict:verdict)
        }
        try board.setPaused(member:a,paused:true,at:now)
        XCTAssertThrowsError(try result(job,0,.pass))
        try board.setPaused(member:a,paused:false,at:now)
        try result(job,0,.pass)
        XCTAssertThrowsError(try result(job,0,.pass))
        XCTAssertThrowsError(try result(review,2,.pass))
        try result(job,1,.pass)
        XCTAssertEqual(board.snapshot.engine.runs[job.id]?.phase,.passed)
        try result(review,2,.fail)
        XCTAssertEqual(board.snapshot.engine.runs[job.id]?.round,2)
        XCTAssertThrowsError(try result(job,1,.pass))
        try board.recordTerminalResult(graph:graph,workID:job.id,round:2,member:b.id,receipt:UUID(),verdict:.blocked)
        XCTAssertEqual(board.snapshot.engine.runs[job.id]?.humanReason,.blocker)
    }
    func testReadTicketIsNotResentWhileWaitingForDelivery() throws {
        let (graph,_,board,credentials) = try fixture()
        let id = graph.members[0].id, process = credentials[0].processIdentity
        try board.setAutomatic(true)
        let notice = try XCTUnwrap(board.notice(member:id,process:process,manual:false,alreadySent:[],at:now))
        guard case .task(let work,let ticket) = notice else { return XCTFail("Missing task") }
        XCTAssertEqual(board.snapshot.engine.runs[work]?.tickets.map(\.id),[ticket])
        for seconds in [16.0,32,60] {
            XCTAssertNil(try board.notice(member:id,process:process,manual:false,alreadySent:[notice],
                                          at:now.addingTimeInterval(seconds)))
        }
        XCTAssertEqual(board.snapshot.engine.runs[work]?.tickets.map(\.id),[ticket])
    }
    private let now = Date(timeIntervalSince1970:1_800_000_000)
    func testManualOfferExpiresAcrossTemporaryInputAndPauseChanges() throws {
        let (graph,_,board,credentials)=try fixture()
        let member=graph.members[0], process=credentials[0].processIdentity
        var state=try XCTUnwrap(board.snapshot.availability[member.id])
        state.input = .unknown
        try board.updateAvailability(member:member.id,state,at:now)
        func offer() throws -> CollaborationBoard.ManualOffer {
            try XCTUnwrap(board.manualOffer(member:member.id,process:process,at:now))
        }
        let first=try offer()
        state.input = .permission
        try board.updateAvailability(member:member.id,state,at:now)
        state.input = .unknown
        try board.updateAvailability(member:member.id,state,at:now)
        XCTAssertThrowsError(try board.confirmManual(first,at:now))
        let second=try offer()
        try board.setPaused(member:member,paused:true,at:now)
        try board.setPaused(member:member,paused:false,at:now)
        XCTAssertThrowsError(try board.confirmManual(second,at:now))
        let fresh=try offer()
        try board.setPaused(member:graph.members[2],paused:true,at:now)
        XCTAssertNoThrow(try board.confirmManual(fresh,at:now))
    }
    func testManualOfferIsSingleUseAndNeverMarksUnknownInputIdle() throws {
        let (_,_,board,credentials)=try fixture()
        let credential=credentials[0], member=credential.memberID
        var state=try XCTUnwrap(board.snapshot.availability[member])
        state.input = .unknown
        state.agentVerified = false
        try board.updateAvailability(member:member,state,at:now)
        func preview() throws -> CollaborationBoard.ManualOffer? {
            try board.manualOffer(member:member,process:credential.processIdentity,at:now)
        }
        let offer=try XCTUnwrap(preview())
        for value in [String(describing:credential),String(reflecting:credential),String(reflecting:offer)] {
            XCTAssertFalse(value.contains(credential.token))
        }
        XCTAssertTrue(board.snapshot.engine.runs.values.allSatisfy { $0.tickets.isEmpty })
        for input in [AgentAvailability.Input.working,.permission,.ended] {
            state.input=input
            try board.updateAvailability(member:member,state,at:now)
            XCTAssertNil(try preview())
            XCTAssertThrowsError(try board.confirmManual(offer,at:now))
        }
        state.input = .unknown
        try board.updateAvailability(member:member,state,at:now)
        let newCredential=try board.register(member:member,process:credential.processIdentity)
        try board.hello(newCredential)
        XCTAssertThrowsError(try board.confirmManual(offer,at:now))
        let fresh=try XCTUnwrap(preview())
        let ticket=try board.confirmManual(fresh,at:now)
        XCTAssertTrue(ticket.ownerConfirmed == true)
        XCTAssertThrowsError(try board.confirmManual(fresh,at:now))
        XCTAssertNil(try preview())
        try board.updateAvailability(member:member,state,at:now)
        XCTAssertEqual(board.snapshot.engine.runs[ticket.workID]?.tickets.first,ticket)
        XCTAssertFalse(board.snapshot.availability[member]?.canReceive(at:now) ?? true)
        state.agentVerified=true
        state.input = .idle
        try board.updateAvailability(member:member,state,at:now)
        try board.setAutomatic(true)
        XCTAssertNil(try board.notice(member:member,process:credential.processIdentity,manual:false,alreadySent:[],at:now))
        try board.revoke(member:member)
        XCTAssertTrue(board.snapshot.engine.runs[ticket.workID]?.tickets.isEmpty == true)
    }
    private func fixture() throws -> (CollaborationGraph,URL,CollaborationBoard,[CollaborationBoard.Credential]) {
        var graph = CollaborationGraph()
        graph.members = (0..<3).map { .init(name:"Member \($0)",binding:.init(tabID:UUID(),paneID:UUID())) }
        var work = CollaborationGraph.Work(name:"Implementation"); work.assignments = graph.members.prefix(2).map { .init(memberID:$0.id) }
        graph.works = [work]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at:directory) }
        let board = try CollaborationBoard(directory:directory,initialGraph:graph)
        let credentials = try graph.members.map { member -> CollaborationBoard.Credential in
            let process = UUID(),credential = try board.register(member:member.id,process:process)
            var state = AgentAvailability(); state.connected = true; state.agentVerified = true; state.processIdentity = process; state.input = .idle
            try board.updateAvailability(member:member.id,state,at:now); try board.hello(credential); return credential
        }
        return (graph,directory,board,credentials)
    }
    private func proposal(_ graph:CollaborationGraph) -> BoardPost { .init(channel:graph.id,workID:graph.works[0].id,round:1,kind:.propose,summary:"A proposal") }
    private func bind(_ board:CollaborationBoard,member:UUID) throws -> CollaborationBoard.Credential {
        let process = UUID(),credential = try board.register(member:member,process:process)
        var state = AgentAvailability(); state.connected = true; state.agentVerified = true
        state.processIdentity = process; state.input = .idle
        try board.updateAvailability(member:member,state,at:now); try board.hello(credential); return credential
    }
    func testPromptEditsApplyToNextDispatchWithoutRevokingOrRewritingCurrentTask() throws {
        var (graph,directory,board,_) = try fixture()
        graph.goal="Original workspace goal"; graph.works[0].assignments[0].prompt="Original instruction"
        graph.works[0].assignments[1].prompt="Other member private draft"
        try board.updateGraph(graph)
        let ticket=try XCTUnwrap(try board.claim(at:now).first)
        let before=try XCTUnwrap(ticket.instructions)
        graph.goal="Next workspace goal"; graph.works[0].assignments[0].prompt="Next instruction"
        graph.works[0].assignments[0].templateVersion=2; graph.works[0].assignments[0].role = .backend
        graph.works[0].assignments[0].templateID=UUID(); graph.works[0].assignments[0].templateName="Personal backend"
        graph.members[0].launch.modelID="next-model"
        try board.updateGraph(graph)
        let after=try XCTUnwrap(board.snapshot.engine.runs[ticket.workID]?.tickets.first)
        XCTAssertEqual(after,ticket,"Saving a future prompt must not interrupt current work")
        XCTAssertEqual(after.instructions?.workspaceGoal,before.workspaceGoal)
        XCTAssertEqual(after.instructions?.assignment,before.assignment)
        XCTAssertEqual(after.instructions?.work.assignments,[before.assignment],"The snapshot contains only the requesting member's draft")
        XCTAssertFalse(String(decoding:try JSONEncoder().encode(after),as:UTF8.self).contains("Other member private draft"))
        let stored=try XCTUnwrap(CollaborationBoardStorage(directory:directory).read())
        XCTAssertEqual(stored.engine.runs[ticket.workID]?.tickets.first,ticket)
        XCTAssertEqual(stored.engine.runs[ticket.workID]?.dispatched,[ticket])
        // An explicit input change still revokes the old task; the next dispatch
        // takes the new role/template rather than the preceding snapshot.
        graph.works[0].goal="Changed work input"; try board.updateGraph(graph)
        let next=try XCTUnwrap(try board.claim(at:now).first)
        XCTAssertNotEqual(next.id,ticket.id)
        let current=try XCTUnwrap(next.instructions)
        XCTAssertEqual(current.workspaceGoal,"Next workspace goal")
        XCTAssertEqual(current.assignment.prompt,"Next instruction"); XCTAssertEqual(current.assignment.templateVersion,2)
        XCTAssertEqual(current.assignment.role,.backend)
        XCTAssertEqual(current.assignment.templateID,graph.works[0].assignments[0].templateID)
        XCTAssertEqual(current.assignment.templateName,"Personal backend")
        XCTAssertEqual(board.snapshot.engine.runs[ticket.workID]?.history.last?.dispatched,[ticket],"Round history retains the actual dispatched prompt")
    }
    func testExclusiveOwnerPreventsAnotherControllerOverwritingLiveBoardState() throws {
        let (graph,directory,board,credentials) = try fixture()
        let message = try board.post(proposal(graph),credential:credentials[0],at:now)
        XCTAssertThrowsError(try CollaborationBoard(directory:directory,initialGraph:graph))
        XCTAssertEqual(try CollaborationBoardStorage(directory:directory).read()?.messages.last?.id,message.id)
        board.close()
        XCTAssertThrowsError(try board.messages(credentials[0]))
        let replacement = try CollaborationBoard(directory:directory,initialGraph:graph)
        XCTAssertEqual(replacement.snapshot.messages.last?.id,message.id)
    }
    func testSenderIsDerivedFromCapabilityAndCredentialsNeverEnterJournal() throws {
        let (graph,directory,board,credentials) = try fixture()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(proposal(graph))) as? [String:Any])
        json["sender"] = graph.members[1].id.uuidString
        let decoded = try JSONDecoder().decode(BoardPost.self,from:JSONSerialization.data(withJSONObject:json))
        let message = try board.post(decoded,credential:credentials[0],at:now)
        XCTAssertEqual(message.sender,graph.members[0].id)
        let forged = CollaborationBoard.Credential(channel:graph.id,memberID:graph.members[1].id,processIdentity:credentials[1].processIdentity,token:credentials[0].token)
        XCTAssertThrowsError(try board.post(proposal(graph),credential:forged,at:now))
        XCTAssertThrowsError(try board.post(proposal(graph),credential:credentials[2],at:now),"A channel member without a work assignment cannot impersonate a participant")
        let bytes = try String(contentsOf:directory.appendingPathComponent("board-state.json"),encoding:.utf8)
        for credential in credentials { XCTAssertFalse(bytes.contains(credential.token)) }
        let wrong = CollaborationBoard.Credential(channel:UUID(),memberID:credentials[0].memberID,processIdentity:credentials[0].processIdentity,token:credentials[0].token)
        XCTAssertThrowsError(try board.messages(wrong))
    }
    func testMessagePersistsBeforeReceiptsAndDetailIsPrivateImmutableAndScoped() throws {
        let (graph,directory,board,credentials) = try fixture()
        var request = proposal(graph); request.detail = String(repeating:"Long-context line\n",count:5000)
        request.audience = .members; request.recipients = [graph.members[1].id]
        let message = try board.post(request,credential:credentials[0],at:now)
        let stored = try XCTUnwrap(CollaborationBoardStorage(directory:directory).read())
        XCTAssertEqual(stored.messages,[message]); XCTAssertEqual(message.deliveries[graph.members[1].id],.queued)
        let details = try board.read(message.id,credential:credentials[1]); XCTAssertEqual(details.1,request.detail)
        XCTAssertTrue(try board.messages(credentials[2]).isEmpty)
        XCTAssertThrowsError(try board.read(message.id,credential:credentials[2]))
        let detailFile = directory.appendingPathComponent("detail-"+message.id.uuidString.lowercased()+".md")
        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath:detailFile.path)[.posixPermissions] as? NSNumber)
        XCTAssertEqual(mode.intValue & 0o777,0o600)
        XCTAssertFalse(try String(contentsOf:directory.appendingPathComponent("board-state.json"),encoding:.utf8).contains("Long-context line"))
        try board.delivered(message.id,to:graph.members[1].id)
        XCTAssertEqual(board.snapshot.messages[0].deliveries[graph.members[1].id],.delivered)
        try board.acknowledge(message.id,credential:credentials[1])
        try board.delivered(message.id,to:graph.members[1].id)
        XCTAssertEqual(board.snapshot.messages[0].deliveries[graph.members[1].id],.acknowledged)
        XCTAssertEqual(try board.post(request,credential:credentials[0],at:now.addingTimeInterval(10)).id,message.id)
        XCTAssertEqual(board.snapshot.messages.count,1)
        request.summary = "Changed content with reused ID"
        XCTAssertThrowsError(try board.post(request,credential:credentials[0],at:now))
        try Data("tampered".utf8).write(to:detailFile)
        XCTAssertThrowsError(try board.read(message.id,credential:credentials[1]))
    }
    func testNoticesRequireReadyMemberAndDoNotClaimUnrelatedWork() throws {
        let (graph,_,board,credentials) = try fixture()
        let id = graph.members[0].id, process = credentials[0].processIdentity
        func next(manual:Bool = false,sent:Set<CollaborationBoard.Notice> = []) throws -> CollaborationBoard.Notice? {
            try board.notice(member:id,process:process,manual:manual,alreadySent:sent,at:now)
        }
        XCTAssertNil(try next())
        let task = try XCTUnwrap(next(manual:true))
        guard case .task = task else { return XCTFail("Expected task") }
        XCTAssertEqual(board.snapshot.engine.runs.values.flatMap(\.tickets).map(\.memberID),[id])
        try board.setAutomatic(true)
        XCTAssertNil(try next(sent:[task]))
        var post = proposal(graph)
        post.audience = .members
        post.recipients = [id]
        let message = try board.post(post,credential:credentials[1],at:now)
        XCTAssertEqual(try next(sent:[task]),.message(message.id))
        XCTAssertNil(try next(sent:[task,.message(message.id)]))
        try board.setPaused(member:graph.members[0],paused:true,at:now)
        XCTAssertNil(try next(manual:true))
        try board.revoke(member:id)
        XCTAssertNil(try next())
    }
    func testInvalidTypedMessagesEvidenceAndRecipientsNeverAppend() throws {
        let (graph,_,board,credentials) = try fixture()
        var request = proposal(graph); request.summary = String(repeating:"x",count:201)
        XCTAssertThrowsError(try board.post(request,credential:credentials[0],at:now))
        request = proposal(graph); request.kind = .reject
        XCTAssertThrowsError(try board.post(request,credential:credentials[0],at:now))
        request = proposal(graph); request.evidence = [.init(kind:.code,location:"not-a-code-location")]
        XCTAssertThrowsError(try board.post(request,credential:credentials[0],at:now))
        request.evidence = [.init(kind:.message,location:UUID().uuidString)]
        XCTAssertThrowsError(try board.post(request,credential:credentials[0],at:now))
        request = proposal(graph); request.audience = .members; request.recipients = [UUID()]
        XCTAssertThrowsError(try board.post(request,credential:credentials[0],at:now))
        request = proposal(graph); request.detail = String(repeating:"x",count:256*1024+1)
        XCTAssertThrowsError(try board.post(request,credential:credentials[0],at:now))
        request = proposal(graph); request.result = .pass
        XCTAssertThrowsError(try board.post(request,credential:credentials[0],at:now),"A non-result message must not smuggle a passing outcome")
        XCTAssertTrue(board.snapshot.messages.isEmpty)
    }
    func testWriteFailureCannotReleaseTaskOrPublishMessageAndRemovesNewDetail() throws {
        let (graph,directory,board,credentials) = try fixture()
        let ticket = try XCTUnwrap(try board.claim(at:now).first),credential = try XCTUnwrap(credentials.first { $0.memberID == ticket.memberID })
        let old = board.snapshot,file = directory.appendingPathComponent("board-state.json"),backup = directory.appendingPathComponent("previous.json")
        try FileManager.default.moveItem(at:file,to:backup); try FileManager.default.createDirectory(at:file,withIntermediateDirectories:false)
        var request = proposal(graph); request.kind = .deliver; request.ticketID = ticket.id; request.detail = "A real delivery document"
        XCTAssertThrowsError(try board.post(request,credential:credential,at:now))
        XCTAssertEqual(board.snapshot,old)
        XCTAssertFalse(FileManager.default.fileExists(atPath:directory.appendingPathComponent("detail-"+request.id.uuidString.lowercased()+".md").path))
        try FileManager.default.removeItem(at:file); try FileManager.default.moveItem(at:backup,to:file)
        let message = try board.post(request,credential:credential,at:now)
        let saved = try XCTUnwrap(CollaborationBoardStorage(directory:directory).read())
        XCTAssertEqual(saved.messages.last?.id,message.id); XCTAssertEqual(saved.engine.runs[ticket.workID]?.phase,.passed)
    }
    func testReworkSkipsSupersededAndLateNotificationsButPreservesHistory() throws {
        var (graph,_,board,credentials) = try fixture()
        defer { board.close() }
        let recipient = credentials[2]
        func post(_ round: Int) throws -> BoardMessage {
            var request = proposal(graph)
            request.round = round
            request.audience = .all
            return try board.post(request,credential:credentials[0],at:now)
        }
        func notice() throws -> CollaborationBoard.Notice? {
            try board.notice(member:recipient.memberID,process:recipient.processIdentity,
                             manual:false,alreadySent:[],at:now)
        }
        try board.setAutomatic(true)
        let queued = try post(1)
        XCTAssertEqual(try notice(),.message(queued.id))
        var submitted=[UUID]()
        func submit(_ id:UUID) -> Bool {
            board.submitNotice(.message(id),member:recipient.memberID,process:recipient.processIdentity,
                               manual:false,at:now) { submitted.append(id); return true }
        }
        graph.works[0].goal = "Updated acceptance criteria"
        try board.updateGraph(graph)
        XCTAssertFalse(submit(queued.id))
        let late = try post(1)
        XCTAssertTrue(late.stale)
        XCTAssertNil(try notice())
        let current = try post(2)
        XCTAssertEqual(try notice(),.message(current.id))
        XCTAssertEqual(try board.messages(recipient).map(\.id),[queued.id,late.id,current.id])
        XCTAssertTrue(try board.acknowledge(queued.id,credential:recipient))
        XCTAssertTrue(try board.acknowledge(late.id,credential:recipient))
        XCTAssertEqual(try notice(),.message(current.id))
        XCTAssertFalse(submit(late.id))
        XCTAssertTrue(submit(current.id))
        XCTAssertTrue(try board.acknowledge(current.id,credential:recipient))
        XCTAssertFalse(submit(current.id))
        XCTAssertEqual(submitted,[current.id])
    }

    func testOldRoundIsRecordedButCannotAdvanceCurrentWorkAndCurrentResultNeedsExactTicket() throws {
        var (graph,_,board,credentials) = try fixture()
        let ticket = try XCTUnwrap(try board.claim(at:now).first),credential = try XCTUnwrap(credentials.first { $0.memberID == ticket.memberID })
        graph.works[0].goal = "New requirements"; try board.updateGraph(graph)
        var request = proposal(graph); request.kind = .deliver; request.ticketID = ticket.id
        let stale = try board.post(request,credential:credential,at:now)
        let oldRequest=request
        XCTAssertTrue(stale.stale); XCTAssertNotEqual(board.snapshot.engine.runs[ticket.workID]?.phase,.passed)
        request.id = UUID(); request.round = 2
        XCTAssertThrowsError(try board.post(request,credential:credential,at:now))
        let current = try XCTUnwrap(try board.claim(at:now).first)
        XCTAssertEqual(current.memberID,ticket.memberID); request.ticketID = current.id
        let beforeRetry=board.snapshot
        XCTAssertEqual(try board.post(oldRequest,credential:credential,at:now.addingTimeInterval(1)),stale)
        XCTAssertEqual(board.snapshot,beforeRetry)
        XCTAssertEqual(board.snapshot.engine.runs[ticket.workID]?.tickets.first,current)
        _ = try board.post(request,credential:credential,at:now)
        XCTAssertEqual(board.snapshot.engine.runs[ticket.workID]?.phase,.passed)
        XCTAssertEqual(board.snapshot.messages.count,2)
    }
    func testRestartRetainsCooldownAndQueueButRevokesTokensAndProcessClaims() throws {
        let (graph,directory,board,credentials) = try fixture()
        _ = try board.claim(at:now)
        let message = try board.post(proposal(graph),credential:credentials[0],at:now)
        try board.rateLimit(member:graph.members[0].id,event:.init(id:"actual-event",at:now,source:.structured,retryAfter:120))
        board.close()
        let restarted = try CollaborationBoard(directory:directory,initialGraph:graph)
        XCTAssertEqual(restarted.snapshot.messages.first?.id,message.id)
        XCTAssertEqual(restarted.snapshot.availability[graph.members[0].id]?.cooldown.availableAt,now.addingTimeInterval(120))
        XCTAssertTrue(restarted.snapshot.engine.runs.values.allSatisfy { $0.tickets.isEmpty })
        XCTAssertTrue(try restarted.claim(at:now.addingTimeInterval(200)).isEmpty)
        XCTAssertThrowsError(try restarted.messages(credentials[0]))
        let new = try restarted.register(member:graph.members[0].id,process:UUID()); try restarted.hello(new)
        XCTAssertFalse(restarted.snapshot.availability[graph.members[0].id]?.canReceive(at:now.addingTimeInterval(200)) ?? true)
    }
    func testRateLimitHandoffRejectsLateDeliveryAfterRecovery() throws {
        var (graph,_,board,credentials) = try fixture()
        graph.works[0].concurrency = 1
        try board.updateGraph(graph)
        let first = try XCTUnwrap(try board.claim(at:now).first)
        let primary = try XCTUnwrap(credentials.first { $0.memberID == first.memberID })
        try board.rateLimit(member:first.memberID,event:.init(id:"quota",at:now,source:.structured,retryAfter:10))
        let replacement = try XCTUnwrap(try board.claim(at:now).first)
        let backup = try XCTUnwrap(credentials.first { $0.memberID == replacement.memberID })
        XCTAssertNotEqual(first.memberID,replacement.memberID)
        XCTAssertEqual(first.workID,replacement.workID)
        XCTAssertEqual(first.round,replacement.round)
        let recovered = now.addingTimeInterval(11)
        XCTAssertTrue(try board.claim(at:recovered).isEmpty)
        var delivery = proposal(graph)
        delivery.kind = .deliver
        delivery.ticketID = first.id
        XCTAssertThrowsError(try board.post(delivery,credential:primary,at:recovered)) {
            XCTAssertEqual($0 as? CollaborationError,.staleRound)
        }
        let run = try XCTUnwrap(board.snapshot.engine.runs[first.workID])
        XCTAssertEqual(run.tickets,[replacement])
        XCTAssertTrue(run.failures.isEmpty)
        XCTAssertEqual(run.dispatched,[first,replacement])
        delivery.id = UUID()
        delivery.ticketID = replacement.id
        _ = try board.post(delivery,credential:backup,at:recovered)
        XCTAssertEqual(board.snapshot.engine.runs[first.workID]?.phase,.passed)
    }
    func testAutomaticScheduleIssuesTicketsOnlyWhenAutomaticModeIsEnabled() throws {
        var (graph,_,board,_) = try fixture()
        defer { board.close() }
        graph.works[0].assignments=[.init(memberID:graph.members[0].id)]
        try board.updateGraph(graph)
        XCTAssertTrue(try board.advanceAutomaticSchedule(at:now).isEmpty)
        XCTAssertTrue(board.snapshot.engine.runs.values.allSatisfy { $0.tickets.isEmpty })
        try board.setAutomatic(true)
        let tickets = try board.advanceAutomaticSchedule(at:now)
        XCTAssertEqual(tickets.map(\.memberID),[graph.members[0].id])
        XCTAssertEqual(board.snapshot.engine.runs[graph.works[0].id]?.tickets,tickets)
        XCTAssertTrue(try board.advanceAutomaticSchedule(at:now).isEmpty)
    }
    func testAutomaticScheduleNeverIssuesTicketsToRemoteMembers() throws {
        var (graph,_,board,_) = try fixture()
        defer { board.close() }
        graph.members[0].binding = .init(tabID:UUID(),paneID:UUID(),hostID:"remote-fixture")
        graph.works[0].assignments=[.init(memberID:graph.members[0].id)]
        try board.updateGraph(graph)
        try board.setAutomatic(true)
        XCTAssertTrue(try board.advanceAutomaticSchedule(at:now).isEmpty)
        XCTAssertTrue(board.snapshot.engine.runs.values.allSatisfy { $0.tickets.isEmpty })
    }
    func testAutomaticFanInUnlocksDownstreamWhenLastUpstreamPasses() throws {
        var (graph,_,board,credentials) = try fixture()
        defer { board.close() }
        let ids = graph.members.map(\.id),sourceA = graph.works[0].id
        graph.works[0].assignments=[.init(memberID:ids[0])]
        var sourceB = CollaborationGraph.Work(name:"Source B"),merged = CollaborationGraph.Work(name:"Merge")
        sourceB.assignments=[.init(memberID:ids[1])]; merged.assignments=[.init(memberID:ids[2])]
        graph.works.append(contentsOf:[sourceB,merged])
        graph.edges=[.init(from:sourceA,to:merged.id),.init(from:sourceB.id,to:merged.id)]
        try board.updateGraph(graph); try board.setAutomatic(true)
        let upstream = try board.advanceAutomaticSchedule(at:now)
        XCTAssertEqual(Set(upstream.map(\.workID)),Set([sourceA,sourceB.id]))
        func deliver(_ ticket:CollaborationEngine.Ticket) throws {
            let credential = try XCTUnwrap(credentials.first { $0.memberID == ticket.memberID })
            var post = BoardPost(channel:graph.id,workID:ticket.workID,round:ticket.round,kind:.deliver,summary:"Upstream complete")
            post.ticketID = ticket.id
            _ = try board.post(post,credential:credential,at:now)
        }
        try deliver(try XCTUnwrap(upstream.first { $0.workID == sourceA }))
        XCTAssertEqual(board.snapshot.engine.runs[merged.id]?.phase,.waiting)
        XCTAssertTrue(try board.advanceAutomaticSchedule(at:now).isEmpty,"One passed upstream must not open a fan-in ticket")
        try deliver(try XCTUnwrap(upstream.first { $0.workID == sourceB.id }))
        let downstream = try board.advanceAutomaticSchedule(at:now)
        XCTAssertEqual(downstream.map(\.workID),[merged.id])
        XCTAssertEqual(downstream.map(\.memberID),[ids[2]])
    }
    func testCompletedUpstreamResultSurvivesRestartAndDownstreamInputRemainsPending() throws {
        var (graph,directory,board,credentials) = try fixture()
        graph.works[0].assignments=[.init(memberID:graph.members[0].id)]
        var review = CollaborationGraph.Work(name:"Check",kind:.review)
        review.assignments=[.init(memberID:graph.members[1].id)]
        graph.works.append(review); graph.edges=[.init(from:graph.works[0].id,to:review.id)]
        try board.updateGraph(graph)
        let ticket = try XCTUnwrap(try board.claim(at:now).first)
        var delivery = BoardPost(channel:graph.id,workID:ticket.workID,round:ticket.round,kind:.deliver,summary:"Accepted upstream")
        delivery.id = UUID(); delivery.ticketID = ticket.id
        delivery.audience = .members; delivery.recipients = [graph.members[1].id]
        _ = try board.post(delivery,credential:credentials[0],at:now)
        board.close()
        let restarted = try CollaborationBoard(directory:directory,initialGraph:graph)
        let reviewer = try bind(restarted,member:graph.members[1].id)
        _ = try restarted.claim(at:now)
        XCTAssertEqual(restarted.snapshot.engine.runs[graph.works[0].id]?.phase,.passed,"A completed delivery cannot disappear merely because the board restarted")
        XCTAssertEqual(try restarted.messages(reviewer).map(\.id),[delivery.id])
        XCTAssertTrue(try restarted.acknowledge(delivery.id,credential:reviewer))
    }
    func testDeliveredUnacknowledgedMessageSurvivesRestartForPendingAndNotice() throws {
        let (graph,directory,board,credentials) = try fixture()
        let recipientID = graph.members[2].id
        var post = proposal(graph)
        post.audience = .members; post.recipients = [recipientID]
        let message = try board.post(post,credential:credentials[0],at:now)
        try board.delivered(message.id,to:recipientID); try board.setAutomatic(true)
        board.close()
        let restarted = try CollaborationBoard(directory:directory,initialGraph:graph)
        XCTAssertEqual(restarted.snapshot.messages.first?.deliveries[recipientID],.delivered)
        let recipient = try bind(restarted,member:recipientID)
        let notice = try restarted.notice(member:recipient.memberID,process:recipient.processIdentity,manual:false,alreadySent:[],at:now)
        XCTAssertEqual(notice,.message(message.id),"Delivery to the PTY alone is not acknowledgement; a reconnecting member must be able to recover it")
        XCTAssertTrue(try restarted.acknowledge(message.id,credential:recipient))
        XCTAssertNil(try restarted.notice(member:recipient.memberID,process:recipient.processIdentity,manual:false,alreadySent:[],at:now))
    }
    func testCompletedTurnResetsOnlyBackoffForCurrentProcess() throws {
        let (graph,_,board,_) = try fixture()
        let id = graph.members[0].id
        let process = try XCTUnwrap(board.snapshot.availability[id]?.processIdentity)
        try board.rateLimit(member:id,event:.init(id:"limit",at:now,source:.structured,retryAfter:120))
        let later = now.addingTimeInterval(10)
        try board.completedTurn(member:id,process:UUID(),at:later)
        try board.completedTurn(member:id,process:process,at:now)
        XCTAssertEqual(board.snapshot.availability[id]?.cooldown.backoffLevel,1)
        try board.completedTurn(member:id,process:process,at:later)
        try board.rateLimit(member:id,event:.init(id:"late",at:now.addingTimeInterval(5),source:.log,retryAfter:900))
        XCTAssertEqual(board.snapshot.availability[id]?.cooldown.backoffLevel,0)
        XCTAssertEqual(board.snapshot.availability[id]?.cooldown.availableAt,now.addingTimeInterval(120))
    }
    func testRebindingMemberRevokesOldCapabilityWithoutClosingOrRenamingTheMember() throws {
        var (graph,_,board,credentials) = try fixture()
        let id = graph.members[0].id
        graph.members[0].binding = .init(tabID:UUID(),paneID:UUID(),hostID:"another-remote")
        try board.updateGraph(graph)
        XCTAssertThrowsError(try board.hello(credentials[0]))
        XCTAssertFalse(board.snapshot.availability[id]?.agentVerified ?? true)
        XCTAssertEqual(board.snapshot.engine.graph.members[0].name,"Member 0")
    }
    func testStorageRejectsSymlinksAndNonPrivateStateFiles() throws {
        let (graph,directory,_,_) = try fixture(),file = directory.appendingPathComponent("board-state.json"),other = directory.appendingPathComponent("other.json")
        let bytes = try Data(contentsOf:file)
        try FileManager.default.moveItem(at:file,to:other)
        try FileManager.default.createSymbolicLink(at:file,withDestinationURL:other)
        XCTAssertThrowsError(try CollaborationBoard(directory:directory,initialGraph:graph))
        XCTAssertEqual(try Data(contentsOf:other),bytes)
        try FileManager.default.removeItem(at:file); try FileManager.default.moveItem(at:other,to:file)
        try FileManager.default.setAttributes([.posixPermissions:0o644],ofItemAtPath:file.path)
        XCTAssertThrowsError(try CollaborationBoard(directory:directory,initialGraph:graph))
    }
}
