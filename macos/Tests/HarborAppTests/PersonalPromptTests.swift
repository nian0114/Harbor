import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class PersonalPromptTests:AppControllerTestCase {
    private var previous:NSApplicationDelegate?,app:App!,channel:UUID?,templates:[UUID]=[]
    override func setUpWithError() throws {
        try super.setUpWithError(); previous=NSApp.delegate; app=App(); app.win=MainWindow(startServices:false); NSApp.delegate=app; app.win.makeKeyAndOrderFront(nil)
    }
    override func tearDownWithError() throws {
        app.mainWindows.forEach { $0.tabs.forEach { $0.kill() }; $0.close() }; app=nil; NSApp.delegate=previous
        if let channel { try? FileManager.default.removeItem(at:Vault.shared.dataDir.appendingPathComponent("collaboration/"+channel.uuidString.lowercased())) }
        _=try? AgentTermTab.library.update { $0.prompts?.removeAll { self.templates.contains($0.id) } }
        try super.tearDownWithError()
    }
    private func pump() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05)); app.win.contentView?.layoutSubtreeIfNeeded() }
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func control<T:NSView>(_ id:String,in view:NSView,as type:T.Type) throws -> T { try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == id } as? T) }
    private func press(_ id:String,in view:NSView) throws { try control(id,in:view,as:NSButton.self).performClick(nil); pump() }
    private func select(_ id:String,index:Int,in view:NSView) throws {
        let popup=try control(id,in:view,as:NSPopUpButton.self); popup.selectItem(at:index); _=popup.sendAction(popup.action,to:popup.target); pump()
    }
    private func edit(_ value:String,in design:CollaborationWorkspace) throws {
        let text=try control("collaboration-role-prompt",in:design.view,as:NSTextView.self)
        XCTAssertTrue(app.win.makeFirstResponder(text)); text.insertText(value,replacementRange:NSRange(location:0,length:text.string.utf16.count))
        app.win.makeFirstResponder(design.canvas); pump()
    }
    func testSaveSwitchRestoreUpdateDeleteAndReopenKeepIndependentRoleDraftsAndVersions() throws {
        let tab=WsTab(leaf:WorkspacePickerTab()); app.win.appendTransferredTab(tab)
        let design=try tab.enableCollaboration(); channel=design.editor.graph.id
        let work=try XCTUnwrap(design.editor.graph.works.first?.id),member=try XCTUnwrap(design.editor.graph.works.first?.assignments.first?.memberID)
        design.change { $0.works[0].assignments[0].prompt="Original custom role" }; design.canvas.select(work); pump()
        try press("collaboration-save-prompt",in:design.view)
        var sheet=try XCTUnwrap(app.win.attachedSheet?.contentView)
        try control("collaboration-template-name",in:sheet,as:NSTextField.self).stringValue="Personal test "+UUID().uuidString
        try press("collaboration-template-save",in:sheet)
        func assignment() throws -> CollaborationGraph.Assignment { try XCTUnwrap(design.editor.graph.work(work)?.assignments.first { $0.memberID == member }) }
        let saved=try assignment(),templateID=try XCTUnwrap(saved.templateID); templates.append(templateID)
        XCTAssertEqual(saved.prompt,"Original custom role"); XCTAssertEqual(saved.templateVersion,1)
        XCTAssertEqual(try AgentTermTab.library.read().prompts?.first { $0.id == templateID }?.prompt,saved.prompt)
        try edit("Personal draft I want to keep",in:design)
        try select("collaboration-prompt-role",index:try XCTUnwrap(CollaborationGraph.Role.allCases.firstIndex(of:.backend)),in:design.view)
        XCTAssertNil(try assignment().templateID)
        let choices=try AgentTermTab.library.read().prompts ?? []
        try select("collaboration-personal-prompt",index:try XCTUnwrap(choices.firstIndex { $0.id == templateID })+1,in:design.view)
        XCTAssertEqual(try assignment().prompt,"Personal draft I want to keep")
        try press("collaboration-reset-prompt",in:design.view); XCTAssertEqual(try assignment().prompt,"Original custom role")
        try edit("Second personal revision",in:design)
        try press("collaboration-update-prompt",in:design.view); sheet=try XCTUnwrap(app.win.attachedSheet?.contentView)
        try press("collaboration-template-save",in:sheet)
        XCTAssertEqual(try assignment().templateVersion,2); XCTAssertEqual(try assignment().prompt,"Second personal revision")
        try press("collaboration-delete-prompt",in:design.view); sheet=try XCTUnwrap(app.win.attachedSheet?.contentView)
        try press("collaboration-template-delete",in:sheet)
        XCTAssertFalse(try AgentTermTab.library.read().prompts?.contains { $0.id == templateID } ?? false)
        XCTAssertEqual(try assignment().templateID,templateID); XCTAssertEqual(try assignment().prompt,"Second personal revision")
        app.win.closeTabNow(app.win.selTab); XCTAssertTrue(app.win.reopenClosedTab()); pump()
        let reopened=try XCTUnwrap(app.win.tabs[app.win.selTab] as? WsTab),graph=try XCTUnwrap(reopened.collaboration?.editor.graph)
        let restored=try XCTUnwrap(graph.work(work)?.assignments.first { $0.memberID == member })
        XCTAssertEqual(restored.templateID,templateID); XCTAssertEqual(restored.templateVersion,2); XCTAssertEqual(restored.prompt,"Second personal revision")
        XCTAssertTrue(reopened.allSessions.isEmpty)
    }
}
