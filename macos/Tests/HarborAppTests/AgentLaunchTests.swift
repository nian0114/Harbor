import AppKit
import HarborKit
import CHarbor
import XCTest
@testable import Harbor

final class AgentLaunchTests:AppControllerTestCase {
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
    private func wait(_ condition:()->Bool) { let deadline=Date(timeIntervalSinceNow:3); while !condition(),Date()<deadline { pump() }; XCTAssertTrue(condition()) }
    private func screen(_ session:Session) -> String {
        var rows:Int32=0,cols:Int32=0; hb_vt_size(session.vt,&rows,&cols)
        let bytes=hb_vt_get_text(session.vt,0,0,rows-1,cols,false); defer { if let bytes { free(bytes) } }; return bytes.str
    }
    private func setupDesign(persistent:Bool = false) throws -> (CollaborationWorkspace,UUID) {
        let tab=WsTab(leaf:WorkspacePickerTab()); app.win.appendTransferredTab(tab)
        let design=try tab.enableCollaboration(directory:persistent ? nil : directory)
        let id=try XCTUnwrap(design.editor.graph.members.first?.id)
        design.change { graph in
            graph.members[0].tool = .custom; graph.members[0].name="Actual local process"
            graph.members[0].launch.customArguments=["/bin/cat"]; graph.members[0].launch.directory=self.directory.path
        }
        pump(); return (design,id)
    }
    func testExplicitLaunchCreatesOneRealPTYAndConfigurationEditDoesNotRestartIt() throws {
        let (design,id)=try setupDesign(),source=try design.launchLocalMember(id)
        let leaf=try XCTUnwrap(source.ws.focusedLeaf as? AgentTermTab),session=try XCTUnwrap(leaf.session)
        wait { session.foregroundProcess?.name == "cat" }
        let identity=session.inputIdentity,birth=session.foregroundProcess?.identity
        XCTAssertEqual(session.currentDirectory,directory.path)
        XCTAssertFalse(design.board.snapshot.availability[id]?.agentVerified ?? false)
        XCTAssertFalse(design.board.snapshot.availability[id]?.contractAcknowledged ?? false)
        XCTAssertTrue(screen(session).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,"Starting a member does not inject a contract before input readiness")
        XCTAssertEqual(hb_session_input_state(session.sess).state,HB_INPUT_BUSY,"A direct program is not an idle login shell")
        design.change { graph in graph.members[0].launch.variables=[.init(key:"NEXT_LAUNCH",value:"yes")] }
        XCTAssertEqual(leaf.configuration.variables.first?.key,"NEXT_LAUNCH"); XCTAssertEqual(leaf.session?.inputIdentity,identity); XCTAssertEqual(session.foregroundProcess?.identity,birth)
        let count=app.win.tabs.count
        XCTAssertThrowsError(try design.launchLocalMember(id)); XCTAssertEqual(app.win.tabs.count,count)
        XCTAssertFalse(leaf.wakeReconnectable)
    }
    func testActualSessionReceivesLiteralArgumentsAndIsolatedEnvironmentWithoutLeakingSecret() throws {
        var configuration=AgentLaunchConfiguration(); configuration.directory=directory.path
        configuration.customArguments=["/bin/sh","-c","printf '%s|%s|%s|%s' \"$PWD\" \"${REMOVE-unset}\" \"${TOKEN:+present}\" \"$1\"","fixture","'quote' $(echo unsafe); `echo unsafe`"]
        configuration.variables=[.init(key:"REMOVE",removed:true),.init(key:"TOKEN",secretID:"fixture-only")]
        let plan=try AgentLaunchPlan.prepare(tool:.custom,configuration:configuration,inherited:["REMOVE":"inherited"],secret:{ _ in "private-fixture-value" })
        let session=Session(program:plan,rows:24,cols:180,scrollback:100); defer { session.free_() }
        wait { session.exited }
        let text=screen(session)
        XCTAssertTrue(text.contains(directory.path+"|unset|present|'quote' $(echo unsafe); `echo unsafe`"))
        XCTAssertFalse(text.contains("private-fixture-value"))
    }
    func testLaunchValidationFailureLeavesUnboundMemberAndExistingTabsUntouched() throws {
        let (design,id)=try setupDesign(); design.change { $0.members[0].launch.customArguments=["/Harbor-nonexistent-tool"] }
        let before=design.editor.graph,count=app.win.tabs.count
        XCTAssertThrowsError(try design.launchLocalMember(id)) { XCTAssertEqual($0 as? AgentLaunchError,.missingExecutable) }
        XCTAssertEqual(app.win.tabs.count,count); XCTAssertEqual(design.editor.graph,before); XCTAssertNil(design.editor.graph.members[0].binding)
    }
    func testVaultReferenceResolvesOnlyForLaunchAndDeletedCredentialDoesNotFallBack() throws {
        let object=try XCTUnwrap(hb_obj_new("cred")); defer { hb_obj_free(object) }
        hb_obj_set_str(object,"name","Isolated Agent environment fixture")
        XCTAssertEqual(hb_vault_create_credential(Vault.shared.vault,object,"private-native-fixture"),HB_OK)
        let id=hb_obj_id(object).str; defer { Vault.shared.delete(id) }
        var configuration=AgentLaunchConfiguration(); configuration.customArguments=["/bin/cat"]; configuration.directory=directory.path
        configuration.variables=[.init(key:"HARBOR_TEST_TOKEN",secretID:id)]
        let bytes=String(decoding:try JSONEncoder().encode(configuration),as:UTF8.self)
        XCTAssertTrue(bytes.contains(id)); XCTAssertFalse(bytes.contains("private-native-fixture"))
        let plan=try AgentTermTab.plan(tool:.custom,configuration:configuration)
        XCTAssertEqual(plan.environment["HARBOR_TEST_TOKEN"],"private-native-fixture")
        XCTAssertFalse(plan.arguments.joined(separator:" ").contains("private-native-fixture"))
        Vault.shared.delete(id)
        XCTAssertThrowsError(try AgentTermTab.plan(tool:.custom,configuration:configuration)) { XCTAssertEqual($0 as? AgentLaunchError,.missingCredential) }
    }
    func testReopenRetainsOnlyAgentReferenceAndDoesNotLaunchUntilExplicitButton() throws {
        let (design,id)=try setupDesign(persistent:true),source=try design.launchLocalMember(id)
        let channel=design.editor.graph.id
        defer { try? FileManager.default.removeItem(at:Vault.shared.dataDir.appendingPathComponent("collaboration/"+channel.uuidString.lowercased())) }
        let saved=try XCTUnwrap(SessionRestoration.capture(source)),pane=try XCTUnwrap(saved.panes.first)
        XCTAssertEqual(pane.agent,.init(channel:channel,memberID:id))
        let bytes=String(decoding:try JSONEncoder().encode(saved),as:UTF8.self)
        XCTAssertFalse(bytes.contains("customArguments")); XCTAssertFalse(bytes.contains("environment")); XCTAssertFalse(bytes.contains("/bin/cat"))
        app.win.closeTabNow(app.win.selTab); XCTAssertTrue(app.win.reopenClosedTab()); pump()
        let restored=try XCTUnwrap(app.win.tabs[app.win.selTab] as? WsTab),leaf=try XCTUnwrap(restored.ws.focusedLeaf as? AgentTermTab)
        SessionRestoration.activateReopened(restored); XCTAssertNil(leaf.session); XCTAssertTrue(leaf.restorationPending)
        XCTAssertFalse(leaf.activateRestoredSession()); XCTAssertNil(leaf.session)
        let button=try XCTUnwrap(leaf.stateDefaultAction); button.performClick(nil); pump()
        XCTAssertFalse(leaf.restorationPending); wait { leaf.session?.foregroundProcess?.name == "cat" }
        XCTAssertEqual(leaf.channel,channel); XCTAssertEqual(leaf.memberID,id)
    }
    func testEnvironmentFormKeepsCredentialReferencesAndRejectsPlaintextSensitiveVariables() throws {
        let form=AgentEnvironmentEditor(variables:[.init(key:"TOKEN",secretID:"vault-id"),.init(key:"DROP",removed:true),.init(key:"DISABLED",value:"old",enabled:false)],credentials:[.init(id:"vault-id",name:"Provider token")])
        XCTAssertEqual(try form.variables(),[.init(key:"TOKEN",secretID:"vault-id"),.init(key:"DROP",removed:true),.init(key:"DISABLED",value:"old",enabled:false)])
        let unsafe=AgentEnvironmentEditor(variables:[.init(key:"API_KEY",value:"private")],credentials:[])
        XCTAssertThrowsError(try unsafe.variables()); unsafe.clear()
    }
}
