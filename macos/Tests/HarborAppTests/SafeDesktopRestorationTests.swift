import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SafeDesktopRestorationTests:AppControllerTestCase {
    private var previous:NSApplicationDelegate?,app:App!,ids:[String]=[]
    private let testPin="SHA256:"+Data(repeating:0,count:32).base64EncodedString().replacingOccurrences(of:"=",with:"")
    override func setUpWithError() throws {
        try super.setUpWithError(); previous=NSApp.delegate; app=App(); app.win=MainWindow(startServices:false); NSApp.delegate=app
        app.win.makeKeyAndOrderFront(nil)
    }
    override func tearDownWithError() throws {
        app.mainWindows.forEach { $0.tabs.forEach { $0.kill() }; $0.close() }; ids.forEach { Vault.shared.delete($0) }
        app=nil; NSApp.delegate=previous; try super.tearDownWithError()
    }
    private func pump() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05)); app.win.contentView?.layoutSubtreeIfNeeded() }
    private func wait(_ condition:()->Bool) { let deadline=Date(timeIntervalSinceNow:15); while !condition(),Date()<deadline { pump() }; XCTAssertTrue(condition()) }
    private func host(proto:String = "rdp",address:String = "127.0.0.1",port:Int64 = 1,user:String = "fixture",password:String? = "fixture",pin:String? = nil) throws -> String {
        let object=try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        hb_obj_set_str(object,"name","Isolated desktop fixture"); hb_obj_set_str(object,"proto",proto); hb_obj_set_str(object,"address",address)
        hb_obj_set_str(object,"user",user); hb_obj_set_int(object,"port",port); hb_obj_set_str(object,"auth","password")
        if let pin { hb_obj_set_str(object,"rdp_cert_fp",pin) }
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK); let id=hb_obj_id(object).str; ids.append(id)
        if let password { XCTAssertEqual(hb_vault_set_secret(Vault.shared.vault,id,"password",password),HB_OK) }
        return id
    }
    private func restore(_ id:String,kind:SessionLayout.Kind = .rdp) throws -> DesktopTab {
        try XCTUnwrap(app.win.installRestoredTab(.init(kind:kind,title:"Saved desktop",hostID:id),at:app.win.tabs.count) as? DesktopTab)
    }
    private func focusLocal() throws -> TerminalView {
        let leaf=TermTab.local(rows:24,cols:80),tab=WsTab(leaf:leaf); app.win.appendTransferredTab(tab); tab.ws.layoutNow(); leaf.startSession(); pump()
        let term=try XCTUnwrap(leaf.term); XCTAssertTrue(app.win.makeFirstResponder(term)); return term
    }
    func testPolicyKeepsUnknownCertificatesMissingCredentialsAndAskHostsGated() throws {
        let unknown=try host(),missing=try host(pin:testPin),vnc=try host(proto:"vnc",user:"",password:nil)
        XCTAssertFalse(HostCredentialPolicy.canRestoreDesktopWithoutInteraction(hostID:unknown))
        XCTAssertTrue(HostCredentialPolicy.canRestoreDesktopWithoutInteraction(hostID:missing))
        let object=try XCTUnwrap(Vault.shared.get(missing)); defer { hb_obj_free(object) }
        hb_obj_set_str(object,"auth","ask"); XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        XCTAssertFalse(HostCredentialPolicy.canRestoreDesktopWithoutInteraction(hostID:missing))
        XCTAssertFalse(HostCredentialPolicy.canRestoreDesktopWithoutInteraction(hostID:vnc))
        let tab=try restore(unknown); XCTAssertFalse(tab.restoreWithoutInteraction()); XCTAssertTrue(tab.restorationPending)
        XCTAssertNil(app.win.attachedSheet)
    }
    func testBatchNetworkFailureReturnsToGateWithoutChangingForegroundInput() throws {
        let id=try host(pin:testPin),desktop=try restore(id),input=try focusLocal(),selected=app.win.selTab
        XCTAssertEqual(SessionRestoration.connectAllWithoutInteraction(in:app.win),1)
        wait { desktop.restorationPending }
        XCTAssertEqual(desktop.sessionListDetail,L("已恢复 · 待连接")); XCTAssertFalse(desktop.running)
        XCTAssertEqual(app.win.selTab,selected); XCTAssertTrue(app.win.firstResponder === input); XCTAssertNil(app.win.attachedSheet)
    }
    func testVNCDoesNotRequireAnRDPFingerprintAndIneligibleTunnelRemainsGated() throws {
        let id=try host(proto:"vnc",user:""),object=try XCTUnwrap(Vault.shared.get(id)); defer { hb_obj_free(object) }
        XCTAssertTrue(HostCredentialPolicy.canRestoreDesktopWithoutInteraction(hostID:id))
        hb_obj_set_str(object,"tunnel","ssh"); hb_obj_set_str(object,"via","missing-hop"); XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        XCTAssertFalse(HostCredentialPolicy.canRestoreDesktopWithoutInteraction(hostID:id))
        let desktop=try restore(id,kind:.vnc); XCTAssertFalse(desktop.restoreWithoutInteraction()); XCTAssertTrue(desktop.restorationPending)
    }
    func testFocusedDesktopCanAttemptUnattendedRecoveryWhileOtherDesktopStaysPending() throws {
        let first=try restore(host(pin:testPin)),second=try restore(host(pin:testPin))
        SessionRestoration.activateFocusedWithoutInteraction(second)
        XCTAssertTrue(first.restorationPending); wait { second.restorationPending }
        XCTAssertNil(app.win.attachedSheet)
    }
    func testOptInWindowsBatchReceivesRealFramesWithoutTakingLocalKeyboardFocus() throws {
        let environment=ProcessInfo.processInfo.environment
        guard let address=environment["HARBOR_RDP_TEST_HOST"],let user=environment["HARBOR_RDP_TEST_USER"],
              let password=environment["HARBOR_RDP_TEST_PASSWORD"],let pin=environment["HARBOR_RDP_TEST_PIN"] else { throw XCTSkip("Windows RDP fixture not configured") }
        let id=try host(address:address,port:3389,user:user,password:password,pin:pin),desktop=try restore(id),input=try focusLocal(),selected=app.win.selTab
        XCTAssertEqual(SessionRestoration.connectAllWithoutInteraction(in:app.win),1)
        func frames() -> Int { ((try? JSONSerialization.jsonObject(with:Data(desktop.devState.utf8))) as? [String:Any])?["frameNotifications"] as? Int ?? 0 }
        wait { desktop.running && frames()>0 }
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.5))
        XCTAssertFalse(desktop.restorationPending); XCTAssertEqual(app.win.selTab,selected); XCTAssertTrue(app.win.firstResponder === input)
        XCTAssertNil(app.win.attachedSheet); XCTAssertGreaterThan(frames(),0)
    }
    func testOptInWindowsChangedCertificateReturnsToAuthenticationGateWithoutSheet() throws {
        let environment=ProcessInfo.processInfo.environment
        guard let address=environment["HARBOR_RDP_TEST_HOST"],let user=environment["HARBOR_RDP_TEST_USER"],
              let password=environment["HARBOR_RDP_TEST_PASSWORD"],let pin=environment["HARBOR_RDP_TEST_PIN"] else { throw XCTSkip("Windows RDP fixture not configured") }
        var digest=try XCTUnwrap(Data(base64Encoded:String(pin.dropFirst(7))+"=")); digest[0] ^= 1
        let mismatch="SHA256:"+digest.base64EncodedString().replacingOccurrences(of:"=",with:"")
        let id=try host(address:address,port:3389,user:user,password:password,pin:mismatch),desktop=try restore(id),input=try focusLocal()
        XCTAssertEqual(SessionRestoration.connectAllWithoutInteraction(in:app.win),1)
        wait { desktop.restorationPending }
        XCTAssertEqual(desktop.sessionListDetail,L("已恢复 · 待认证")); XCTAssertFalse(desktop.running)
        XCTAssertTrue(app.win.firstResponder === input); XCTAssertNil(app.win.attachedSheet)
    }
    func testOptInWindowsDropReceivesActualFileOfferAndCancellationReceipts() throws {
        let environment=ProcessInfo.processInfo.environment
        guard let address=environment["HARBOR_RDP_TEST_HOST"],let user=environment["HARBOR_RDP_TEST_USER"],
              let password=environment["HARBOR_RDP_TEST_PASSWORD"],let pin=environment["HARBOR_RDP_TEST_PIN"] else { throw XCTSkip("Windows RDP fixture not configured") }
        let id=try host(address:address,port:3389,user:user,password:password,pin:pin),desktop=try restore(id)
        XCTAssertTrue(desktop.restoreWithoutInteraction());wait { desktop.running || desktop.restorationPending }
        guard desktop.running else { return XCTFail("Windows fixture did not connect: "+desktop.devState) }
        let file=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+" clipboard source.bin")
        try Data(repeating:37,count:3*1024*1024).write(to:file);defer { try? FileManager.default.removeItem(at:file) }
        XCTAssertTrue(desktop.dropDesktopFiles([file]))
        wait { [.waiting,.providing,.provided,.failed].contains(desktop.rdpFiles.state) }
        guard desktop.rdpFiles.state != .failed else { return XCTFail("The Windows fixture must support file clipboard streaming") }
        XCTAssertNotNil(desktop.rdpFiles.id);XCTAssertNil(app.win.attachedSheet)
        let firstID = desktop.rdpFiles.id
        desktop.rdpFiles.cancel();wait { desktop.rdpFiles.state == .cancelled }
        let tree = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+" 中文目录")
        defer { try? FileManager.default.removeItem(at:tree) }
        try FileManager.default.createDirectory(at:tree.appendingPathComponent("nested/empty"),withIntermediateDirectories:true)
        try Data().write(to:tree.appendingPathComponent("zero.txt"))
        try FileManager.default.copyItem(at:file,to:tree.appendingPathComponent("nested/多块 file.bin"))
        XCTAssertTrue(desktop.dropDesktopFiles([tree]))
        wait { desktop.rdpFiles.state != .preparing }
        XCTAssertNotEqual(firstID,desktop.rdpFiles.id)
        XCTAssertEqual(desktop.rdpFiles.state,.waiting)
        XCTAssertEqual(desktop.rdpFiles.total,3*1024*1024)
        desktop.rdpFiles.cancel();wait { desktop.rdpFiles.state == .cancelled }
        var settings=desktop.remoteSettings;settings.clipboard = .none;XCTAssertTrue(desktop.applyRemoteSettings(settings))
        XCTAssertFalse(desktop.dropDesktopFiles([file]))
    }
}
