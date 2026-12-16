import AppKit
import Darwin
import HarborNetworkTestSupport
@testable import HarborKit
import CHarbor
import XCTest
@testable import Harbor

final class WorkspaceBoardRuntimeTests:AppControllerTestCase {
    private var previous:NSApplicationDelegate?,app:App!,directory:URL!
    override func setUpWithError() throws {
        try super.setUpWithError(); previous=NSApp.delegate; app=App(); app.win=MainWindow(startServices:false); NSApp.delegate=app
        directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        app.win.makeKeyAndOrderFront(nil)
    }
    override func tearDownWithError() throws {
        app.mainWindows.forEach { $0.tabs.forEach { $0.kill() }; $0.close() }; app=nil; NSApp.delegate=previous
        try? FileManager.default.removeItem(at:directory); try super.tearDownWithError()
    }
    private func pump() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05)); app.win.contentView?.layoutSubtreeIfNeeded() }
    private func wait(_ condition:()->Bool) { let deadline=Date(timeIntervalSinceNow:4); while !condition(),Date()<deadline { pump() }; XCTAssertTrue(condition()) }
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func design() throws -> (WsTab,CollaborationWorkspace,UUID) {
        let tab=WsTab(leaf:WorkspacePickerTab()); app.win.appendTransferredTab(tab)
        let design=try tab.enableCollaboration(directory:directory)
        let id=try XCTUnwrap(design.editor.graph.members.first?.id)
        design.change { graph in graph.members[0].tool = .custom; graph.members[0].launch.customArguments=["/bin/cat"]; graph.members[0].launch.directory=self.directory.path }
        return (tab,design,id)
    }
    func testScreenHintsAndManualCopyNeverWriteToPTY() throws {
        let (_,design,id)=try design()
        let work=try XCTUnwrap(design.editor.graph.works.first { $0.assignments.contains { $0.memberID == id } })
        let source=try design.launchLocalMember(id)
        let session=try XCTUnwrap(source.ws.focusedLeaf?.session)
        let line="429 Too Many Requests\n"
        hb_session_write(session.sess,line,line.utf8.count)
        let generation=hb_session_input_generation(session.sess)
        wait { design.screenStates[id] == .limited }
        let pasteboard=NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        design.commandPasteboard=pasteboard
        design.canvas.onSelectMember?(id)
        let views=descendants(design.view)
        let button=try XCTUnwrap(views.first { $0.accessibilityIdentifier()=="collaboration-copy-"+work.id.uuidString } as? NSButton)
        button.performClick(nil)
        pump()
        let copied=try XCTUnwrap(pasteboard.string(forType:.string))
        XCTAssertTrue(copied.contains(work.name))
        XCTAssertFalse(copied.contains("429 Too Many Requests"))
        XCTAssertEqual(generation,hb_session_input_generation(session.sess))
        XCTAssertFalse(design.board.snapshot.automatic)
        XCTAssertTrue(design.board.snapshot.engine.runs.values.allSatisfy { $0.tickets.isEmpty })
        for key in ["collaboration-delivery-mode","collaboration-ssh-board","collaboration-copy-batch","collaboration-deliver-next"] {
            XCTAssertFalse(views.contains { $0.accessibilityIdentifier() == key })
        }
        source.kill()
        wait { design.screenStates[id] == .disconnected }
    }

    @MainActor func testTaskOnlyHandoffCopiesSelectedTaskAndFocusesTarget() throws {
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        var focused = false
        let source = SnapshotPanel.Member(name:"A",directory:"",host:nil,endpoint:"",valid:{ true },focus:{ XCTFail() })
        let target = SnapshotPanel.Member(name:"B",directory:"",host:nil,endpoint:"",valid:{ true },focus:{ focused = true })
        let panel = SnapshotPanel(source:source,targets:[target],window:app.win,tasks:[("One","inspect")],
                                  pasteboard:clipboard,status:{ _ in XCTFail() })
        panel.present()
        pump()
        panel.mode.selectItem(at:2)
        _ = panel.mode.sendAction(panel.mode.action,to:panel.mode.target)
        XCTAssertFalse(panel.to.isEnabled)
        let button = try XCTUnwrap(NSApp.windows.compactMap(\.contentView).flatMap(descendants)
            .first { $0.accessibilityIdentifier() == "snapshot-continue" } as? NSButton)
        button.performClick(nil)
        wait { focused }
        XCTAssertEqual(clipboard.string(forType:.string),"inspect")
    }

    @MainActor func testWorkspaceDiffSheetAppliesSelectedBlockAndRollsBack() async throws {
        let a = directory.appendingPathComponent("a"), b = directory.appendingPathComponent("b")
        for dir in [a,b] { try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false) }
        let left = a.appendingPathComponent("file"), right = b.appendingPathComponent("file")
        let job = try SnapshotHandoff(source:SnapshotEndpoint(root:a.path),target:SnapshotEndpoint(root:b.path),
            store:SnapshotStore(directory.appendingPathComponent("store"),secrets:snapshotTestSecrets()))
        try Data("a\nb\nc\n".utf8).write(to:left)
        try await job.apply(job.preview())
        try Data("L\nb\nX\n".utf8).write(to:left)
        try Data("R\nb\nY\n".utf8).write(to:right)
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        let finished = expectation(description:"handoff")
        let source = SnapshotPanel.Member(name:"A",directory:a.path,host:nil,endpoint:"",valid:{ true },focus:{ XCTFail() })
        let target = SnapshotPanel.Member(name:"B",directory:b.path,host:nil,endpoint:"",valid:{ true },focus:{ finished.fulfill() })
        let panel = SnapshotPanel(source:source,targets:[target],window:app.win,tasks:[],pasteboard:clipboard,status:{ _ in })
        panel.preview(job,try await job.preview(),target,false)
        try await Task.sleep(nanoseconds:300_000_000)
        let views = NSApp.windows.compactMap(\.contentView).flatMap(descendants)
        let diff = try XCTUnwrap(views.first { $0.accessibilityIdentifier() == "snapshot-diff" } as? NSTextView)
        XCTAssertGreaterThan(diff.visibleRect.width,200)
        XCTAssertTrue(diff.string.contains("L"))
        for id in ["snapshot-combine","snapshot-source","snapshot-apply"] {
            let button = try XCTUnwrap(views.first { $0.accessibilityIdentifier() == id } as? NSButton)
            XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
            XCTAssertGreaterThan(button.visibleRect.width,10)
            button.performClick(nil)
        }
        await fulfillment(of:[finished],timeout:4)
        XCTAssertEqual(try String(contentsOf:right),"L\nb\nY\n")
        try await job.apply(job.preview(undo:true))
        XCTAssertEqual(try String(contentsOf:right),"R\nb\nY\n")
    }

    func testReadOnlyScreenRecognition() {
        for (text,state) in [("Allow this action?",AgentScreenState.permission),("Esc to interrupt",.working),
                            ("›",.prompt),("请求过于频繁",.limited),("上下文已满",.contextFull),
                            ("任务已完成",.completed),("echo 429",.unknown),
                            ("Allow this action?\n›",.prompt),("HTTP 429\nEsc to cancel",.working)] {
            XCTAssertEqual(AgentScreenState.detect(text),state)
        }
    }
}
