import Foundation
import XCTest
@testable import HarborKit

final class CollaborationEngineTests:XCTestCase {
    private let now = Date(timeIntervalSince1970:1_800_000_000)
    private func ready() -> AgentAvailability {
        var state = AgentAvailability(); state.connected = true; state.agentVerified = true
        state.contractAcknowledged = true; state.processIdentity = UUID(); state.input = .idle; return state
    }
    private func availability(_ graph:CollaborationGraph) -> [UUID:AgentAvailability] {
        Dictionary(uniqueKeysWithValues:graph.members.map { ($0.id,ready()) })
    }
    func testFirstStandbyBindingPreservesRoundButReplacementInvalidatesDownstream() throws {
        var graph=CollaborationGraph()
        graph.members=[.init(name:"Primary"),.init(name:"Standby")]
        graph.members[0].binding = .init(tabID:UUID(),paneID:UUID())
        var work=CollaborationGraph.Work(name:"Delivery")
        work.assignments=graph.members.map { .init(memberID:$0.id) }
        let next=CollaborationGraph.Work(name:"Next")
        graph.works=[work,next]
        graph.edges=[.init(from:work.id,to:next.id)]
        var engine=try CollaborationEngine(graph:graph)
        let tickets=try engine.claim(availability:[graph.members[0].id:ready()],at:now)
        XCTAssertEqual(tickets.count,1)
        let original=engine.runs
        graph.members[1].binding = .init(tabID:UUID(),paneID:UUID())
        try engine.updateGraph(graph)
        XCTAssertEqual(engine.runs,original)
        for unbind in [false,true] {
            let previous=engine.runs
            graph.members[1].binding = unbind ? nil : .init(tabID:UUID(),paneID:UUID())
            try engine.updateGraph(graph)
            for id in [work.id,next.id] {
                XCTAssertEqual(engine.runs[id]?.round,try XCTUnwrap(previous[id]).round+1)
                XCTAssertTrue(engine.runs[id]?.tickets.isEmpty == true)
            }
        }
    }

