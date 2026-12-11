import AppKit
import HarborKit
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
        let executable=Bundle(for:Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Harbor")
        let design=try tab.enableCollaboration(directory:directory,helperExecutable:executable)
        let id=try XCTUnwrap(design.editor.graph.members.first?.id)
        design.change { graph in graph.members[0].tool = .custom; graph.members[0].launch.customArguments=["/bin/cat"]; graph.members[0].launch.directory=self.directory.path }
        return (tab,design,id)
    }
    func testRealPTYGetsPrivateContractAndHelloUpdatesStatusWithoutReplacingFieldEditor() throws {
        let (tab,design,id)=try design(),source=try design.launchLocalMember(id),leaf=try XCTUnwrap(source.ws.focusedLeaf)
        wait { design.localRuntime.attachments[id] != nil }
        let attachment=try XCTUnwrap(design.localRuntime.attachments[id]),session=try XCTUnwrap(leaf.session)
        XCTAssertEqual(attachment.processIdentity,session.foregroundProcess?.identity)
        app.win.selectTab(tab)
        let chip=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier() == "collaboration-member-"+id.uuidString } as? NSButton)
        chip.performClick(nil); pump()
        let name=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier() == "collaboration-member-name" } as? NSTextField)
        name.selectText(nil); pump(); let responder=app.win.firstResponder
        let process=Process(),out=Pipe(),err=Pipe(); process.executableURL=attachment.helper; process.arguments=["hello"]; process.standardOutput=out; process.standardError=err
        try process.run(); let bytes=out.fileHandleForReading.readDataToEndOfFile(),errors=err.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus,0,String(decoding:errors,as:UTF8.self)); XCTAssertTrue(String(decoding:bytes,as:UTF8.self).contains("true"))
        pump()
        let status=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier() == "collaboration-communication-status" } as? NSTextField)
        XCTAssertEqual(status.stringValue,L("对讲机 · 契约已确认，输入状态待验证"))
        XCTAssertTrue(app.win.firstResponder === responder); XCTAssertTrue(name.currentEditor() === responder)
        XCTAssertFalse(design.board.snapshot.availability[id]?.canReceive(at:Date()) ?? true)
        var rows:Int32=0,cols:Int32=0; hb_vt_size(session.vt,&rows,&cols)
        let text=hb_vt_get_text(session.vt,0,0,rows-1,cols,false); defer { free(text) }
        XCTAssertTrue(text.str.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,"Preparing a contract and receiving hello must never type into the PTY")
        source.kill(); wait { design.localRuntime.attachments[id] == nil }
        XCTAssertEqual(status.stringValue,L("对讲机 · 连接中断")); XCTAssertFalse(FileManager.default.fileExists(atPath:attachment.directory.path))
    }
    func testClosingDesignStopsSocketWithoutKillingAdoptedProcess() throws {
        let (_,design,id)=try design(),source=try design.launchLocalMember(id)
        wait { design.localRuntime.attachments[id] != nil }
        let entry=try XCTUnwrap(design.localRuntime.attachments[id]),run=entry.directory.deletingLastPathComponent()
        design.close(); XCTAssertTrue(source.ws.focusedLeaf?.session?.alive == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath:run.path)); XCTAssertTrue(design.localRuntime.attachments.isEmpty)
        pump(); design.synchronizeLocalRuntime(); XCTAssertTrue(design.localRuntime.attachments.isEmpty)
    }
}
