import AppKit
import HarborKit
import CHarbor
import XCTest
@testable import Harbor

final class AgentCollaborationEntryTests:AppControllerTestCase {
    private var previous:NSApplicationDelegate?,app:App!,root:URL!,tab:WsTab!,leaf:TermTab!
    override func setUpWithError() throws {
        try super.setUpWithError(); previous=NSApp.delegate; app=App(); app.win=MainWindow(startServices:false); NSApp.delegate=app
        root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        leaf=TermTab.local(rows:24,cols:80); tab=WsTab(leaf:leaf); app.win.appendTransferredTab(tab); app.win.makeKeyAndOrderFront(nil); tab.ws.layoutNow()
    }
    override func tearDownWithError() throws {
        tab.kill(); app.win.close(); tab=nil; leaf=nil; app=nil; NSApp.delegate=previous
        try? FileManager.default.removeItem(at:root); try super.tearDownWithError()
    }
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func entry() throws -> NSButton { try XCTUnwrap(descendants(tab.view).first { $0.accessibilityIdentifier() == "workspace-collaboration" } as? NSButton) }
    private func fixture(wrapped:Bool = false,duplicate:Bool = false) throws -> Session {
        // This is a named local fixture, not an official CLI/provider request.
        let folder=root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let file=folder.appendingPathComponent("codex"); try FileManager.default.copyItem(at:URL(fileURLWithPath:wrapped ? "/bin/sleep" : "/bin/cat"),to:file)
        let sign=Process(),signOutput=Pipe(); sign.executableURL=URL(fileURLWithPath:"/usr/bin/codesign"); sign.arguments=["--force","--sign","-",file.path]
        sign.standardOutput=signOutput; sign.standardError=signOutput; try sign.run()
        _=signOutput.fileHandleForReading.readDataToEndOfFile(); sign.waitUntilExit(); XCTAssertEqual(sign.terminationStatus,0)
        let session:Session
        if wrapped {
            var configuration=AgentLaunchConfiguration(); configuration.directory=root.path
            configuration.customArguments=["/bin/sh","-c","'"+file.path+"' 30 & "+(duplicate ? "'"+file.path+"' 30 & " : "")+"wait"]
            let plan=try AgentLaunchPlan.prepare(tool:.custom,configuration:configuration,inherited:ProcessInfo.processInfo.environment,secret:{ _ in "" })
            session=Session(program:plan,rows:24,cols:80,scrollback:100)
        } else { session=Session(shell:file.path,rows:24,cols:80,scrollback:100) }
        leaf.session=session; leaf.term?.session=session
        let deadline=Date(timeIntervalSinceNow:3)
        while (duplicate ? session.foregroundProcesses.count < 3 : session.foregroundAgentProcess?.suggestedTool != .codex),Date()<deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02)) }
        if !duplicate { XCTAssertEqual(session.foregroundAgentProcess?.suggestedTool,.codex,"Observed executable: \(session.foregroundProcess?.name ?? "unavailable"), alive=\(session.alive), exited=\(session.exited)") }
        return session
    }
    func testShellOutputAndTitlesDoNotOfferEntryButKnownProcessLifecycleDoes() throws {
        leaf.startSession(); RunLoop.main.run(until:Date(timeIntervalSinceNow:0.1))
        let text="\u{1b}]0;codex\u{7}codex claude gemini examples"
        text.withCString { hb_vt_feed(leaf.session?.vt,$0,text.utf8.count) }
        tab.ws.collaborationChanged(); XCTAssertTrue(try entry().isHidden)
        leaf.session?.free_(); leaf.session=nil; leaf.term?.session=nil
        let session=try fixture(); XCTAssertEqual(session.foregroundProcess?.suggestedTool,.codex)
        tab.ws.collaborationChanged(); XCTAssertFalse(try entry().isHidden); XCTAssertNil(tab.collaboration)
        session.free_(); leaf.session=nil; leaf.term?.session=nil; tab.ws.collaborationChanged()
        XCTAssertTrue(try entry().isHidden)
    }
    func testLocalDeliveryRequiresTheOriginalForegroundCLI() throws {
        let session=try fixture()
        XCTAssertNil(TerminalTaskDelivery(session:session,tool:.claude,remote:false,text:"inspect"))
        let delivery=try XCTUnwrap(TerminalTaskDelivery(session:session,tool:.codex,remote:false,text:"inspect"))
        let prompt="\u{1b}[2J\u{1b}[H\u{1b}[?2004h› "
        hb_vt_feed(session.vt,prompt,prompt.utf8.count)
        XCTAssertEqual(delivery.advance(session),.pasted)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.1))
        let echo=prompt+"inspect"
        hb_vt_feed(session.vt,echo,echo.utf8.count)
        XCTAssertEqual(delivery.advance(session),.submitted)
        XCTAssertEqual(delivery.advance(session),.stopped)
    }

    func testExplicitEntryAdoptsTheOriginalProcessWithoutInitializingOrTyping() throws {
        let session=try fixture(),identity=session.inputIdentity,observation=try XCTUnwrap(session.foregroundProcess)
        func screen() -> String {
            let bytes=hb_vt_get_text(session.vt,0,0,23,79,false); defer { if let bytes { free(bytes) } }
            return bytes.str
        }
        let before=screen()
        tab.ws.collaborationChanged(); let button=try entry(); XCTAssertFalse(button.isHidden)
        app.win.contentView?.layoutSubtreeIfNeeded(); RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        button.performClick(nil); RunLoop.main.run(until:Date(timeIntervalSinceNow:0.1))
        let design=try XCTUnwrap(tab.collaboration),member=try XCTUnwrap(design.editor.graph.members.first { $0.binding?.paneID == leaf.wsLeafId })
        XCTAssertEqual(leaf.session?.inputIdentity,identity); XCTAssertEqual(leaf.session?.foregroundProcess?.identity,observation.identity)
        XCTAssertEqual(member.tool,.codex); XCTAssertEqual(member.binding?.tabID,tab.id)
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.agentVerified ?? false)
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.contractAcknowledged ?? false)
        XCTAssertEqual(screen(),before,"Offering and opening the editor must not send a contract or command into the PTY")
    }
    func testWrapperEntryAndBoardIdentityUseTheRealChildAndRejectAmbiguousGroups() throws {
        let session=try fixture(wrapped:true),wrapper=try XCTUnwrap(session.foregroundProcess),child=try XCTUnwrap(session.foregroundAgentProcess)
        XCTAssertTrue(wrapper.isShell); XCTAssertNotEqual(wrapper.pid,child.pid); XCTAssertEqual(child.name,"codex")
        tab.ws.collaborationChanged(); XCTAssertFalse(try entry().isHidden); try entry().performClick(nil)
        let design=try XCTUnwrap(tab.collaboration),member=try XCTUnwrap(design.editor.graph.members.first { $0.binding?.paneID == leaf.wsLeafId })
        design.synchronizeLocalRuntime()
        XCTAssertNotNil(design.screenStates[member.id])
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.agentVerified ?? false)
        XCTAssertFalse(design.board.snapshot.availability[member.id]?.contractAcknowledged ?? false)
        design.close(); session.free_(); leaf.session=nil; leaf.term?.session=nil
        let ambiguous=try fixture(wrapped:true,duplicate:true)
        XCTAssertEqual(ambiguous.foregroundProcesses.filter { $0.suggestedTool != nil }.count,2)
        XCTAssertNil(ambiguous.foregroundAgentProcess)
    }
}
