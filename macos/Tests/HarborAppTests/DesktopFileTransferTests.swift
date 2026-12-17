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
            XCTAssertTrue([CGFloat(900),1440].contains(surface.bounds.width),name)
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
    func testRemoteAppShortcutStartsOneTunnelAndReleasesOnHandshakeFailure() throws {
        let host = try XCTUnwrap(hb_obj_new("host"))
        defer { hb_obj_free(host) }
        hb_obj_set_str(host,"proto","rdp")
        hb_obj_set_str(host,"address","127.0.0.1")
        hb_obj_set_str(host,"user","fixture")
        hb_obj_set_str(host,"auth","password")
        hb_obj_set_str(host,"tunnel","ssh")
        hb_obj_set_str(host,"via",hostID)
        let id = hb_obj_id(host).str
        ids.append(id)
        let favorites = RemoteAppFavorites(dataDir:Vault.shared.dataDir,hostID:id)
        try favorites.update("||Editor",add:true)
        defer { try? FileManager.default.removeItem(at:favorites.file) }
        let proxy = try RemoteAppShortcut.install("||Editor",favorites:favorites,applications:root,harbor:Bundle.main.bundleURL)
        let path = try XCTUnwrap(Bundle(url:proxy)?.infoDictionary?["HarborShortcut"] as? String)
        let url = URL(fileURLWithPath:path)
        defer { try? FileManager.default.removeItem(at:url) }
        let application = App()
        application.win = MainWindow(startServices:false)
        defer { application.mainWindows.forEach { w in w.tabs.forEach { $0.kill() }; w.close() } }
        func readable(_ fd:Int32) -> Bool {
            var event = pollfd(fd:fd,events:Int16(POLLIN),revents:0)
            return poll(&event,1,0)>0 && event.revents & Int16(POLLIN) != 0
        }
        for attempt in 1...2 {
            var listener = socket(AF_INET,SOCK_STREAM,0)
            guard listener >= 0 else { return XCTFail("Loopback socket unavailable") }
            defer { if listener >= 0 { Darwin.close(listener) } }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            var length = socklen_t(address.sin_len)
            try withUnsafeMutablePointer(to:&address) { ptr in
                try ptr.withMemoryRebound(to:sockaddr.self,capacity:1) {
                    guard Darwin.bind(listener,$0,length)==0, listen(listener,4)==0,
                          getsockname(listener,$0,&length)==0 else { throw POSIXError(.EIO) }
                }
            }
            hb_obj_set_int(host,"port",Int64(UInt16(bigEndian:address.sin_port)))
            XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK)
            XCTAssertEqual(hb_vault_set_secret(Vault.shared.vault,id,"password","fixture"),HB_OK)
            application.application(NSApp,open:[url,url])
            if attempt == 1 { application.enableRemoteShortcuts() }
            let tab = try XCTUnwrap(application.win.tabs.compactMap { $0 as? DesktopTab }.last)
            XCTAssertEqual(tab.remoteAppRequest?.program,"||Editor")
            settle { readable(listener) }
            guard readable(listener) else { return }
            let client = accept(listener,nil,nil)
            let failure = errno
            guard client >= 0 else { return XCTFail("Attempt \(attempt), listener \(listener), accept errno \(failure)") }
            defer { Darwin.close(client) }
            var bytes = [UInt8](repeating:0,count:7)
            settle { recv(client,&bytes,7,MSG_PEEK | MSG_DONTWAIT)==7 }
            XCTAssertEqual(Array(bytes.prefix(2)),[3,0])
            XCTAssertEqual(bytes[5],0xe0)
            let state = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(tab.devState.utf8)) as? [String:Any])
            XCTAssertEqual(state["useTunnel"] as? Bool,true)
            let bound = try XCTUnwrap(state["boundPort"] as? Int)
            XCTAssertGreaterThan(bound,0)
            XCTAssertNotEqual(bound,Int(UInt16(bigEndian:address.sin_port)))
            application.application(NSApp,open:[url])
            XCTAssertEqual(application.win.tabs.compactMap { $0 as? DesktopTab }.count,attempt)
            XCTAssertNotNil(tab.shortcutKey)
            XCTAssertFalse(readable(listener))
            Darwin.close(listener)
            listener = -1
            shutdown(client,SHUT_RDWR)
            settle { tab.shortcutKey == nil }
        }
    }

    func testLiveVNCClipboardDirections() throws {
        try exerciseClipboard(extended:false)
        try exerciseClipboard(extended:true)
    }
    private func exerciseClipboard(extended:Bool) throws {
        guard let path = ProcessInfo.processInfo.environment["HARBOR_VNC_FIXTURE"] else {
            throw XCTSkip("Set HARBOR_VNC_FIXTURE to the loopback test server")
        }
        let server = Process(), pipe = Pipe()
        server.executableURL = URL(fileURLWithPath:path)
        server.environment = ["HARBOR_VNC_CLIP_TEST":extended ? "extended" : "legacy"]
        server.standardOutput = pipe
        try server.run()
        defer {
            if server.isRunning { server.terminate() }
            server.waitUntilExit()
        }
        var options = hb_rd_opts()
        options.proto = HB_RD_VNC
        options.audio = true
        options.width = 1920
        options.height = 1080
        options.port = try XCTUnwrap(Int32(String(decoding:pipe.fileHandleForReading.availableData,as:UTF8.self)
            .trimmingCharacters(in:.whitespacesAndNewlines)))
        let rd = try XCTUnwrap("127.0.0.1".withCString { host in
            "fixture".withCString { password in
                options.host = host
                options.password = password
                return hb_rd_new(&options)
            }
        })
        defer { hb_rd_close(rd); hb_rd_free(rd) }
        var texts = [String]()
        func waitForBlock(_ index:Int?) throws {
            let deadline = Date(timeIntervalSinceNow:5)
            while Date() < deadline {
                var event = hb_rd_event()
                while hb_rd_next_event(rd,&event) {
                    defer { hb_rd_event_clear(&event) }
                    if event.type == HB_RD_EV_CLIPBOARD { texts.append(event.text.str) }
                    if event.type == HB_RD_EV_FRAME {
                        var pixels: UnsafePointer<UInt8>?
                        var w:Int32 = 0, h:Int32 = 0, stride:Int32 = 0
                        guard hb_rd_fb_lock(rd,&pixels,&w,&h,&stride) else { continue }
                        defer { hb_rd_fb_unlock(rd) }
                        XCTAssertEqual(w,640)
                        XCTAssertEqual(h,480)
                        guard let index else { return }
                        guard let pixels, w == 640, h == 480 else { continue }
                        let offset = 16*Int(stride)+(index*32+16)*4
                        if pixels[offset] > 64 {
                            XCTAssertGreaterThan(pixels[offset],230,"Unexpected client text in round \(index)")
                            return
                        }
                    }
                }
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
            }
            XCTFail("VNC server did not acknowledge round \(String(describing:index))")
            throw CocoaError(.fileReadUnknown)
        }
        try waitForBlock(nil)
        for (i,policy) in [HB_RD_CLIP_BOTH,HB_RD_CLIP_SEND,HB_RD_CLIP_RECEIVE,HB_RD_CLIP_NONE].enumerated() {
            texts.removeAll()
            hb_rd_set_clipboard_policy(rd,policy)
            hb_rd_clipboard(rd,extended ? "\u{4e2d}\u{1f30a}" : "caf\u{e9}")
            hb_rd_key(rd,UInt32(49+i),0,true)
            hb_rd_key(rd,UInt32(49+i),0,false)
            try waitForBlock(i)
            XCTAssertEqual(texts,i == 0 || i == 2 ? [extended ? "\u{6587}\u{1f30a}" : "ol\u{e9}"] : [])
        }
        XCTAssertEqual(hb_rd_audio_bytes(rd),0)
    }

    func testLiveVNCDirect() throws { try exerciseVNC(tunnel:false) }
    func testLiveVNCTunnel() throws { try exerciseVNC(tunnel:true) }
    func testGuestVNCTunnelDesktopRoundTrip() throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["HARBOR_GUEST_HOST"] else { throw XCTSkip("Requires a disposable SSH/VNC guest") }
        let user = try XCTUnwrap(env["HARBOR_GUEST_USER"])
        let password = try XCTUnwrap(env["HARBOR_GUEST_PASSWORD"])
        let pin = try XCTUnwrap(env["HARBOR_GUEST_KNOWN_HOST"])
        let vncPassword = try XCTUnwrap(env["HARBOR_GUEST_VNC_PASSWORD"])
        func save(_ object:OpaquePointer) throws -> String {
            guard hb_vault_put(Vault.shared.vault,object) == HB_OK else { throw CocoaError(.fileWriteUnknown) }
            let id = hb_obj_id(object).str
            ids.append(id)
            return id
        }
        let known = try XCTUnwrap(hb_obj_new("known"))
        defer { hb_obj_free(known) }
        hb_obj_set_str(known,"line",pin)
        _ = try save(known)
        func host(_ proto:String,_ address:String,_ port:Int64,_ secret:String,via:String? = nil) throws -> String {
            let object = try XCTUnwrap(hb_obj_new("host"))
            defer { hb_obj_free(object) }
            hb_obj_set_str(object,"name","Guest "+proto)
            hb_obj_set_str(object,"proto",proto)
            hb_obj_set_str(object,"address",address)
            hb_obj_set_int(object,"port",port)
            hb_obj_set_str(object,"auth","password")
            if let via {
                hb_obj_set_str(object,"tunnel","ssh")
                hb_obj_set_str(object,"via",via)
            } else {
                hb_obj_set_str(object,"user",user)
            }
            let id = try save(object)
            XCTAssertEqual(hb_vault_set_secret(Vault.shared.vault,id,"password",secret),HB_OK)
            return id
        }
        let ssh = try host("ssh",address,try XCTUnwrap(Int64(env["HARBOR_GUEST_PORT"] ?? "22")),password)
        let vnc = try host("vnc","127.0.0.1",5901,vncPassword,via:ssh)
        let app = App(), previous = NSApp.delegate
        app.win = MainWindow(startServices:false)
        NSApp.delegate = app
        defer {
            app.win.tabs.forEach { $0.kill() }
            app.win.close()
            NSApp.delegate = previous
        }
        app.win.makeKeyAndOrderFront(nil)
        let tab = try XCTUnwrap(app.win.installRestoredTab(.init(kind:.vnc,title:"Guest",hostID:vnc),at:app.win.tabs.count) as? DesktopTab)
        XCTAssertTrue(tab.restoreWithoutInteraction())
        settle {
            let state = try? JSONSerialization.jsonObject(with:Data(tab.devState.utf8)) as? [String:Any]
            return state?["connected"] as? Bool == true && (state?["frameNotifications"] as? Int ?? 0) > 0
        }
        XCTAssertEqual(tab.fileTransferContext()?.target.hostID,ssh)
        let files = try XCTUnwrap(tab.remoteMenuEntries(.forwarding).first { $0.title == L("远端桌面文件…") })
        try XCTUnwrap(files.fire)()
        func find(_ view:NSView) -> DesktopSftpDrawer? {
            (view as? DesktopSftpDrawer) ?? view.subviews.compactMap(find).first
        }
        let panel = try XCTUnwrap(find(try XCTUnwrap(app.win.contentView)))
        let local = panel.browser.panes[0], pane = panel.browser.panes[1]
        settle { local.state == .browse && pane.state == .browse }
        XCTAssertEqual((pane.cwd as NSString?)?.lastPathComponent,"Desktop")
        local.browseTo(downloads.path,nav:false)
        func inTestDirectory() -> Bool {
            guard let path = local.cwd else { return false }
            return URL(fileURLWithPath:path).resolvingSymlinksInPath().path == downloads.resolvingSymlinksInPath().path
        }
        settle { inTestDirectory() }
        guard inTestDirectory() else { return }
        let name = "Harbor-"+UUID().uuidString+" \u{6587}\u{4ef6}.bin"
        let file = root.appendingPathComponent(name)
        var data = Data()
        for i in 0..<48 { data.append(Data(repeating:UInt8(i),count:65536)) }
        data.append(Data(repeating:255,count:17))
        try data.write(to:file)
        XCTAssertTrue(tab.dropDesktopFiles([file]))
        settle { pane.shown.contains { $0.name == name } }
        let row = try XCTUnwrap(pane.shown.firstIndex { $0.name == name })
        pane.table.selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false)
        panel.downloadSelection()
        settle { !panel.browser.xers.isEmpty }
        let job = try XCTUnwrap(panel.browser.xers.first)
        job.notifyResult = false; job.recordResult = false
        settle { job.state != .run }
        XCTAssertEqual(job.state,.done,job.err ?? "")
        XCTAssertEqual(try Data(contentsOf:downloads.appendingPathComponent(name)),data)
    }
    private func exerciseVNC(tunnel:Bool) throws {
        guard let path = ProcessInfo.processInfo.environment["HARBOR_VNC_FIXTURE"] else {
            throw XCTSkip("Set HARBOR_VNC_FIXTURE to the loopback test server")
        }
        let server = Process(), pipe = Pipe()
        server.executableURL = URL(fileURLWithPath:path)
        server.standardOutput = pipe
        try server.run()
        defer {
            if server.isRunning { server.terminate() }
            server.waitUntilExit()
        }
        let port = try XCTUnwrap(Int64(String(decoding:pipe.fileHandleForReading.availableData,as:UTF8.self)
            .trimmingCharacters(in:.whitespacesAndNewlines)))
        let host = try XCTUnwrap(hb_obj_new("host"))
        defer { hb_obj_free(host) }
        hb_obj_set_str(host,"name","Local VNC fixture")
        hb_obj_set_str(host,"proto","vnc")
        hb_obj_set_str(host,"address","127.0.0.1")
        hb_obj_set_int(host,"port",port)
        hb_obj_set_str(host,"auth","password")
        if tunnel {
            hb_obj_set_str(host,"via",hostID)
            hb_obj_set_str(host,"tunnel","ssh")
            hb_obj_set_str(host,"vnc_file_directory",remote.path)
        }
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK)
        let id = hb_obj_id(host).str
        ids.append(id)
        XCTAssertEqual(hb_vault_set_secret(Vault.shared.vault,id,"password","fixture"),HB_OK)
        let store = HostStore()
        store.reload()
        let page = SSHOnboardingPage(host:try XCTUnwrap(store.hosts.first { $0.id == id }))
        defer { page.invalidate() }
        XCTAssertEqual(page.phase,.connecting)
        var attempts = 0
        page.onConnect = { host,_ in
            XCTAssertTrue(host.user.isEmpty)
            attempts += 1
        }
        page.beginConnection()
        page.failed("fixture",details:nil)
        page.startOver()
        XCTAssertEqual(attempts,2)
        let app = App(), previous = NSApp.delegate
        app.win = MainWindow(startServices:false)
        NSApp.delegate = app
        defer {
            app.win.tabs.forEach { $0.kill() }
            app.win.close()
            NSApp.delegate = previous
        }
        app.win.makeKeyAndOrderFront(nil)
        let tab = try XCTUnwrap(app.win.installRestoredTab(.init(kind:.vnc,title:"VNC",hostID:id),
                                                            at:app.win.tabs.count) as? DesktopTab)
        let vncIndex = app.win.tabs.count-1
        let untrusted = try XCTUnwrap(hb_obj_new("host"))
        defer { hb_obj_free(untrusted) }
        hb_obj_set_str(untrusted,"proto","rdp")
        hb_obj_set_str(untrusted,"address","127.0.0.1")
        hb_obj_set_int(untrusted,"port",1)
        hb_obj_set_str(untrusted,"user","fixture")
        hb_obj_set_str(untrusted,"auth","password")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,untrusted),HB_OK)
        let gatedID = hb_obj_id(untrusted).str
        ids.append(gatedID)
        XCTAssertEqual(hb_vault_set_secret(Vault.shared.vault,gatedID,"password","fixture"),HB_OK)
        let gated = try XCTUnwrap(app.win.installRestoredTab(.init(kind:.rdp,title:"RDP",hostID:gatedID),
                                                              at:app.win.tabs.count) as? DesktopTab)
        let leaf = TermTab.local(rows:24,cols:80), local = WsTab(leaf:leaf)
        app.win.appendTransferredTab(local)
        local.ws.layoutNow()
        leaf.startSession()
        let input = try XCTUnwrap(leaf.term)
        XCTAssertTrue(app.win.makeFirstResponder(input))
        let selected = app.win.selTab
        XCTAssertEqual(SessionRestoration.connectAllWithoutInteraction(in:app.win),1)
        func receivedFrame() -> Bool {
            let state = try? JSONSerialization.jsonObject(with:Data(tab.devState.utf8)) as? [String:Any]
            return state?["connected"] as? Bool == true && (state?["frameNotifications"] as? Int ?? 0) > 0
        }
        let deadline = Date(timeIntervalSinceNow:12)
        while !receivedFrame(), !tab.restorationPending, Date() < deadline {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02))
        }
        guard receivedFrame() else {
            let state = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(tab.devState.utf8)) as? [String:Any])
            return XCTFail("No VNC frame \(tab.sessionListDetail) \(state.filter { ["connected","lastRdError","frameNotifications","boundPort","proto"].contains($0.key) })")
        }
        XCTAssertTrue(gated.restorationPending)
        XCTAssertFalse(gated.running)
        XCTAssertEqual(app.win.selTab,selected)
        XCTAssertTrue(app.win.firstResponder === input)
        XCTAssertNil(app.win.attachedSheet)
        app.win.select(vncIndex)
        let display = tab.remoteMenuEntries(.display).map(\.title)
        XCTAssertTrue(display.first?.contains("640×480") == true, "\(display)")
        XCTAssertTrue(display.contains(L("真彩色 (32-bit)")))
        XCTAssertFalse(display.contains(L("增强色 (24-bit)")))
        let forwarding = tab.remoteMenuEntries(.forwarding)
        XCTAssertTrue(forwarding.contains { $0.header && $0.title == L("剪贴板仅支持纯文本") })
        XCTAssertFalse(forwarding.contains { $0.title == L("声音转发") || $0.title == L("接收远端剪贴板文件…") })
        let directions = forwarding.filter { $0.icon == "clipboard" }
        XCTAssertEqual(directions.map(\.title), RemoteDesktopSettings.Clipboard.allCases.map(\.label))
        XCTAssertEqual(directions.filter(\.checked).count,1)
        let views = tab.remoteMenuEntries(.view).map(\.title)
        XCTAssertTrue(views.contains(L("独立窗口")))
        XCTAssertFalse(views.contains(L("融合窗口模式…")))
        XCTAssertFalse(views.contains(L("Harbor Agent 配对")))
        let files = try XCTUnwrap(forwarding.first { $0.title == L("远端桌面文件…") })
        XCTAssertTrue(files.enabled && files.validate?() == true)
        if !tunnel {
            func descendants(_ view:NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
            let controls = try ["rd-open-resolution","rd-open-clipboard","rd-open-view","rd-disconnect"].map { id in
                try XCTUnwrap(descendants(tab.view).first { $0.accessibilityIdentifier() == id })
            }
            let bar = try XCTUnwrap(controls.first?.superview?.superview)
            settle { !bar.isHiddenOrHasHiddenAncestor }
            try ThemeCapture.run(in:app.win,widths:[900,1440]) { name in
                var edge:CGFloat = 0
                for control in controls {
                    let rect = bar.convert(control.bounds,from:control)
                    XCTAssertFalse(control.isHiddenOrHasHiddenAncestor)
                    XCTAssertTrue(bar.bounds.contains(rect))
                    XCTAssertGreaterThanOrEqual(rect.minX,edge + 6)
                    XCTAssertGreaterThanOrEqual(rect.width,control.intrinsicContentSize.width - 1)
                    edge = rect.maxX
                }
                try ThemeCapture.snapshot(bar,name:"vnc-toolbar-"+name)
                let root = try XCTUnwrap(app.win.contentView)
                for (control,kind) in zip(controls,["display","forwarding","view"]) {
                    let button = try XCTUnwrap(control as? NSControl)
                    defer { VMenu.close() }
                    XCTAssertTrue(button.sendAction(button.action,to:button.target))
                    let menu = try XCTUnwrap(descendants(root).compactMap { $0 as? VMenuPanel }.first)
                    let rect = root.convert(menu.bounds,from:menu)
                    XCTAssertTrue(root.bounds.contains(rect))
                    XCTAssertFalse(rect.intersects(root.convert(button.bounds,from:button)))
                    try ThemeCapture.snapshot(menu,name:"vnc-"+kind+"-"+name)
                    let marks = descendants(menu).compactMap { $0 as? NSTextField }.filter { $0.stringValue.contains("✓") }
                    XCTAssertEqual(marks.count,kind == "display" ? 2 : 1)
                    for mark in marks { XCTAssertEqual(mark.hbText,"tab-menu-text") }
                    XCTAssertTrue(button.sendAction(button.action,to:button.target))
                    XCTAssertFalse(VMenu.isOpen(in:app.win))
                }
            }
        }
        let file = root.appendingPathComponent("VNC upload.txt")
        let bytes = Data("test payload".utf8)
        try bytes.write(to:file)
        if tunnel {
            XCTAssertEqual(tab.fileTransferContext()?.target.hostID,hostID)
            try XCTUnwrap(files.fire)()
            func findDrawer(_ view:NSView) -> DesktopSftpDrawer? {
                if let drawer = view as? DesktopSftpDrawer { return drawer }
                return view.subviews.compactMap(findDrawer).first
            }
            let panel = try XCTUnwrap(findDrawer(try XCTUnwrap(app.win.contentView)))
            XCTAssertTrue(tab.dropDesktopFiles([file]))
            let target = remote.appendingPathComponent(file.lastPathComponent)
            settle { (try? Data(contentsOf:target)) == bytes }
            settle { panel.browser.panes[1].shown.contains { $0.name == file.lastPathComponent } }
            hb_obj_set_str(host,"tunnel","")
            XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK)
            XCTAssertNil(tab.fileTransferContext())
            XCTAssertFalse(tab.dropDesktopFiles([file]))
            XCTAssertNil(panel.superview)
            if let sheet = app.win.attachedSheet { app.win.endSheet(sheet) }
        } else {
            XCTAssertNil(tab.fileTransferContext())
            XCTAssertFalse(tab.dropDesktopFiles([file]))
            settle { app.win.attachedSheet != nil }
            if let sheet = app.win.attachedSheet { app.win.endSheet(sheet) }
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
