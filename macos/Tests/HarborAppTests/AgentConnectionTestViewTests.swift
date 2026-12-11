import AppKit
import HarborKit
import HarborNetworkTestSupport
import XCTest
@testable import Harbor

final class AgentConnectionTestViewTests:AppControllerTestCase {
    private var window:MainWindow!,directory:URL!
    override func setUpWithError() throws {
        try super.setUpWithError();window=MainWindow(startServices:false);window.makeKeyAndOrderFront(nil)
        directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDownWithError() throws {
        if let modal=window.attachedSheet?.contentView as? HModal { modal.dismiss(false) }
        window.tabs.forEach { $0.kill() };window.close();window=nil;try? FileManager.default.removeItem(at:directory);try super.tearDownWithError()
    }
    private func descendants(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(descendants) }
    private func pump() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02));window.contentView?.layoutSubtreeIfNeeded() }
    private func wait(_ condition:()->Bool) { let limit=Date(timeIntervalSinceNow:5);while !condition(),Date()<limit { pump() };XCTAssertTrue(condition()) }
    private func field<T:NSView>(_ id:String,_ type:T.Type,in view:NSView) throws -> T { try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier()==id } as? T) }
    private func configuration(_ server:LoopbackHTTPServer)->AgentLaunchConfiguration {
        var result=AgentLaunchConfiguration();result.variables=[.init(key:"OPENAI_BASE_URL",value:server.baseURL+"/v1"),.init(key:"OPENAI_API_KEY",removed:true)];return result
    }
    func testProfileCatalogUsesActualHTTPAndImportsOnlyIntoTheUnsavedDraft() throws {
        let server=try LoopbackHTTPServer { _ in .init(json:"{\"data\":[{\"id\":\"fixture-model\",\"display_name\":\"API candidate\"}]}") };defer { server.stop() }
        let store=AgentLibraryStore(directory:directory),seed=AgentConnectionProfile(name:"HTTP fixture",tool:.codex,variables:configuration(server).variables)
        var saved:AgentConnectionProfile?
        AgentProfileEditor.present(initial:nil,seed:seed,in:window,store:store) { saved=$0 };pump()
        let body=try XCTUnwrap(window.attachedSheet?.contentView)
        let run=try field("agent-connection-test",NSButton.self,in:body),add=try field("agent-connection-import",NSButton.self,in:body),status=try field("agent-connection-result",NSTextField.self,in:body)
        XCTAssertTrue(server.requests.isEmpty);XCTAssertFalse(add.isEnabled);run.performClick(nil)
        wait { add.isEnabled };XCTAssertNil(saved);XCTAssertTrue(try store.read().profiles.isEmpty)
        XCTAssertEqual(server.requests.first?.method,"GET");XCTAssertEqual(server.requests.first?.path,"/v1/models");XCTAssertNil(server.requests.first?.headers["authorization"])
        XCTAssertTrue(status.stringValue.contains(String(format:L("已读取 %d 个模型；尚未测试对话或 CLI 登录。"),1)))
        add.performClick(nil);pump();let model=try field("agent-profile-model-id",NSTextField.self,in:body)
        XCTAssertEqual(model.stringValue,"fixture-model");XCTAssertTrue(try store.read().profiles.isEmpty)
        try field("agent-profile-save",NSButton.self,in:body).performClick(nil);pump()
        XCTAssertEqual(saved?.models,[.init(id:"fixture-model",name:"API candidate")]);XCTAssertEqual(try store.read().profiles.first?.models,saved?.models)
        XCTAssertEqual(window.tabs.count,2,"Testing a catalog must not start an Agent or create a terminal")
    }
    func testChangedConfigurationRejectsLateResultsAndOldImportActions() throws {
        let server=try LoopbackHTTPServer { _ in .init(json:"{\"data\":[{\"id\":\"candidate\"}]}",delay:0.15) };defer { server.stop() }
        var unchanged=true,imported:[AgentConnectionProfile.Model]=[]
        let component=AgentConnectionTestView(prepare:{
            let request=try AgentConnectionRequest.prepare(tool:.codex,configuration:self.configuration(server),inherited:[:],secret:{ _ in "unused" })
            return (request,{ unchanged })
        },onImport:{ imported=$0 },onResize:{})
        let body=component.view
        let run=try field("agent-connection-test",NSButton.self,in:body),add=try field("agent-connection-import",NSButton.self,in:body),status=try field("agent-connection-result",NSTextField.self,in:body)
        run.performClick(nil);unchanged=false;wait { run.isEnabled };XCTAssertFalse(add.isEnabled);XCTAssertEqual(status.stringValue,L("配置已变化，请重新测试"));XCTAssertTrue(imported.isEmpty)
        unchanged=true;run.performClick(nil);wait { add.isEnabled };unchanged=false;add.performClick(nil)
        XCTAssertTrue(imported.isEmpty);XCTAssertFalse(add.isEnabled);component.cancel()
    }
    func testDismissingProfileWhileHTTPIsPendingReleasesTheDraftAndDoesNotSave() throws {
        let server=try LoopbackHTTPServer { _ in .init(json:"{\"data\":[]}",delay:0.3) };defer { server.stop() }
        let seed=AgentConnectionProfile(name:"Pending fixture",tool:.codex,variables:configuration(server).variables),store=AgentLibraryStore(directory:directory)
        weak var retained:HModal?
        try autoreleasepool {
            AgentProfileEditor.present(initial:nil,seed:seed,in:window,store:store) { _ in XCTFail("Cancelled probe must not save") };pump()
            let sheet=try XCTUnwrap(window.attachedSheet),body=try XCTUnwrap(sheet.contentView as? HModal);retained=body
            try field("agent-connection-test",NSButton.self,in:body).performClick(nil);wait { !server.requests.isEmpty }
            try field("agent-profile-cancel",NSButton.self,in:body).performClick(nil);pump();sheet.contentView=nil
        }
        wait { retained==nil };XCTAssertNil(window.attachedSheet);XCTAssertTrue(try store.read().profiles.isEmpty)
    }
}
