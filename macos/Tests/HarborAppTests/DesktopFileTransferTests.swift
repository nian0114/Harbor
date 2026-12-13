import AppKit
import CHarbor
import HarborKit
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class DesktopFileTransferTests:AppControllerTestCase {
    private var fixture:UnsafeMutableRawPointer?,source:Session?
    private var endpoint = "",hostID = "",ids:[String] = []
    private var root:URL!,remote:URL!,downloads:URL!
    private var window:NSWindow!
    private var drawer:DesktopSftpDrawer?
    override func setUpWithError() throws {
        try super.setUpWithError()
        var status:Int32 = 0; fixture = hb_test_sshd_start(&status)
        guard let fixture else { throw XCTSkip("Isolated sshd unavailable: \(status)") }
        var options = hb_ssh_opts(); hb_test_sshd_options(fixture,&options)
        let key = try XCTUnwrap(hb_obj_new("key")),host = try XCTUnwrap(hb_obj_new("host")),known = try XCTUnwrap(hb_obj_new("known"))
        defer { hb_obj_free(key); hb_obj_free(host); hb_obj_free(known) }
        hb_obj_set_str(key,"name","Desktop files fixture"); hb_obj_set_str(key,"kind","ed25519")
        XCTAssertEqual(hb_vault_create_key(Vault.shared.vault,key,options.target.privkey,nil),HB_OK)
        hb_obj_set_str(host,"name","Desktop files fixture"); hb_obj_set_str(host,"proto","ssh")
        hb_obj_set_str(host,"address",options.target.host); hb_obj_set_str(host,"user",options.target.user)
        hb_obj_set_int(host,"port",Int64(options.target.port)); hb_obj_set_str(host,"auth","key"); hb_obj_set_str(host,"key_id",hb_obj_id(key))
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK)
        hb_obj_set_str(known,"line",options.known_lines?[0]); XCTAssertEqual(hb_vault_put(Vault.shared.vault,known),HB_OK)
        hostID = hb_obj_id(host).str; ids = [hostID,hb_obj_id(key).str,hb_obj_id(known).str]
        let source = Session(sshOpts:&options,rows:24,cols:80,scrollback:0); self.source = source
        let connected = expectation(description:"verified SSH fixture")
        source.onEvent = { [weak self] event in
            if event.type == HB_SESS_EV_ENDPOINT { self?.endpoint = event.text.str }
            if event.type == HB_SESS_EV_CONNECTED { connected.fulfill() }
        }
        source.drain(); wait(for:[connected],timeout:12); XCTAssertFalse(endpoint.isEmpty)
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        remote = root.appendingPathComponent("Desktop"); downloads = root.appendingPathComponent("Downloads")
        for directory in [remote!,downloads!] { try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true) }
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:620,height:780),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.makeKeyAndOrderFront(nil)
    }
    override func tearDownWithError() throws {
        drawer?.dispose(); drawer = nil; window?.close(); window = nil
        source?.onEvent = nil; source?.free_(); source = nil
        ids.forEach { Vault.shared.delete($0) }
        if let fixture { hb_test_sshd_stop(fixture) }; fixture = nil
        if let root { try? FileManager.default.removeItem(at:root) }
        try super.tearDownWithError()
    }
    private var target:SessionUploadJob.Target { .init(hostID:hostID,quickTarget:nil,endpoint:endpoint) }
    func testDrawerControlsAcrossThemesAndWindowSizes() throws {
        let surface = NSView()
        window.contentView = surface
        let context = DesktopFileTransferController.Context(target:target,directory:remote.path)
        let controller = DesktopFileTransferController(surface:{ surface },context:{ context },
            unavailable:{ XCTFail("Expected a verified SSH route") },saveDirectory:{ _ in true })
        defer { controller.invalidate() }
        let file = remote.appendingPathComponent("release notes.txt")
        try Data("sample".utf8).write(to:file)
        controller.showDrawer()
        let panel = try XCTUnwrap(controller.drawer)
        let pane = panel.browser.panes[1]
        settle { pane.shown.contains { $0.name == file.lastPathComponent } }
        func children(_ view:NSView) -> [NSView] { [view] + view.subviews.flatMap(children) }
        try ThemeCapture.run(in:window,widths:[900,1440]) { name in
            XCTAssertEqual(panel.frame.maxX,surface.bounds.maxX,accuracy:1)
            XCTAssertEqual(panel.frame.width,min(620,surface.bounds.width*0.68),accuracy:1)
            XCTAssertEqual(pane.container.frame.width,panel.browser.bounds.width,accuracy:1)
            for id in ["desktop-files-directory","desktop-files-save-default","desktop-files-download"] {
                let control = try XCTUnwrap(children(panel).first { $0.accessibilityIdentifier() == id })
                XCTAssertFalse(control.isHiddenOrHasHiddenAncestor)
                XCTAssertFalse(control.visibleRect.isEmpty)
                XCTAssertTrue(control.visibleRect.insetBy(dx:-1,dy:-1).contains(control.bounds),id)
                if let button = control as? HBtn {
                    XCTAssertGreaterThanOrEqual(button.bounds.height,button.paddedContentSize.height)
                    XCTAssertGreaterThanOrEqual(button.bounds.width,button.paddedContentSize.width)
                } else if let path = control as? NSTextField {
                    XCTAssertEqual(path.stringValue,remote.path)
                    XCTAssertEqual(path.lineBreakMode,.byTruncatingMiddle)
                }
            }
            try ThemeCapture.snapshot(panel,name:"vnc-files-"+name)
        }
    }
    func testUnavailableRouteRejectsUploadAndDrawer() {
        var prompts = 0
        let controller = DesktopFileTransferController(surface:{ self.window.contentView },context:{ nil },
            unavailable:{ prompts += 1 },saveDirectory:{ _ in false })
        XCTAssertFalse(controller.drop([root.appendingPathComponent("local.txt")]))
        controller.showDrawer()
        XCTAssertEqual(prompts,2)
        XCTAssertNil(controller.drawer)
        XCTAssertNil(controller.job)
    }
    private func settle(_ condition:()->Bool,file:StaticString = #filePath,line:UInt = #line) {
        let deadline = Date(timeIntervalSinceNow:12)
        while !condition(),Date()<deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01)) }
        XCTAssertTrue(condition(),file:file,line:line)
    }
    func testDesktopDrawerUsesAFullWidthRemotePaneAndDownloadsSelectedFilesOverSftp() throws {
        let file = remote.appendingPathComponent("a ' desktop file.bin"),data = Data((0..<1_048_576).map { UInt8(truncatingIfNeeded:$0*11) })
        try data.write(to:file)
        let drawer = DesktopSftpDrawer(target:target,directory:remote.path,downloadDirectory:downloads,
            notifications:NotifyCenter(system:NoopSystemNotifier()),saveDirectory:{ _ in true })
        self.drawer = drawer; window.contentView = drawer; drawer.connect()
        let pane = drawer.browser.panes[1]
        settle { pane.shown.contains { $0.name == file.lastPathComponent } }
        for _ in 0..<3 { drawer.layoutSubtreeIfNeeded() }
        XCTAssertTrue(drawer.browser.panes[0].container.isHidden)
        XCTAssertEqual(pane.container.frame.width,drawer.browser.bounds.width,accuracy:0.5)
        let index = try XCTUnwrap(pane.shown.firstIndex { $0.name == file.lastPathComponent })
        pane.table.selectRowIndexes(IndexSet(integer:index),byExtendingSelection:false)
        drawer.downloadSelection()
        settle { !drawer.browser.xers.isEmpty }
        let job = try XCTUnwrap(drawer.browser.xers.first); job.notifyResult = false; job.recordResult = false
        settle { job.state != .run }
        XCTAssertEqual(job.state,.done,job.err ?? "")
        XCTAssertEqual(try Data(contentsOf:downloads.appendingPathComponent(file.lastPathComponent)),data)
        XCTAssertNil(window.attachedSheet)
    }
    func testDesktopUploadsUseTheSameNativeAtomicTransferAndProgressSurface() throws {
        let surface = NSView(); window.contentView = surface
        let file = root.appendingPathComponent("desktop upload.txt"),data = Data("desktop upload".utf8)
        try data.write(to:file)
        let context = DesktopFileTransferController.Context(target:target,directory:remote.path)
        let controller = DesktopFileTransferController(surface:{ surface },context:{ context },unavailable:{ XCTFail("Unexpected unavailable route") },saveDirectory:{ _ in true })
        defer { controller.invalidate() }
        let existing = remote.appendingPathComponent("existing.txt")
        try data.write(to:existing)
        controller.showDrawer()
        let pane = try XCTUnwrap(controller.drawer?.browser.panes[1])
        settle { pane.shown.contains { $0.name == existing.lastPathComponent } }
        XCTAssertFalse(pane.shown.contains { $0.name == file.lastPathComponent })
        XCTAssertTrue(controller.drop([file])); let job = try XCTUnwrap(controller.job)
        settle { job.finished }
        XCTAssertEqual(job.state,.done,job.error ?? "")
        XCTAssertEqual(try Data(contentsOf:remote.appendingPathComponent(file.lastPathComponent)),data)
        XCTAssertTrue(surface.subviews.contains { $0.accessibilityIdentifier() == "session-transfer-progress" })
        settle { pane.shown.contains { $0.name == file.lastPathComponent } }
        XCTAssertNotNil(controller.drawer?.superview)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53))
        NSApp.postEvent(escape,atStart:true)
        if let next = NSApp.nextEvent(matching:.any,until:Date(timeIntervalSinceNow:0.1),inMode:.default,dequeue:true) { NSApp.sendEvent(next) }
        XCTAssertNil(controller.drawer?.superview)
    }
    func testAChangedVerifiedEndpointCannotListOrDownloadRemoteFiles() throws {
        let changed = SessionUploadJob.Target(hostID:hostID,quickTarget:nil,endpoint:String(repeating:"0",count:64))
        let drawer = DesktopSftpDrawer(target:changed,directory:remote.path,downloadDirectory:downloads,saveDirectory:{ _ in true })
        self.drawer = drawer; window.contentView = drawer; drawer.connect()
        let pane = drawer.browser.panes[1]
        settle { pane.devState.contains("error=true") }
        XCTAssertFalse(pane.ctl?.verifiedEndpointIdentity.isEmpty ?? true)
        XCTAssertNil(pane.fs); XCTAssertTrue(pane.shown.isEmpty)
        XCTAssertEqual(pane.state,.conn)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:downloads.path),[])
    }
}
