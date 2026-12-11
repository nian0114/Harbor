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
    private func fixture() throws -> Session {
        // This is a named local fixture, not an official CLI/provider request.
        let file=root.appendingPathComponent("codex"); try FileManager.default.copyItem(at:URL(fileURLWithPath:"/bin/cat"),to:file)
        let sign=Process(),signOutput=Pipe(); sign.executableURL=URL(fileURLWithPath:"/usr/bin/codesign"); sign.arguments=["--force","--sign","-",file.path]
        sign.standardOutput=signOutput; sign.standardError=signOutput; try sign.run()
        _=signOutput.fileHandleForReading.readDataToEndOfFile(); sign.waitUntilExit(); XCTAssertEqual(sign.terminationStatus,0)
        let session=Session(shell:file.path,rows:24,cols:80,scrollback:100)
        leaf.session=session; leaf.term?.session=session
        let deadline=Date(timeIntervalSinceNow:3)
        while session.foregroundProcess?.suggestedTool != .codex,Date()<deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02)) }
        XCTAssertEqual(session.foregroundProcess?.suggestedTool,.codex,"Observed executable: \(session.foregroundProcess?.name ?? "unavailable"), alive=\(session.alive), exited=\(session.exited)")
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
}
