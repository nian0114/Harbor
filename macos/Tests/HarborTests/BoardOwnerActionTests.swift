import Foundation
import XCTest
@testable import HarborKit

final class BoardOwnerActionTests:XCTestCase {
    private let now=Date(timeIntervalSince1970:1_800_000_000)
    private func fixture() throws -> (CollaborationGraph,URL,CollaborationBoard) {
        var graph=CollaborationGraph();graph.members=(0..<3).map { .init(name:"Member \($0)",binding:.init(tabID:UUID(),paneID:UUID())) }
        var a=CollaborationGraph.Work(name:"Implementation"),review=CollaborationGraph.Work(name:"Review",kind:.review),other=CollaborationGraph.Work(name:"Independent")
        a.assignments=[.init(memberID:graph.members[0].id)];review.assignments=[.init(memberID:graph.members[1].id),.init(memberID:graph.members[2].id,duty:.onDemand)]
        review.reworkTarget=a.id;other.assignments=[.init(memberID:graph.members[1].id)]
        graph.works=[a,review,other];graph.edges=[.init(from:a.id,to:review.id)]
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at:directory) }
        return (graph,directory,try CollaborationBoard(directory:directory,initialGraph:graph))
    }
    func testOwnerApprovalAndReasonCommitTogetherAndRetryNeverReplaysOrFabricatesMemberResults() throws {
        let (graph,directory,board)=try fixture(),work=graph.works[0],run=try XCTUnwrap(board.snapshot.engine.runs[work.id]),id=UUID()
        let action=try board.workAction(id:id,kind:.approve,work:work,run:run,reason:"  Reviewed independently\nwith evidence.  ",at:now)
        XCTAssertEqual(action.reason,"Reviewed independently\nwith evidence.");XCTAssertEqual(action.phaseBefore,.waiting);XCTAssertEqual(action.phaseAfter,.passed)
        let state=try XCTUnwrap(CollaborationBoardStorage(directory:directory).read());XCTAssertEqual(state.ownerActions,[action]);XCTAssertEqual(state.engine.runs[work.id]?.phase,.passed)
        XCTAssertTrue(state.messages.isEmpty);XCTAssertTrue(state.engine.runs[work.id]?.results.isEmpty==true)
        XCTAssertEqual(try board.workAction(id:id,kind:.approve,work:work,run:run,reason:action.reason,at:now.addingTimeInterval(10)),action)
        XCTAssertEqual(board.snapshot.ownerActions?.count,1)
        XCTAssertThrowsError(try board.workAction(id:id,kind:.approve,work:work,run:run,reason:"Changed reason",at:now))
        board.close();let reopened=try CollaborationBoard(directory:directory,initialGraph:graph)
        XCTAssertEqual(reopened.snapshot.ownerActions,[action]);XCTAssertEqual(reopened.snapshot.engine.runs[work.id]?.phase,.passed)
    }
    func testOwnerRepairRetainsRecordedNamesAndOnlyInvalidatesActualDependents() throws {
        let (graph,_,board)=try fixture(),review=graph.works[1],run=try XCTUnwrap(board.snapshot.engine.runs[review.id])
        let action=try board.workAction(kind:.repair,work:review,run:run,target:graph.works[0].id,reason:"Acceptance is not met",at:now)
        XCTAssertEqual(action.targetID,graph.works[0].id);XCTAssertEqual(action.targetName,graph.works[0].name)
        XCTAssertEqual(board.snapshot.engine.runs[graph.works[0].id]?.round,2);XCTAssertEqual(board.snapshot.engine.runs[review.id]?.round,2)
        XCTAssertEqual(board.snapshot.engine.runs[graph.works[2].id]?.round,1)
        var next=graph;try next.removeWork(review.id);try board.updateGraph(next)
        XCTAssertEqual(board.snapshot.ownerActions,[action],"Deleting design metadata cannot erase the owner's audit record")
    }
    func testStaleWorkRunInvalidReasonAndWrongInvitationLeaveTheWholeBoardUntouched() throws {
        let (graph,_,board)=try fixture(),work=graph.works[0],run=try XCTUnwrap(board.snapshot.engine.runs[work.id]),before=board.snapshot
        for reason in [" \n",String(repeating:"x",count:4097),"escape\u{1b}sequence"] {
            XCTAssertThrowsError(try board.workAction(kind:.approve,work:work,run:run,reason:reason,at:now));XCTAssertEqual(board.snapshot,before)
        }
        XCTAssertThrowsError(try board.workAction(kind:.invite,work:work,run:run,reason:"Invite",at:now));XCTAssertEqual(board.snapshot,before)
        var changed=graph;changed.works[0].goal="New acceptance input";try board.updateGraph(changed);let current=board.snapshot
        XCTAssertThrowsError(try board.workAction(kind:.approve,work:work,run:run,reason:"Old dialog",at:now));XCTAssertEqual(board.snapshot,current)
    }
    func testInvitationIsDurableButDoesNotCreateTicketsWithoutObservedReadyMembers() throws {
        let (graph,directory,board)=try fixture(),work=graph.works[1],run=try XCTUnwrap(board.snapshot.engine.runs[work.id]),id=UUID()
        let action=try board.workAction(id:id,kind:.invite,work:work,run:run,reason:"Help investigate",at:now)
        XCTAssertTrue(board.snapshot.engine.runs[work.id]?.manualIntervention==true);XCTAssertTrue(try board.claim(at:now).isEmpty)
        XCTAssertEqual(try CollaborationBoardStorage(directory:directory).read()?.ownerActions,[action])
        XCTAssertEqual(try board.workAction(id:id,kind:.invite,work:work,run:run,reason:action.reason,at:now),action)
        XCTAssertThrowsError(try board.workAction(kind:.invite,work:work,run:try XCTUnwrap(board.snapshot.engine.runs[work.id]),reason:"Repeated",at:now))
    }
    func testWriteFailureCannotCommitAnApprovalWithoutItsReasonAndTheSameRequestCanRetry() throws {
        let (graph,directory,board)=try fixture(),work=graph.works[0],run=try XCTUnwrap(board.snapshot.engine.runs[work.id]),before=board.snapshot,id=UUID()
        let file=directory.appendingPathComponent("board-state.json"),backup=directory.appendingPathComponent("previous.json")
        try FileManager.default.moveItem(at:file,to:backup);try FileManager.default.createDirectory(at:file,withIntermediateDirectories:false)
        XCTAssertThrowsError(try board.workAction(id:id,kind:.approve,work:work,run:run,reason:"Must be recorded",at:now));XCTAssertEqual(board.snapshot,before)
        try FileManager.default.removeItem(at:file);try FileManager.default.moveItem(at:backup,to:file)
        _=try board.workAction(id:id,kind:.approve,work:work,run:run,reason:"Must be recorded",at:now)
        XCTAssertEqual(board.snapshot.ownerActions?.count,1);XCTAssertEqual(board.snapshot.engine.runs[work.id]?.phase,.passed)
    }
    func testOwnerReasonRequiresConsentAndCurrentTargetTicket() throws {
        let (graph,_,board)=try fixture(), member=graph.members[0], process=UUID()
        let target=graph.works[0], review=graph.works[1]
        let credential=try board.register(member:member.id,process:process)
        var observed=AgentAvailability()
        observed.connected=true; observed.agentVerified=true; observed.processIdentity=process; observed.input = .idle
        try board.updateAvailability(member:member.id,observed,at:now)
        try board.hello(credential)
        for share in [false,true,false] {
            let run=try XCTUnwrap(board.snapshot.engine.runs[review.id])
            let id=UUID(), reason="Repair round \(run.round)"
            let receipt=try board.workAction(id:id,kind:.repair,work:review,run:run,target:target.id,
                                             reason:reason,shareWith:share ? target : nil,at:now)
            XCTAssertEqual(receipt.sharedWithRepairTeam == true,share)
            XCTAssertThrowsError(try board.workAction(id:id,kind:.repair,work:review,run:run,target:target.id,
                                                      reason:reason,shareWith:share ? nil : target,at:now))
            XCTAssertNil(try board.task(target.id,credential:credential).ownerRepairReason)
            XCTAssertEqual(try board.claim(at:now).count,1)
            let task=try board.task(target.id,credential:credential)
            XCTAssertEqual(task.ownerRepairReason,share ? reason : nil)
            XCTAssertTrue(board.snapshot.messages.isEmpty)
        }
    }
    func testPauseAndResumeKeepCooldownConnectionAndPermissionGatesIndependent() throws {
        let (graph,_,board)=try fixture(),member=graph.members[0],process=UUID()
        let credential=try board.register(member:member.id,process:process)
        var observed=AgentAvailability();observed.connected=true;observed.agentVerified=true;observed.processIdentity=process;observed.input = .idle
        try board.updateAvailability(member:member.id,observed,at:now);try board.hello(credential)
        XCTAssertEqual(try board.claim(at:now).count,1)
        try board.setPaused(member:member,paused:true,at:now);XCTAssertTrue(board.snapshot.engine.runs[graph.works[0].id]?.tickets.isEmpty==true)
        try board.updateAvailability(member:member.id,observed,at:now);XCTAssertTrue(board.snapshot.availability[member.id]?.paused==true,"Process observations cannot resume a manually paused member")
        try board.rateLimit(member:member.id,event:.init(id:"observed-429",at:now,source:.structured,retryAfter:60))
        let cooldown=board.snapshot.availability[member.id]?.cooldown
        try board.setPaused(member:member,paused:false,at:now)
        XCTAssertEqual(board.snapshot.availability[member.id]?.cooldown,cooldown);XCTAssertTrue(try board.claim(at:now).isEmpty)
        observed.input = .permission;try board.updateAvailability(member:member.id,observed,at:now.addingTimeInterval(61))
        XCTAssertTrue(try board.claim(at:now.addingTimeInterval(61)).isEmpty);XCTAssertEqual(board.snapshot.availability[member.id]?.input,.permission)
        XCTAssertTrue(board.snapshot.engine.runs[graph.works[0].id]?.failures.isEmpty==true)
        var changed=member;changed.name="Stale member";XCTAssertThrowsError(try board.setPaused(member:changed,paused:true,at:now))
    }
    func testPauseSurvivesRestartWhileProcessClaimsDoNotAndLegacyStateNeedsNoJournalField() throws {
        let (graph,directory,board)=try fixture(),member=graph.members[0]
        let bytes=try Data(contentsOf:directory.appendingPathComponent("board-state.json"))
        let legacy=try XCTUnwrap(JSONSerialization.jsonObject(with:bytes) as? [String:Any]);XCTAssertNil(legacy["ownerActions"])
        XCTAssertNil(try JSONDecoder().decode(CollaborationBoardSnapshot.self,from:bytes).ownerActions)
        try board.setPaused(member:member,paused:true,at:now)
        try board.rateLimit(member:member.id,event:.init(id:"last-429",at:now,source:.log,retryAfter:90));board.close()
        let reopened=try CollaborationBoard(directory:directory,initialGraph:graph),availability=try XCTUnwrap(reopened.snapshot.availability[member.id])
        XCTAssertTrue(availability.paused);XCTAssertFalse(availability.connected);XCTAssertFalse(availability.agentVerified)
        XCTAssertNil(availability.processIdentity);XCTAssertEqual(availability.cooldown.availableAt,now.addingTimeInterval(90))
    }
}
