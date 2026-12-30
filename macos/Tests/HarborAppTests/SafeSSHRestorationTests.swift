import AppKit
import CHarbor
import HarborKit
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class SafeSSHRestorationTests:AppControllerTestCase {
    private var previous:NSApplicationDelegate?,app:App!,directory:URL!,fixture:UnsafeMutableRawPointer?,ids:[String]=[]
    private var hostID="",keyID=""
    override func setUpWithError() throws {
        try super.setUpWithError(); previous=NSApp.delegate; app=App(); app.win=MainWindow(startServices:false); NSApp.delegate=app; app.win.makeKeyAndOrderFront(nil)
        directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var status:Int32=0; fixture=hb_test_sshd_start(&status)
        guard let fixture else { throw XCTSkip("Isolated sshd unavailable: \(status)") }
        var options=hb_ssh_opts(); hb_test_sshd_options(fixture,&options)
        let key=try XCTUnwrap(hb_obj_new("key")),host=try XCTUnwrap(hb_obj_new("host"))
        defer { hb_obj_free(key); hb_obj_free(host) }
        hb_obj_set_str(key,"name","Restoration software key"); hb_obj_set_str(key,"kind","ed25519")
        XCTAssertEqual(hb_vault_create_key(Vault.shared.vault,key,options.target.privkey,nil),HB_OK)
        keyID=hb_obj_id(key).str; ids.append(keyID)
        hb_obj_set_str(host,"name","Restoration SSH fixture"); hb_obj_set_str(host,"proto","ssh"); hb_obj_set_str(host,"auth","key")
        hb_obj_set_str(host,"address",options.target.host); hb_obj_set_str(host,"user",options.target.user); hb_obj_set_int(host,"port",Int64(options.target.port))
        hb_obj_set_str(host,"key_id",keyID); hb_obj_set_str(host,"session_mode","ssh")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK); hostID=hb_obj_id(host).str; ids.append(hostID)
    }
    override func tearDownWithError() throws {
        if let app { app.recovery?.ignore(); _=app.recovery?.finish(restoreOnLaunch:false); app.mainWindows.forEach { $0.tabs.forEach { $0.kill() }; $0.close() }; app.recovery=nil }
        ids.forEach { Vault.shared.delete($0) }; if let fixture { hb_test_sshd_stop(fixture) }
        try? FileManager.default.removeItem(at:directory); app=nil; NSApp.delegate=previous; try super.tearDownWithError()
    }
    private func pump() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02)); app.win.contentView?.layoutSubtreeIfNeeded() }
    private func wait(_ condition:()->Bool) { let deadline=Date(timeIntervalSinceNow:15); while !condition(),Date()<deadline { pump() }; XCTAssertTrue(condition()) }
    private func trust() throws {
        var options=hb_ssh_opts(); hb_test_sshd_options(fixture,&options)
        let known=try XCTUnwrap(hb_obj_new("known")); defer { hb_obj_free(known) }
        hb_obj_set_str(known,"line",options.known_lines?[0]); XCTAssertEqual(hb_vault_put(Vault.shared.vault,known),HB_OK); ids.append(hb_obj_id(known).str)
    }
    private func saved(clean:Bool = true) -> SessionLayout {
        let pane=SessionLayout.Pane(kind:.ssh,hostID:hostID,title:"Saved SSH")
        let first=SessionLayout.Tab(kind:.ssh,title:"Saved SSH",panes:[pane],split:.init(paneID:pane.id),focusedPaneID:pane.id)
        let secondPane=SessionLayout.Pane(kind:.ssh,hostID:hostID,title:"Background SSH")
        let second=SessionLayout.Tab(kind:.ssh,title:"Background SSH",panes:[secondPane],split:.init(paneID:secondPane.id),focusedPaneID:secondPane.id)
        return .init(cleanExit:clean,restoreOnLaunch:true,windows:[.init(x:100,y:100,width:1100,height:760,selectedTabID:first.id,tabs:[first,second])])
    }
    @discardableResult private func start(_ saved:SessionLayout) throws -> SessionRecoveryCoordinator {
        let coordinator=SessionRecoveryCoordinator(app:app,directory:directory); try coordinator.store.write(saved); app.recovery=coordinator; try coordinator.start(); return coordinator
    }
    private func leaf(_ index:Int = 2) throws -> SSHTab { try XCTUnwrap((app.win.tabs[index] as? WsTab)?.ws.focusedLeaf as? SSHTab) }
    func testConnectAllSuppliesCurrentSavedPasswordBeforeAnyChallenge() throws {
        let host = try XCTUnwrap(Vault.shared.get(hostID))
        defer { hb_obj_free(host) }
        hb_obj_set_str(host,"auth","password")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK)
        XCTAssertEqual(hb_vault_set_secret(Vault.shared.vault,hostID,"password","previous fixture"),HB_OK)
        let coordinator = try start(saved(clean:false))
        coordinator.recover()
        var calls = 0
        for index in [2,3] {
            let page = try XCTUnwrap(leaf(index).onboarding)
            page.onConnect = { _,password in
                XCTAssertEqual(password,"current fixture")
                calls += 1
            }
        }
        XCTAssertEqual(hb_vault_set_secret(Vault.shared.vault,hostID,"password","current fixture"),HB_OK)
        XCTAssertEqual(SessionRestoration.connectAllWithoutInteraction(in:app.win),2)
        XCTAssertEqual(calls,2)
        XCTAssertNil(app.win.attachedSheet)
    }
    func testCleanLaunchConnectsOnlyEligibleFocusedSSHWithoutRunningStartupCommands() throws {
        try trust(); try start(saved())
        let focused=try leaf(),background=try leaf(3)
        wait { focused.onboarding == nil && !focused.conn.verifiedEndpointIdentity.isEmpty }
        XCTAssertTrue(focused.session?.alive == true); XCTAssertFalse(focused.restorationPending)
        func allViews(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(allViews) }
        XCTAssertTrue(allViews(app.win.contentView!).compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("tmux attach") })
        let terminal=try XCTUnwrap(focused.session?.vt),text=hb_vt_get_text(terminal,0,0,23,79,false)
        defer { free(text) };XCTAssertFalse(text.str.contains("tmux attach"),"The recovery hint must never execute a remote attach command")
        XCTAssertFalse(focused.conn.allowStartupSnippet)
        XCTAssertNil(app.win.attachedSheet); XCTAssertTrue(background.restorationPending); XCTAssertNil(background.session)
        func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
        let all=try XCTUnwrap(descendants(app.win.contentView!).first { $0.accessibilityIdentifier() == "session-restore-connect-all" } as? NSButton)
        let selected=app.win.selTab; all.performClick(nil)
        let input=try XCTUnwrap(focused.term); XCTAssertTrue(app.win.makeFirstResponder(input))
        wait { background.onboarding == nil && background.session?.alive == true }
        XCTAssertEqual(app.win.selTab,selected); XCTAssertFalse(background.conn.allowStartupSnippet)
        XCTAssertTrue(app.win.firstResponder === input,"Completing a background connection must not move keyboard input out of the selected terminal")
        XCTAssertFalse(descendants(app.win.contentView!).contains { $0.accessibilityIdentifier() == "session-restore-status" })
    }
    func testUnknownHostKeyReturnsToGateAndOnlyExplicitRetryShowsActualTrustChallenge() throws {
        try start(saved()); let focused=try leaf()
        wait { focused.restorationPending && focused.session?.exited == true }
        XCTAssertNil(app.win.attachedSheet); XCTAssertTrue(focused.conn.verifiedEndpointIdentity.isEmpty)
        XCTAssertTrue(focused.sessionListDetail.contains(L("已恢复 · 待认证")))
        XCTAssertNotEqual(focused.onboarding?.phase,.hostKey)
        let action=try XCTUnwrap(focused.stateDefaultAction); action.performClick(nil)
        wait { focused.onboarding?.phase == .hostKey }
        XCTAssertNil(app.win.attachedSheet); XCTAssertTrue(focused.conn.verifiedEndpointIdentity.isEmpty)
        XCTAssertTrue(try leaf(3).restorationPending)
    }
    func testConfirmationKeysRemainPendingBeforeAnyConnectionOrBiometricRequest() throws {
        try trust(); let key=try XCTUnwrap(Vault.shared.get(keyID)); defer { hb_obj_free(key) }
        hb_obj_set_bool(key,"confirm",true); XCTAssertEqual(hb_vault_put(Vault.shared.vault,key),HB_OK)
        XCTAssertFalse(HostCredentialPolicy.canRestoreWithoutInteraction(hostID:hostID))
        try start(saved()); pump(); let focused=try leaf()
        XCTAssertTrue(focused.restorationPending); XCTAssertNil(focused.session); XCTAssertNil(app.win.attachedSheet)
        XCTAssertEqual(SessionRestoration.connectAllWithoutInteraction(in:app.win),0); XCTAssertNil(focused.session); XCTAssertNil(app.win.attachedSheet)
    }
    func testCrashRecoveryInstallsAllSSHViewsButStartsNoneUntilUserSelects() throws {
        try trust(); let coordinator=try start(saved(clean:false))
        XCTAssertEqual(coordinator.pendingTabCount,2); XCTAssertEqual(app.win.tabs.count,2)
        coordinator.recover(); pump()
        let focused=try leaf(),background=try leaf(3)
        XCTAssertTrue(focused.restorationPending); XCTAssertTrue(background.restorationPending)
        XCTAssertNil(focused.session); XCTAssertNil(background.session)
        app.win.select(2); wait { focused.onboarding == nil && focused.session?.alive == true }
        XCTAssertTrue(background.restorationPending); XCTAssertNil(background.session)
    }
}
