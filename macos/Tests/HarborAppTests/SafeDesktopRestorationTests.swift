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
    func testOptInExplorerDirectoryRoundTrip() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["HARBOR_RDP_EXPLORER_TEST"] == "1",
              let address = env["HARBOR_RDP_TEST_HOST"], let user = env["HARBOR_RDP_TEST_USER"],
              let password = env["HARBOR_RDP_TEST_PASSWORD"], let pin = env["HARBOR_RDP_TEST_PIN"]
        else { throw XCTSkip("Requires a dedicated interactive Windows desktop") }
        let desktop = try restore(host(address:address,port:3389,user:user,password:password,pin:pin))
        XCTAssertTrue(desktop.restoreWithoutInteraction())
        wait { desktop.running || desktop.restorationPending }
        func canvas(_ view:NSView) -> RdCanvasView? {
            (view as? RdCanvasView) ?? view.subviews.compactMap(canvas).first
        }
        let screen = try XCTUnwrap(canvas(desktop.view))
        let rd = try XCTUnwrap(screen.sess)
        func awaitUpdate(after frame:UInt64) throws {
            wait { screen.frameNotifications > frame }
            guard screen.frameNotifications > frame else { throw CocoaError(.userCancelled) }
        }
        func tap(_ sym:UInt32,_ code:UInt32) {
            rd.key(sym,code,true); rd.key(sym,code,false)
        }
        func ctrl(_ sym:UInt32,_ code:UInt32) {
            rd.key(0xffe3,37,true); tap(sym,code); rd.key(0xffe3,37,false)
        }
        let fm = FileManager.default
        let name = "Harbor-" + UUID().uuidString
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tree = base.appendingPathComponent(name)
        let output = base.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:output,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:base) }
        try fm.createDirectory(at:tree.appendingPathComponent("\u{4e2d}\u{6587} space/empty"),withIntermediateDirectories:true)
        try Data().write(to:tree.appendingPathComponent("zero.txt"))
        var payload = Data()
        for block in 0..<48 { payload.append(Data(repeating:UInt8(block),count:65536)) }
        payload.append(Data(repeating:255,count:17))
        try payload.write(to:tree.appendingPathComponent("\u{4e2d}\u{6587} space/multi block.bin"))
        try awaitUpdate(after:0)
        for _ in 0..<50 { pump() }
        let beforeRun = screen.frameNotifications
        rd.key(0xffeb,133,true); tap(114,27); rd.key(0xffeb,133,false)
        try awaitUpdate(after:beforeRun)
        for _ in 0..<16 { pump() }
        func percent() {
            rd.key(0xffe1,50,true); tap(37,14); rd.key(0xffe1,50,false)
        }
        percent(); tap(116,28); tap(101,26); tap(109,58); tap(112,33); percent()
        let beforeExplorer = screen.frameNotifications
        tap(0xff0d,36)
        try awaitUpdate(after:beforeExplorer)
        for _ in 0..<60 { pump() }
        guard desktop.dropDesktopFiles([tree]) else { return XCTFail("Drop refused") }
        wait { desktop.rdpFiles.state != .preparing }
        guard desktop.rdpFiles.state == .waiting else { return XCTFail("Offer unavailable") }
        ctrl(118,55)
        wait { desktop.rdpFiles.state == .provided || desktop.rdpFiles.state == .failed }
        guard desktop.rdpFiles.state == .provided else { return XCTFail("Explorer did not consume the tree") }
        for _ in 0..<24 { pump() }
        let finder = env["HARBOR_RDP_FINDER_TEST"] == "1"
        // Route real events to an isolated receiver. Only the opt-in Finder
        // test publishes the expected UUID selection on the system pasteboard.
        let board = finder ? NSPasteboard.general : NSPasteboard.withUniqueName()
        let remote = RdpRemoteFiles(progress:desktop.rdpFiles,pasteboard:board)
        let previous = rd.onEvent
        defer {
            rd.onEvent = previous
            remote.invalidate()
            if !finder { board.releaseGlobally() }
        }
        rd.onEvent = { [weak rd] event in
            if let rd, event.type == HB_RD_EV_REMOTE_FILES || event.type == HB_RD_EV_FILE_RECEIVE {
                if finder, event.type == HB_RD_EV_REMOTE_FILES, event.code == Int32(HB_RD_REMOTE_FILES_AVAILABLE.rawValue) {
                    guard let data = event.text.str.data(using:.utf8),
                          let json = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
                          let files = json["files"] as? [[String:Any]], files.count == 1,
                          files[0]["name"] as? String == name else { return }
                }
                remote.receive(event,from:rd,publish:true)
            } else { previous?(event) }
        }
        ctrl(99,54)
        wait { remote.available }
        guard remote.entries.map({ $0.name }) == [name], remote.entries.first?.directory == true
        else { return XCTFail("Unexpected Explorer selection") }
        let returned = output.appendingPathComponent(name)
        if finder {
            guard try pasteInFinder(output,version:board.changeCount) else { return XCTFail("Finder target or pasteboard changed") }
            wait { fm.fileExists(atPath:returned.appendingPathComponent("zero.txt").path) &&
                (try? Data(contentsOf:returned.appendingPathComponent("\u{4e2d}\u{6587} space/multi block.bin"))) == payload }
        } else {
            let item = try XCTUnwrap(board.pasteboardItems?.first)
            let path = try XCTUnwrap(item.string(forType:.fileURL))
            let cache = try XCTUnwrap(URL(string:path))
            guard cache.isFileURL,cache.lastPathComponent == name else { return XCTFail("Unexpected file URL") }
            try fm.copyItem(at:cache,to:returned)
        }
        XCTAssertEqual(try fm.subpathsOfDirectory(atPath:returned.path).sorted(),try fm.subpathsOfDirectory(atPath:tree.path).sorted())
        XCTAssertTrue(try fm.contentsOfDirectory(atPath:returned.appendingPathComponent("\u{4e2d}\u{6587} space/empty").path).isEmpty)
        XCTAssertEqual(try Data(contentsOf:returned.appendingPathComponent("\u{4e2d}\u{6587} space/multi block.bin")),payload)
        XCTAssertEqual(try Data(contentsOf:returned.appendingPathComponent("zero.txt")),Data())
        print("RDP directory consumer:",finder ? "Finder" : "private pasteboard")
    }
    private func pasteInFinder(_ output:URL,version:Int) throws -> Bool {
        guard AXIsProcessTrusted(),CGPreflightPostEventAccess(),NSWorkspace.shared.open(output)
        else { return false }
        let finder = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.finder").first)
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        func ready() -> Bool {
            var window:CFTypeRef?, title:CFTypeRef?
            guard finder.isActive,
                  AXUIElementCopyAttributeValue(app,kAXFocusedWindowAttribute as CFString,&window) == .success,
                  let window,CFGetTypeID(window) == AXUIElementGetTypeID(),
                  AXUIElementCopyAttributeValue(window as! AXUIElement,kAXTitleAttribute as CFString,&title) == .success else { return false }
            return title as? String == output.lastPathComponent
        }
        wait { ready() }
        guard ready(),NSPasteboard.general.changeCount == version else { return false }
        for down in [true,false] {
            let key = try XCTUnwrap(CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:down))
            key.flags = .maskCommand
            key.postToPid(finder.processIdentifier)
        }
        return true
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
        let tree = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+" \u{4e2d}\u{6587}\u{76ee}\u{5f55}")
        defer { try? FileManager.default.removeItem(at:tree) }
        try FileManager.default.createDirectory(at:tree.appendingPathComponent("nested/empty"),withIntermediateDirectories:true)
        try Data().write(to:tree.appendingPathComponent("zero.txt"))
        try FileManager.default.copyItem(at:file,to:tree.appendingPathComponent("nested/\u{591a}\u{5757} file.bin"))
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