    private func reviewGraph(count:Int,judges:Int) throws -> CollaborationGraph {
        var graph = CollaborationGraph()
        var review = CollaborationGraph.Work(name:"Review",kind:.review)
        review.concurrency = 2; review.policy = .majority
        let target = CollaborationGraph.Work(name:"Implementation")
        review.reworkTarget = target.id
        for i in 0..<(count+judges) {
            let member = CollaborationGraph.Member(name:"Member \(i)"); graph.members.append(member)
            review.assignments.append(.init(memberID:member.id,duty:i<count ? .participant : .onDemand))
        }
        graph.works = [review,target]; try graph.validate(); return graph
    }
    private func complete(_ ticket:CollaborationEngine.Ticket,_ verdict:CollaborationEngine.Verdict,engine:inout CollaborationEngine,judge:Bool = false,target:UUID? = nil) throws {
        try engine.submit(.init(memberID:ticket.memberID,verdict:verdict,evidence:verdict == .pass ? [] : ["docs/spec.md#acceptance"],responsibleWork:target),ticket:ticket,adjudication:judge)
    }
    func testCooldownUsesLatestExplicitWindowAndIgnoresDuplicateAndOutOfOrderEvents() throws {
        var cooldown = AgentCooldown()
        let event = AgentRateLimitEvent(id:"event-1",at:now,source:.structured,resetTimes:[now.addingTimeInterval(100),now.addingTimeInterval(300)],retryAfter:200)
        XCTAssertTrue(cooldown.observe(event)); XCTAssertEqual(cooldown.availableAt,now.addingTimeInterval(300)); XCTAssertFalse(cooldown.estimated)
        XCTAssertFalse(cooldown.observe(event,estimate:18000))
        XCTAssertFalse(cooldown.observe(.init(id:"late-old",at:now.addingTimeInterval(-10),source:.log,retryAfter:99999)))
        XCTAssertEqual(cooldown.last429At,now)
        XCTAssertTrue(cooldown.observe(.init(id:"event-2",at:now.addingTimeInterval(20),source:.terminal,retryAfter:400)))
        let restored = try JSONDecoder().decode(AgentCooldown.self,from:JSONEncoder().encode(cooldown))
        XCTAssertTrue(restored.active(at:now.addingTimeInterval(419))); XCTAssertFalse(restored.active(at:now.addingTimeInterval(420)))
        var state = ready(); state.cooldown = restored; state.paused = true
        XCTAssertFalse(state.canReceive(at:now.addingTimeInterval(500)))
        state.paused = false; state.connected = false; XCTAssertFalse(state.canReceive(at:now.addingTimeInterval(500)))
        state.connected = true; state.input = .permission; XCTAssertFalse(state.canReceive(at:now.addingTimeInterval(500)))
        state.input = .idle; XCTAssertTrue(state.canReceive(at:now.addingTimeInterval(500)))
    }
    func testEstimatedBackoffIsBoundedAndSuccessResetsOnlyNewerObservations() {
        var cooldown = AgentCooldown()
        for i in 0..<10 {
            let at = now.addingTimeInterval(Double(i))
            XCTAssertTrue(cooldown.observe(.init(id:"\(i)",at:at,source:.log)))
            XCTAssertEqual(cooldown.availableAt?.timeIntervalSince(at),min(3600,60*pow(2,Double(min(i,6)))))
            XCTAssertTrue(cooldown.estimated)
        }
        cooldown.successfulRequest(at:now); XCTAssertGreaterThan(cooldown.backoffLevel,0)
        cooldown.successfulRequest(at:now.addingTimeInterval(20))
        XCTAssertTrue(cooldown.observe(.init(id:"after-success",at:now.addingTimeInterval(21),source:.log)))
        XCTAssertEqual(cooldown.availableAt,now.addingTimeInterval(81))
        XCTAssertTrue(cooldown.observe(.init(id:"custom-week",at:now.addingTimeInterval(30),source:.log),estimate:604800))
        XCTAssertEqual(cooldown.availableAt,now.addingTimeInterval(604830))
    }
    func testLateRateLimitAfterSuccessCannotReopenCooldownAcrossRestart() throws {
        var cooldown = AgentCooldown()
        cooldown.successfulRequest(at:now)
        cooldown.successfulRequest(at:now.addingTimeInterval(-5))
        cooldown = try JSONDecoder().decode(AgentCooldown.self,from:JSONEncoder().encode(cooldown))
        XCTAssertFalse(cooldown.observe(.init(id:"late",at:now.addingTimeInterval(-1),source:.log,retryAfter:300)))
        XCTAssertNil(cooldown.availableAt)
        XCTAssertTrue(cooldown.observe(.init(id:"current",at:now,source:.structured)))
        cooldown.successfulRequest(at:now)
        XCTAssertEqual(cooldown.backoffLevel,1)
        XCTAssertEqual(cooldown.availableAt,now.addingTimeInterval(60))
    }
    func testSimultaneousRateLimitsMergeAcrossRestartInEitherOrder() throws {
        let events = [
            AgentRateLimitEvent(id:"estimated",at:now,source:.terminal),
            AgentRateLimitEvent(id:"long",at:now,source:.structured,retryAfter:45),
            AgentRateLimitEvent(id:"short",at:now,source:.log,resetTimes:[now.addingTimeInterval(10)])
        ]
        for order in [events,Array(events.reversed())] {
            var cooldown = AgentCooldown()
            for event in order {
                XCTAssertTrue(cooldown.observe(event))
                cooldown = try JSONDecoder().decode(AgentCooldown.self,from:JSONEncoder().encode(cooldown))
                XCTAssertFalse(cooldown.observe(event))
            }
            XCTAssertEqual(cooldown.backoffLevel,1)
            XCTAssertEqual(cooldown.source,.structured)
            XCTAssertFalse(cooldown.estimated)
            XCTAssertEqual(cooldown.availableAt,now.addingTimeInterval(45))
            XCTAssertTrue(cooldown.observe(.init(id:"new",at:now.addingTimeInterval(1),source:.log,retryAfter:5)))
            XCTAssertEqual(cooldown.availableAt,now.addingTimeInterval(6))
        }
    }
    func testReviewBatchesWaitForEveryReviewerAndEveryInvitedJudge() throws {
        let graph = try reviewGraph(count:5,judges:3),id = graph.works[0].id
        var engine = try CollaborationEngine(graph:graph); let states = availability(graph)
        for batch in 0..<3 {
            let tickets = try engine.claim(availability:states,at:now).filter { $0.workID == id }
            XCTAssertEqual(tickets.count,batch<2 ? 2 : 1)
            for ticket in tickets { try complete(ticket,batch == 2 ? .fail : .pass,engine:&engine) }
            XCTAssertNotEqual(engine.runs[id]?.phase,.passed)
        }
        XCTAssertEqual(engine.runs[id]?.results.count,5)
        let judges = try engine.claim(availability:states,at:now).filter { $0.workID == id }
        XCTAssertEqual(judges.count,3)
        try complete(judges[0],.pass,engine:&engine,judge:true)
        try complete(judges[1],.fail,engine:&engine,judge:true)
        XCTAssertEqual(engine.runs[id]?.phase,.adjudication)
        try complete(judges[2],.pass,engine:&engine,judge:true)
        XCTAssertEqual(engine.runs[id]?.phase,.passed)
        XCTAssertEqual(engine.runs[id]?.results.filter { $0.verdict == .fail }.count,1,"Dissent stays recorded")
    }
    func testManualInvitationDoesNotConsumePrimaryReviewConcurrencyOrDuplicateTickets() throws {
        let graph=try reviewGraph(count:4,judges:3),id=graph.works[0].id
        var engine=try CollaborationEngine(graph:graph),states=availability(graph)
        let primary=try engine.claim(availability:states,at:now).filter { $0.workID==id };XCTAssertEqual(primary.count,2)
        let paused=graph.works[0].assignments.first { $0.duty == .onDemand }!.memberID;states[paused]?.paused=true
        try engine.invite(id)
        let invited=try engine.claim(availability:states,at:now).filter { $0.workID==id };XCTAssertEqual(invited.count,2)
        XCTAssertTrue(invited.allSatisfy { ticket in graph.works[0].assignments.contains { $0.memberID==ticket.memberID && $0.duty == .onDemand } })
        XCTAssertTrue(primary.allSatisfy { engine.runs[id]?.tickets.contains($0)==true })
        XCTAssertTrue(try engine.claim(availability:states,at:now).isEmpty)
        states[paused]?.paused=false
        let recovered=try engine.claim(availability:states,at:now).filter { $0.workID==id };XCTAssertEqual(recovered.count,1);XCTAssertEqual(recovered.first?.memberID,paused)
        for ticket in invited+recovered { try complete(ticket,.pass,engine:&engine,judge:true) }
        XCTAssertNotEqual(engine.runs[id]?.phase,.passed,"Assistance is not a substitute for primary results")
        try complete(primary[0],.pass,engine:&engine)
        let next=try engine.claim(availability:states,at:now).filter { $0.workID==id };XCTAssertEqual(next.count,1)
        let participantIDs=Set(graph.works[0].assignments.filter { $0.duty == .participant }.map(\.memberID))
        XCTAssertEqual(engine.runs[id]?.tickets.filter { participantIDs.contains($0.memberID) }.count,2)
    }
    func testAllFailedNeverInvitesJudgesAndMixedTieRequiresHuman() throws {
        let graph = try reviewGraph(count:4,judges:2),work = graph.works[0],participants = work.assignments.filter { $0.duty == .participant },judges = work.assignments.filter { $0.duty == .onDemand }
        var run = CollaborationEngine.Run()
        run.results = participants.map { .init(memberID:$0.memberID,verdict:.fail,evidence:["spec#1"]) }
        run.verdicts = judges.map { .init(memberID:$0.memberID,verdict:.pass) }
        XCTAssertEqual(CollaborationEngine.decision(work:work,run:run),.rework([graph.works[1].id]))
        run.results[0] = .init(memberID:participants[0].memberID,verdict:.pass)
        run.verdicts[1] = .init(memberID:judges[1].memberID,verdict:.fail,evidence:["spec#2"])
        XCTAssertEqual(CollaborationEngine.decision(work:work,run:run),.human(.tie))
        var unanimous = work; unanimous.policy = .unanimous
        XCTAssertEqual(CollaborationEngine.decision(work:unanimous,run:run),.human(.disagreement))
        unanimous.policy = .human
        XCTAssertEqual(CollaborationEngine.decision(work:unanimous,run:run),.human(.policy))
        run.results[0] = .init(memberID:participants[0].memberID,verdict:.fail,evidence:["spec#blocker"],blocker:true)
        XCTAssertEqual(CollaborationEngine.decision(work:work,run:run),.human(.blocker))
    }
    func testEarlyJudgeBlockerRevokesOtherVotesUntilHumanDecision() throws {
        let graph = try reviewGraph(count:2,judges:2), id = graph.works[0].id
        var engine = try CollaborationEngine(graph:graph)
        let states = availability(graph)
        let primary = try engine.claim(availability:states,at:now).filter { $0.workID == id }
        try complete(primary[0],.pass,engine:&engine)
        try complete(primary[1],.fail,engine:&engine)
        let judges = try engine.claim(availability:states,at:now).filter { $0.workID == id }
        let first = try XCTUnwrap(judges.first)
        let other = try XCTUnwrap(judges.dropFirst().first)
        try engine.submit(.init(memberID:first.memberID,verdict:.fail,evidence:["review.md"],blocker:true),
                          ticket:first,adjudication:true)
        XCTAssertEqual(engine.runs[id]?.humanReason,.blocker)
        XCTAssertTrue(engine.runs[id]?.tickets.isEmpty == true)
        XCTAssertThrowsError(try complete(other,.pass,engine:&engine,judge:true))
        XCTAssertThrowsError(try engine.invite(id))
        XCTAssertEqual(engine.runs[id]?.phase,.human)
        try engine.humanDecision(id,pass:true,reason:"Reviewed evidence")
        XCTAssertEqual(engine.runs[id]?.phase,.passed)
    }

