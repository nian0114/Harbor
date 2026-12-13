import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class CollaborationRunControlsTests:AppControllerTestCase {
    private var window:MainWindow!,directory:URL!,board:CollaborationBoard!,graph:CollaborationGraph!,controls:CollaborationRunControls!
    private var active=true
    override func setUpWithError() throws {
        try super.setUpWithError();window=MainWindow(startServices:false)
        directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        graph=CollaborationGraph();graph.members=[.init(name:"Checker",binding:.init(tabID:UUID(),paneID:UUID())),.init(name:"Adviser")]
        var work=CollaborationGraph.Work(name:"Review",kind:.review);let target=CollaborationGraph.Work(name:"Implementation"),other=CollaborationGraph.Work(name:"Independent")
        work.reworkTarget=target.id;work.assignments=[.init(memberID:graph.members[0].id),.init(memberID:graph.members[1].id,duty:.onDemand)]
        graph.works=[work,target,other];graph.edges=[.init(from:target.id,to:work.id)]
        board=try CollaborationBoard(directory:directory,initialGraph:graph)
        controls=CollaborationRunControls(board:board,workID:work.id,active:{ [weak self] in self?.active==true },changed:{})
        let surface=NSView();window.contentView=surface;controls.view.translatesAutoresizingMaskIntoConstraints=false;surface.addSubview(controls.view)
        NSLayoutConstraint.activate([controls.view.leadingAnchor.constraint(equalTo:surface.leadingAnchor,constant:20),controls.view.topAnchor.constraint(equalTo:surface.topAnchor,constant:20),controls.view.widthAnchor.constraint(equalToConstant:280)])
        window.makeKeyAndOrderFront(nil);pump()
    }
    override func tearDownWithError() throws {
        (window.attachedSheet?.contentView as? HModal)?.dismiss(false);window.tabs.forEach { $0.kill() };window.close();window=nil;controls=nil;board.close();board=nil
        try? FileManager.default.removeItem(at:directory);try super.tearDownWithError()
    }
    private func pump() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.03));window.contentView?.layoutSubtreeIfNeeded() }
    private func descendants(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(descendants) }
    private func field<T:NSView>(_ id:String,_ type:T.Type,in view:NSView?=nil) throws -> T {
        try XCTUnwrap(descendants(view ?? controls.view).first { $0.accessibilityIdentifier()==id } as? T)
    }
    private func open(_ id:String) throws -> HModal { try field(id,NSButton.self).performClick(nil);pump();return try XCTUnwrap(window.attachedSheet?.contentView as? HModal) }
    private func apply(_ modal:HModal,reason:String) throws {
        try field("collaboration-decision-reason",NSTextView.self,in:modal).string=reason
        try field("collaboration-decision-apply",NSButton.self,in:modal).performClick(nil);pump()
    }
    func testBlockerShowsCurrentEvidenceWithoutCopyingItToReason() throws {
        let now=Date(), target=graph.works[1], member=graph.members[0]
        let run=try XCTUnwrap(board.snapshot.engine.runs[target.id])
        try board.workAction(kind:.approve,work:target,run:run,reason:"Ready",at:now)
        let process=UUID(), credential=try board.register(member:member.id,process:process)
        var state=AgentAvailability()
        state.connected=true; state.agentVerified=true; state.processIdentity=process; state.input = .idle
        try board.updateAvailability(member:member.id,state,at:now)
        try board.hello(credential)
        let ticket=try XCTUnwrap(try board.claim(at:now).first)
        var post=BoardPost(channel:graph.id,workID:ticket.workID,round:ticket.round,kind:.check,summary:"Missing test")
        post.ticketID=ticket.id; post.result = .fail; post.blocker=true
        post.evidence=[.init(kind:.code,location:"Source.swift:17")]
        try board.post(post,credential:credential,at:now)
        controls.update()
        XCTAssertFalse(try field("collaboration-run-invite",NSButton.self).isEnabled)
        let modal=try open("collaboration-run-decision")
        let text=try field("collaboration-blocker-evidence",NSTextView.self,in:modal)
        XCTAssertFalse(text.isEditable)
        XCTAssertTrue(text.string.contains("Checker · Missing test"))
        XCTAssertTrue(text.string.contains("Source.swift:17"))
        XCTAssertTrue(try field("collaboration-decision-reason",NSTextView.self,in:modal).string.isEmpty)
        try apply(modal,reason:"Reviewed")
        XCTAssertEqual(board.snapshot.ownerActions?.last?.reason,"Reviewed")
    }

    func testHumanApprovalRequiresReasonThenPersistsOnlyOwnerReceiptAndShowsHistory() throws {
        let modal=try open("collaboration-run-decision"),reason=try field("collaboration-decision-reason",NSTextView.self,in:modal)
        try apply(modal,reason:"  ");XCTAssertNotNil(window.attachedSheet);XCTAssertTrue(try field("collaboration-decision-reason",NSTextView.self,in:modal) === reason)
        if let path=ProcessInfo.processInfo.environment["HARBOR_AGENT_CAPTURE_DIR"] {
            let directory=URL(fileURLWithPath:path);try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            let image=try XCTUnwrap(modal.bitmapImageRepForCachingDisplay(in:modal.bounds));modal.cacheDisplay(in:modal.bounds,to:image)
            try XCTUnwrap(image.representation(using:.png,properties:[:])).write(to:directory.appendingPathComponent("owner-decision.png"))
        }
        try apply(modal,reason:"Reviewed the acceptance evidence")
        XCTAssertNil(window.attachedSheet);XCTAssertEqual(board.snapshot.engine.runs[graph.works[0].id]?.phase,.passed)
        XCTAssertEqual(board.snapshot.ownerActions?.last?.reason,"Reviewed the acceptance evidence");XCTAssertTrue(board.snapshot.messages.isEmpty)
        XCTAssertFalse(try field("collaboration-run-decision",NSButton.self).isEnabled)
        let history=try open("collaboration-run-history"),text=try field("collaboration-owner-history",NSTextView.self,in:history)
        XCTAssertFalse(text.isEditable);XCTAssertTrue(text.string.contains("Reviewed the acceptance evidence"));XCTAssertTrue(text.string.contains(L("人工通过")))
        XCTAssertTrue(window.tabs.allSatisfy { ($0 as? WsTab)?.allSessions.isEmpty ?? true })
    }
    func testRepairCanSelectSecondWorkWithIdenticalName() throws {
        graph.works[2].name = graph.works[1].name
        try board.updateGraph(graph)
        let modal = try open("collaboration-run-decision")
        let choice = try field("collaboration-decision-kind",NSPopUpButton.self,in:modal)
        choice.selectItem(at:1); _ = choice.sendAction(choice.action,to:choice.target); pump()
        let target = try field("collaboration-decision-target",NSPopUpButton.self,in:modal)
        let share = try field("collaboration-share-repair",NSButton.self,in:modal)
        XCTAssertFalse(share.isHidden)
        XCTAssertEqual(share.state,.off)
        share.state = .on
        XCTAssertEqual(Set(target.itemTitles).count,3)
        guard target.numberOfItems == 3 else { return XCTFail("Missing duplicate work") }
        target.selectItem(at:2)
        _ = target.sendAction(target.action,to:target.target)
        XCTAssertEqual(share.state,.off)
        share.state = .on
        try apply(modal,reason:"Repair the second implementation")
        XCTAssertEqual(board.snapshot.ownerActions?.last?.sharedWithRepairTeam,true)
        XCTAssertEqual(board.snapshot.ownerActions?.last?.targetID,graph.works[2].id)
        XCTAssertEqual(board.snapshot.engine.runs[graph.works[1].id]?.round,1)
        XCTAssertEqual(board.snapshot.engine.runs[graph.works[2].id]?.round,2)
    }
    func testManualRepairUsesChosenTargetAndDoesNotInvalidateTheIndependentBranch() throws {
        let modal=try open("collaboration-run-decision"),choice=try field("collaboration-decision-kind",NSPopUpButton.self,in:modal)
        choice.selectItem(at:1);_=choice.sendAction(choice.action,to:choice.target);pump()
        XCTAssertEqual(try field("collaboration-decision-target",NSPopUpButton.self,in:modal).indexOfSelectedItem,1)
        try apply(modal,reason:"Return only the implementation")
        XCTAssertEqual(board.snapshot.engine.runs[graph.works[0].id]?.round,2);XCTAssertEqual(board.snapshot.engine.runs[graph.works[1].id]?.round,2)
        XCTAssertEqual(board.snapshot.engine.runs[graph.works[2].id]?.round,1);XCTAssertEqual(board.snapshot.ownerActions?.last?.targetID,graph.works[1].id)
    }
    func testInvitationRecordsIntentWithoutInventingReadyMembersOrTickets() throws {
        let modal=try open("collaboration-run-invite");try apply(modal,reason:"Help investigate the disputed evidence")
        XCTAssertTrue(board.snapshot.engine.runs[graph.works[0].id]?.manualIntervention==true)
        XCTAssertTrue(board.snapshot.engine.runs.values.allSatisfy { $0.tickets.isEmpty });XCTAssertTrue(board.snapshot.messages.isEmpty)
        XCTAssertFalse(try field("collaboration-run-invite",NSButton.self).isEnabled)
        XCTAssertTrue(try field("collaboration-run-status",NSTextField.self).stringValue.contains(L("已请求按需介入；等待可用成员参与")))
    }
    func testChangedWorkOrClosedSurfaceRejectsTheOldDialogAndRetainsItsReason() throws {
        let modal=try open("collaboration-run-decision"),reason=try field("collaboration-decision-reason",NSTextView.self,in:modal)
        var changed=graph!;changed.works[0].goal="Different evidence";try board.updateGraph(changed)
        try apply(modal,reason:"Keep this draft");XCTAssertNotNil(window.attachedSheet);XCTAssertEqual(reason.string,"Keep this draft");XCTAssertTrue(board.snapshot.ownerActions?.isEmpty ?? true)
        XCTAssertTrue(descendants(modal).compactMap { ($0 as? NSTextField)?.stringValue }.contains(L("工作或运行状态已变化，请关闭后重新判定。")))
        modal.dismiss(false);pump();let next=try open("collaboration-run-decision");active=false
        try apply(next,reason:"Cannot act after closing");XCTAssertTrue(board.snapshot.ownerActions?.isEmpty ?? true)
    }
    func testMemberStatusKeepsPauseOfflinePermissionAndCooldownSeparate() {
        let now=Date();var state=AgentAvailability();state.paused=true;state.input = .permission
        state.cooldown.observe(.init(id:"fixture-429",at:now,source:.structured,retryAfter:60))
        let text=CollaborationMemberAvailability.text(state,at:now)
        for flag in [L("已手动暂停"),L("未连接"),L("等待权限确认"),L("明确恢复时间"),L("结构化事件")] { XCTAssertTrue(text.contains(flag)) }
        let expired=CollaborationMemberAvailability.text(state,at:now.addingTimeInterval(61))
        XCTAssertTrue(expired.contains(L("冷却已到期；仍需满足其他接收条件")));XCTAssertTrue(expired.contains(L("已手动暂停")));XCTAssertFalse(state.canReceive(at:now.addingTimeInterval(61)))
    }
}