    func testJudgeBlockerRequiresHumanDecisionDespitePassingMajority() throws {
        let graph = try reviewGraph(count:2,judges:3), id = graph.works[0].id
        var engine = try CollaborationEngine(graph:graph)
        let states = availability(graph)
        let primary = try engine.claim(availability:states,at:now).filter { $0.workID == id }
        try complete(primary[0],.pass,engine:&engine)
        try complete(primary[1],.fail,engine:&engine)
        let judges = try engine.claim(availability:states,at:now).filter { $0.workID == id }
        XCTAssertEqual(judges.count,3)
        for judge in judges.prefix(2) { try complete(judge,.pass,engine:&engine,judge:true) }
        let last = try XCTUnwrap(judges.last)
        try engine.submit(.init(memberID:last.memberID,verdict:.fail,evidence:["review.md"],blocker:true),
                          ticket:last,adjudication:true)
        XCTAssertEqual(engine.runs[id]?.phase,.human)
        XCTAssertEqual(engine.runs[id]?.humanReason,.blocker)
        XCTAssertTrue(try engine.claim(availability:states,at:now).isEmpty)
        XCTAssertEqual(engine.runs[id]?.verdicts.count,3)
    }

    func testAssistanceCannotPassABlockedReviewUntilPrimarySubmitsAgain() throws {
        let graph = try reviewGraph(count:1,judges:2),id = graph.works[0].id
        var engine = try CollaborationEngine(graph:graph); let states = availability(graph)
        let ticket = try XCTUnwrap(try engine.claim(availability:states,at:now).first { $0.workID == id })
        try complete(ticket,.blocked,engine:&engine)
        let judges = try engine.claim(availability:states,at:now).filter { $0.workID == id }
        XCTAssertEqual(judges.count,2)
        for judge in judges { try complete(judge,.pass,engine:&engine,judge:true) }
        XCTAssertEqual(engine.runs[id]?.phase,.blocked)
        let retry = try XCTUnwrap(try engine.claim(availability:states,at:now).first { $0.workID == id })
        XCTAssertEqual(retry.memberID,ticket.memberID)
        try complete(retry,.pass,engine:&engine)
        XCTAssertEqual(engine.runs[id]?.phase,.passed)
    }
    func testAssistanceVotesCannotApproveNewPrimaryResultsFromAnotherContext() throws {
        let graph=try reviewGraph(count:2,judges:2),id=graph.works[0].id
        var engine=try CollaborationEngine(graph:graph);let states=availability(graph)
        let primary=try engine.claim(availability:states,at:now).filter { $0.workID==id };XCTAssertEqual(primary.count,2)
        try complete(primary[0],.blocked,engine:&engine)
        let assistance=try engine.claim(availability:states,at:now).filter { $0.workID==id };XCTAssertEqual(assistance.count,2)
        for ticket in assistance { try complete(ticket,.pass,engine:&engine,judge:true) }
        let retry=try XCTUnwrap(try engine.claim(availability:states,at:now).first { $0.workID==id })
        try complete(primary[1],.fail,engine:&engine)
        try complete(retry,.pass,engine:&engine)
        XCTAssertEqual(engine.runs[id]?.phase,.adjudication,"Earlier assistance cannot silently decide the new mixed review")
        XCTAssertTrue(engine.runs[id]?.verdicts.isEmpty==true)
        let fresh=try engine.claim(availability:states,at:now).filter { $0.workID==id };XCTAssertEqual(fresh.count,2)
        for old in assistance { XCTAssertThrowsError(try complete(old,.pass,engine:&engine,judge:true)) }
        if fresh.count==2 {
            try complete(fresh[0],.pass,engine:&engine,judge:true);try complete(fresh[1],.fail,engine:&engine,judge:true)
            XCTAssertEqual(engine.runs[id]?.phase,.human);XCTAssertEqual(engine.runs[id]?.humanReason,.tie)
        }
    }
    func testChangedPrimaryEvidenceRevokesPendingAssistanceTickets() throws {
        let graph=try reviewGraph(count:2,judges:2),id=graph.works[0].id
        var engine=try CollaborationEngine(graph:graph);let states=availability(graph)
        let primary=try engine.claim(availability:states,at:now).filter { $0.workID==id }
        try complete(primary[0],.blocked,engine:&engine)
        let old=try engine.claim(availability:states,at:now).filter { $0.workID==id };XCTAssertEqual(old.count,2)
        try complete(primary[1],.fail,engine:&engine)
        for ticket in old { XCTAssertThrowsError(try complete(ticket,.pass,engine:&engine,judge:true)) }
        let current=try engine.claim(availability:states,at:now).filter { $0.workID==id };XCTAssertEqual(current.count,2)
        XCTAssertTrue(Set(current.map(\.id)).isDisjoint(with:old.map(\.id)))
        XCTAssertNotEqual(engine.runs[id]?.phase,.passed);XCTAssertEqual(engine.runs[id]?.results.count,2)
    }
    func testAssignmentPhaseTracksLiveTicketsBetweenReviewBatches() throws {
        let graph = try reviewGraph(count:3,judges:0), id = graph.works[0].id
        var engine = try CollaborationEngine(graph:graph), states = availability(graph)
        let first = try engine.claim(availability:states,at:now)
        XCTAssertEqual(first.count,2)
        states[first[0].memberID]?.connected = false
        engine.reconcile(availability:states,at:now)
        XCTAssertEqual(engine.runs[id]?.phase,.running)
        try complete(first[1],.pass,engine:&engine)
        XCTAssertEqual(engine.runs[id]?.phase,.waiting)
        let next = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
        XCTAssertEqual(engine.runs[id]?.phase,.running)
        engine.release(next)
        XCTAssertEqual(engine.runs[id]?.phase,.waiting)
        XCTAssertEqual(engine.runs[id]?.results.count,1)
        XCTAssertEqual(engine.runs[id]?.dispatched?.count,3)
    }
    func test429ReplacementDoesNotCountFailureOrStealBackAndStaleTicketCannotFinish() throws {
        var graph = CollaborationGraph()
        graph.members = [.init(name:"First"),.init(name:"Second")]
        var work = CollaborationGraph.Work(name:"Implementation"); work.assignments = graph.members.map { .init(memberID:$0.id) }; graph.works = [work]
        var engine = try CollaborationEngine(graph:graph),states = availability(graph)
        let original = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
        states[original.memberID]?.cooldown.observe(.init(id:"actual-429",at:now,source:.structured,retryAfter:60))
        engine.reconcile(availability:states,at:now)
        XCTAssertEqual(engine.runs[work.id]?.phase,.waiting)
        let replacement = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
        XCTAssertNotEqual(original.memberID,replacement.memberID)
        XCTAssertTrue(engine.runs[work.id]?.failures.isEmpty == true)
        XCTAssertTrue(try engine.claim(availability:states,at:now.addingTimeInterval(61)).isEmpty)
        XCTAssertThrowsError(try complete(original,.pass,engine:&engine))
        try complete(replacement,.pass,engine:&engine)
        XCTAssertEqual(engine.runs[work.id]?.phase,.passed)
    }
    func testReplacementResolvesBlockedDelivery() throws {
        let graph = try repairGraph(), work = graph.works[0].id
        var engine = try CollaborationEngine(graph:graph), states = availability(graph)
        let original = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
        try complete(original,.blocked,engine:&engine)
        XCTAssertEqual(engine.runs[work]?.phase,.blocked)
        states[original.memberID]?.connected = false
        let substitute = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
        XCTAssertNotEqual(substitute.memberID,original.memberID)
        try complete(substitute,.pass,engine:&engine)
        XCTAssertEqual(engine.runs[work]?.phase,.passed)
        XCTAssertEqual(engine.runs[work]?.results.map(\.memberID),[substitute.memberID])
        XCTAssertEqual(engine.runs[work]?.dispatched?.map(\.id),[original.id,substitute.id])
    }
    func testParallelDeliveryWaitsForAnActualReplacement() throws {
        for kind in [CollaborationGraph.WorkKind.execution, .audit] {
            var graph = try repairGraph()
            graph.works[0].kind = kind
            graph.works[0].concurrency = 2
            let backup = CollaborationGraph.Member(name:"Backup")
            graph.members.append(backup)
            graph.works[0].assignments.append(.init(memberID:backup.id))
            var engine = try CollaborationEngine(graph:graph), states = availability(graph)
            let work = graph.works[0].id
            let tickets = try engine.claim(availability:states,at:now)
            XCTAssertEqual(tickets.count,2)
            states[tickets[0].memberID]?.connected = false
            states[backup.id]?.paused = true
            XCTAssertTrue(try engine.claim(availability:states,at:now).isEmpty)
            try complete(tickets[1],.pass,engine:&engine)
            XCTAssertEqual(engine.runs[work]?.phase,.waiting)
            states[backup.id]?.paused = false
            let next = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
            XCTAssertEqual(next.memberID,backup.id)
            XCTAssertEqual(next.workID,work)
            XCTAssertThrowsError(try complete(tickets[0],.pass,engine:&engine))
            try complete(next,.pass,engine:&engine)
            XCTAssertEqual(engine.runs[work]?.phase,.passed)
            XCTAssertEqual(Set(engine.runs[work]?.executors ?? []),[tickets[1].memberID,backup.id])
        }
    }
    private func repairGraph() throws -> CollaborationGraph {
        var graph = CollaborationGraph()
        graph.members = [.init(name:"First"),.init(name:"Second"),.init(name:"Reviewer")]
        var work = CollaborationGraph.Work(name:"Implementation"),review = CollaborationGraph.Work(name:"Review",kind:.review)
        work.assignments = graph.members.prefix(2).map { .init(memberID:$0.id) }
        review.assignments = [.init(memberID:graph.members[2].id)]; review.reworkTarget = work.id
        graph.works = [work,review]; graph.edges = [.init(from:work.id,to:review.id)]; try graph.validate(); return graph
    }
    func testThreeFailedRepairsReplaceExecutorThenAllExhaustedEscalates() throws {
        let graph = try repairGraph(),id = graph.works[0].id,review = graph.works[1].id
        var engine = try CollaborationEngine(graph:graph); let states = availability(graph)
        for attempt in 0..<6 {
            let ticket = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
            XCTAssertEqual(ticket.workID,id); XCTAssertEqual(ticket.memberID,graph.members[attempt/3].id)
            try complete(ticket,.pass,engine:&engine)
            let check = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
            XCTAssertEqual(check.workID,review)
            try complete(check,.fail,engine:&engine)
            XCTAssertEqual(engine.runs[id]?.failures[ticket.memberID],attempt%3+1)
        }
        XCTAssertTrue(try engine.claim(availability:states,at:now).isEmpty)
        XCTAssertEqual(engine.runs[id]?.phase,.human); XCTAssertEqual(engine.runs[id]?.humanReason,.allFailed)
        XCTAssertEqual(engine.runs[id]?.history.count,6)
    }
    func testRepairInvalidatesOnlyDependentWorksAndResetsStreakAfterAcceptance() throws {
        var graph = try repairGraph()
        var unrelated = CollaborationGraph.Work(name:"Other branch")
        let member = CollaborationGraph.Member(name:"Other executor"); graph.members.append(member); unrelated.assignments = [.init(memberID:member.id)]
        graph.works.append(unrelated); graph.edges.append(.init(from:unrelated.id,to:graph.works[1].id))
        var engine = try CollaborationEngine(graph:graph); let states = availability(graph)
        for ticket in try engine.claim(availability:states,at:now) { try complete(ticket,.pass,engine:&engine) }
        let check = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
        try complete(check,.fail,engine:&engine)
        XCTAssertEqual(engine.runs[unrelated.id]?.phase,.passed); XCTAssertEqual(engine.runs[unrelated.id]?.history.count,0)
        let repair = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
        try complete(repair,.pass,engine:&engine)
        XCTAssertEqual(engine.runs[repair.workID]?.failures[repair.memberID],1,"An unverified delivery must not clear failures")
        let recheck = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
        try complete(recheck,.pass,engine:&engine)
        XCTAssertEqual(engine.runs[repair.workID]?.failures[repair.memberID],0)
    }
    func testOneMemberCannotExecuteTwoReadyWorksAndUnknownOrPermissionNeverReceivesInput() throws {
        var graph = CollaborationGraph(); graph.members = [.init(name:"Shared")]
        graph.works = ["A","B"].map { name in var work = CollaborationGraph.Work(name:name); work.assignments = [.init(memberID:graph.members[0].id)]; return work }
        var states = availability(graph),engine = try CollaborationEngine(graph:graph)
        for input in [AgentAvailability.Input.unknown,.permission,.working,.ended] {
            states[graph.members[0].id]?.input = input
            XCTAssertTrue(try engine.claim(availability:states,at:now).isEmpty)
        }
        states[graph.members[0].id]?.input = .idle
        let first = try engine.claim(availability:states,at:now); XCTAssertEqual(first.count,1)
        XCTAssertTrue(try engine.claim(availability:states,at:now).isEmpty)
        try complete(first[0],.pass,engine:&engine)
        XCTAssertEqual(try engine.claim(availability:states,at:now).count,1)
    }
    func testFanInDownstreamCannotStartBeforeEveryUpstreamAndFillsConcurrencyAfterUnlock() throws {
        var graph = CollaborationGraph()
        graph.members = (0..<4).map { .init(name:"Member \($0)") }
        var left = CollaborationGraph.Work(name:"Left"),right = CollaborationGraph.Work(name:"Right"),merge = CollaborationGraph.Work(name:"Merge")
        left.assignments = [.init(memberID:graph.members[0].id)]
        right.assignments = [.init(memberID:graph.members[1].id)]
        merge.concurrency = 2
        merge.assignments = graph.members[2...].map { .init(memberID:$0.id) }
        graph.works = [left,right,merge]
        graph.edges = [.init(from:left.id,to:merge.id),.init(from:right.id,to:merge.id)]
        try graph.validate()
        var engine = try CollaborationEngine(graph:graph); let states = availability(graph)
        let upstream = try engine.claim(availability:states,at:now)
        XCTAssertEqual(Set(upstream.map(\.workID)),Set([left.id,right.id]))
        XCTAssertTrue(try engine.claim(availability:states,at:now).isEmpty)
        try complete(try XCTUnwrap(upstream.first { $0.workID == left.id }),.pass,engine:&engine)
        XCTAssertEqual(engine.runs[merge.id]?.phase,.waiting)
        XCTAssertTrue(try engine.claim(availability:states,at:now).isEmpty)
        try complete(try XCTUnwrap(upstream.first { $0.workID == right.id }),.pass,engine:&engine)
        let downstream = try engine.claim(availability:states,at:now)
        XCTAssertEqual(Set(downstream.map(\.workID)),[merge.id])
        XCTAssertEqual(Set(downstream.map(\.memberID)),Set(graph.members[2...].map(\.id)))
    }
    func testReleasedTicketIsReclaimableWithoutCountingAsAFailure() throws {
        var graph = CollaborationGraph()
        graph.members = [.init(name:"Worker")]
        var work = CollaborationGraph.Work(name:"Only work"); work.assignments = [.init(memberID:graph.members[0].id)]
        graph.works = [work]
        var engine = try CollaborationEngine(graph:graph); let states = availability(graph)
        let first = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
        engine.release(first)
        XCTAssertTrue(engine.runs[work.id]?.tickets.isEmpty == true)
        let second = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
        XCTAssertNotEqual(first.id,second.id)
        XCTAssertEqual(second.memberID,first.memberID)
        XCTAssertEqual(engine.runs[work.id]?.failures[first.memberID,default:0],0,"Releasing work is not evidence of an Agent failure")
        XCTAssertThrowsError(try complete(first,.pass,engine:&engine),"A released ticket cannot complete its replacement")
        try complete(second,.pass,engine:&engine)
        XCTAssertEqual(engine.runs[work.id]?.phase,.passed)
    }
    func testDiscussionHasIndependentFiniteRoundsAndHumanDecisionCannotBeEmpty() throws {
        var graph = try CollaborationGraph.preset(.discussion)
        graph.works[0].concurrency = 3; graph.works[0].policy = .unanimous
        var engine = try CollaborationEngine(graph:graph); let states = availability(graph),id = graph.works[0].id
        for round in 1...3 {
            let tickets = try engine.claim(availability:states,at:now); XCTAssertEqual(tickets.count,3)
            for (i,ticket) in tickets.enumerated() { try complete(ticket,i == 0 ? .fail : .pass,engine:&engine) }
            if round < 3 { XCTAssertEqual(engine.runs[id]?.discussionRound,round+1) }
        }
        XCTAssertEqual(engine.runs[id]?.phase,.human); XCTAssertEqual(engine.runs[id]?.humanReason,.roundLimit)
        XCTAssertTrue(try engine.claim(availability:states,at:now).isEmpty)
        XCTAssertThrowsError(try engine.humanDecision(id,pass:true,reason:"  "))
        try engine.humanDecision(id,pass:true,reason:"Reviewed the recorded disagreement")
        XCTAssertEqual(engine.runs[id]?.phase,.passed)
    }
    func testDesignGeometryDoesNotRevokeTicketsButPolicyChangeDoes() throws {
        let graph = try repairGraph(); var engine = try CollaborationEngine(graph:graph),next = graph
        let states = availability(graph),ticket = try XCTUnwrap(try engine.claim(availability:states,at:now).first)
        next.works[0].position = .init(x:999,y:222); next.works[0].name = "Renamed"
        try engine.updateGraph(next); XCTAssertTrue(engine.runs[ticket.workID]?.tickets.contains(ticket) == true)
        next.works[0].goal = "Different acceptance inputs"; try engine.updateGraph(next)
        XCTAssertEqual(engine.runs[ticket.workID]?.round,2)
        XCTAssertThrowsError(try complete(ticket,.pass,engine:&engine))
        let restored = try JSONDecoder().decode(CollaborationEngine.self,from:JSONEncoder().encode(engine))
        XCTAssertEqual(restored,engine)
    }
    func testSchemaOneTicketsAndRoundsWithoutInstructionRecordsStillDecode() throws {
        let graph=try repairGraph(); var engine=try CollaborationEngine(graph:graph)
        _=try engine.claim(availability:availability(graph),at:now)
        let encoded=try JSONEncoder().encode(engine)
        func legacy(_ value:Any) -> Any {
            if let array=value as? [Any] { return array.map(legacy) }
            if let object=value as? [String:Any] { return object.filter { $0.key != "instructions" && $0.key != "dispatched" }.mapValues(legacy) }
            return value
        }
        let bytes=try JSONSerialization.data(withJSONObject:legacy(JSONSerialization.jsonObject(with:encoded)))
        let restored=try JSONDecoder().decode(CollaborationEngine.self,from:bytes)
        XCTAssertEqual(restored.graph,graph)
        XCTAssertEqual(restored.runs.values.flatMap(\.tickets).count,engine.runs.values.flatMap(\.tickets).count)
        XCTAssertTrue(restored.runs.values.flatMap(\.tickets).allSatisfy { $0.instructions == nil })
    }
}
