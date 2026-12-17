import AppKit
import ImageIO
import CHarbor
import HarborKit
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class RemoteAppWindowTests: XCTestCase {
    private func fixture(origin: CGPoint = CGPoint(x:100,y:900), present:Bool = false) throws -> (RdSession, RemoteAppWindows) {
        _ = NSApplication.shared
        var opts = hb_rd_opts(); opts.proto = HB_RD_VNC; opts.port = 1
        let session = "127.0.0.1".withCString { opts.host = $0; return RdSession(opts:&opts) }
        session.stopSource()
        guard let windows = RemoteAppWindows(session:session,origin:origin,pixelsPerPoint:2,present:present) else {
            session.free_(); throw XCTSkip("Metal unavailable")
        }
        return (session,windows)
    }
    func testLateRestoreCannotStealFocusFromNewerWindowChoice() throws {
        let (session,windows) = try fixture(present:true)
        let policy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.accessory)
        defer { NSApp.setActivationPolicy(policy) }
        NSApp.activate(ignoringOtherApps:true)
        defer { windows.invalidate(); session.free_() }
        windows.onControl = { _,_,_ in true }
        try window(windows,changes:["show":2])
        try window(windows,id:20,generation:2,changes:["x":500])
        XCTAssertNil(windows.focus(10,generation:1))
        XCTAssertEqual(windows.focus(20,generation:2),20)
        let current = try XCTUnwrap(windows.entries[20])
        let deadline = CACurrentMediaTime()+3
        while !current.window.isKeyWindow && CACurrentMediaTime()<deadline { pumpWindowEvents(0.01) }
        XCTAssertTrue(current.window.isKeyWindow)
        try window(windows)
        pumpWindowEvents(0.1)
        XCTAssertTrue(current.window.isKeyWindow)
        XCTAssertTrue(current.window.firstResponder === current.canvas)
        let restored = try XCTUnwrap(windows.entries[10])
        try window(windows,changes:["show":2])
        XCTAssertNil(windows.focus(10,generation:1))
        try window(windows)
        pumpWindowEvents(0.1)
        XCTAssertTrue(restored.window.isKeyWindow)
        try window(windows,id:20,generation:2,changes:["show":2])
        XCTAssertNil(windows.focus(20,generation:2))
        try window(windows,id:30,generation:3,changes:["x":950])
        let clicked = try XCTUnwrap(windows.entries[30])
        clicked.window.makeKeyAndOrderFront(nil)
        pumpWindowEvents(0.1)
        XCTAssertTrue(clicked.window.isKeyWindow)
        try window(windows,id:20,generation:2)
        pumpWindowEvents(0.1)
        XCTAssertTrue(clicked.window.isKeyWindow)
    }

    private func send(_ windows: RemoteAppWindows, stage: hb_rd_rail_stage, id: UInt64 = 10, generation: UInt64 = 1, json: [String: Any]? = nil) throws {
        var ev = hb_rd_event(); ev.type = HB_RD_EV_RAIL; ev.code = Int32(stage.rawValue); ev.id = id; ev.done = generation
        if let json {
            let data = try JSONSerialization.data(withJSONObject:json)
            try XCTUnwrap(String(data:data,encoding:.utf8)).withCString { ev.text = UnsafeMutablePointer(mutating:$0); windows.receive(ev) }
        } else { windows.receive(ev) }
    }
    private func drag(_ windows: RemoteAppWindows, type: Int = 9, interaction: UInt64 = 1, generation: UInt64 = 1, start: Bool = true) throws {
        var event = hb_rd_event(); event.type = HB_RD_EV_RAIL; event.code = Int32(HB_RD_RAIL_LOCAL_MOVE.rawValue)
        event.id = 10; event.done = generation; event.total = interaction
        let data = try JSONSerialization.data(withJSONObject:["start":start,"type":type,"x":7,"y":8])
        String(decoding:data,as:UTF8.self).withCString { event.text = UnsafeMutablePointer(mutating:$0); windows.receive(event) }
    }
    private func mouse(_ type: NSEvent.EventType, window: NSWindow, remote: CGPoint) throws -> NSEvent {
        let screen = CGPoint(x:100+remote.x/2,y:900-remote.y/2)
        return try XCTUnwrap(NSEvent.mouseEvent(with:type,location:window.convertPoint(fromScreen:screen),modifierFlags:[],timestamp:0,
            windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseUp ? 0 : 1))
    }
    private func window(_ windows: RemoteAppWindows, id: UInt32 = 10, generation: UInt64 = 1, changes: [String: Any] = [:]) throws {
        var json: [String: Any] = ["id":id,"owner":0,"style":0,"extended_style":0,"show":5,"title":"Editor",
            "x":20,"y":40,"width":400,"height":200,"client_x":20,"client_y":40,"client_width":400,"client_height":200,
            "client_delta_x":0,"client_delta_y":0,"visible_x":20,"visible_y":40,
            "rects_known":false,"visibility_known":true,"client_offset_known":true,"rects":[],"visibility":[[0,0,400,200]]]
        json.merge(changes) { _,new in new }
        try send(windows,stage:HB_RD_RAIL_WINDOW,id:UInt64(id),generation:generation,json:json)
    }
    private func icon(_ windows: RemoteAppWindows, id: UInt64 = 10, generation: UInt64 = 1, big: Bool = false, size: Int32 = 2, bytes: inout [UInt8]) {
        var event = hb_rd_event(); event.type = HB_RD_EV_RAIL; event.code = Int32(HB_RD_RAIL_WINDOW_ICON.rawValue)
        event.id = id; event.done = generation; event.x = big ? 1 : 0; event.w = size; event.h = size
        bytes.withUnsafeMutableBufferPointer { event.px = $0.baseAddress; windows.receive(event) }
    }
    func testWindowIconsOwnStraightAlphaPixelsAndMenuUsesTheLargeIconWithoutTinting() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows)
        var small: [UInt8] = [11,22,33,44,55,66,77,88,99,110,121,132,143,154,165,176]
        let expected = small
        icon(windows,bytes:&small); small[0] = 222
        let entry = try XCTUnwrap(windows.entries[10]), first = try XCTUnwrap(entry.smallIcon)
        XCTAssertEqual(Array(first.pixels.dataProvider!.data! as Data),expected)
        XCTAssertEqual(first.pixels.alphaInfo,.first); XCTAssertEqual(first.pixels.width,2)
        XCTAssertFalse(first.image.isTemplate); XCTAssertTrue(entry.window.miniwindowImage === first.image)
        var large = [UInt8](repeating:255,count:64*64*4)
        icon(windows,big:true,size:64,bytes:&large)
        let preferred = try XCTUnwrap(windows.entries[10]?.icon)
        XCTAssertEqual(preferred.pixels.width,64); XCTAssertEqual(preferred.image.size,NSSize(width:64,height:64))
        let item = try XCTUnwrap(windows.windowMenuEntries().first)
        XCTAssertTrue(item.image === preferred.image)
        let row = VMenuItem(item.title,red:false,enabled:true,entry:item,style:.remote)
        XCTAssertTrue(row.subviews.compactMap { $0 as? NSImageView }.first?.image === preferred.image)
        let plain = VMenuItem("Plain",red:false,enabled:true)
        XCTAssertTrue(plain.subviews.compactMap { $0 as? NSImageView }.isEmpty)
        let symbol = VMenuItem("Symbol",red:false,enabled:true,entry:VMenuEntry("Symbol",icon:"monitor"))
        XCTAssertNotNil(symbol.subviews.compactMap { $0 as? NSImageView }.first?.image)
        icon(windows,bytes:&small)
        XCTAssertTrue(windows.entries[10]?.icon?.image === preferred.image,"A later small icon must not replace its high-resolution counterpart")
        try window(windows,changes:["title":"New title"])
        XCTAssertTrue(windows.entries[10]?.icon?.image === preferred.image)
    }
    func testIconEventsCannotAttachToAnotherGenerationSessionOrDeletedWindow() throws {
        let (session,windows) = try fixture(), (otherSession,other) = try fixture()
        defer { windows.invalidate(); session.free_(); other.invalidate(); otherSession.free_() }
        try window(windows); try window(other)
        var bytes = [UInt8](repeating:255,count:16)
        icon(windows,id:999,bytes:&bytes); icon(windows,generation:99,bytes:&bytes)
        XCTAssertNil(windows.entries[10]?.icon)
        icon(windows,bytes:&bytes); XCTAssertNotNil(windows.entries[10]?.icon); XCTAssertNil(other.entries[10]?.icon)
        let oldMenu = try XCTUnwrap(windows.windowMenuEntries().first)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED)
        icon(windows,bytes:&bytes); XCTAssertTrue(windows.entries.isEmpty)
        try window(windows,generation:2)
        var controls = 0; windows.onControl = { _,_,_ in controls += 1; return true }
        oldMenu.fire?(); XCTAssertEqual(controls,0)
        icon(windows,bytes:&bytes); XCTAssertNil(windows.entries[10]?.icon)
        icon(windows,generation:2,bytes:&bytes); XCTAssertNotNil(windows.entries[10]?.icon)
        try send(windows,stage:HB_RD_RAIL_CLEARED)
        icon(windows,generation:2,bytes:&bytes); XCTAssertTrue(windows.entries.isEmpty)
    }
    func testMalformedIconsDoNotReplaceTheLastValidImage() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows); var bytes = [UInt8](repeating:255,count:16)
        icon(windows,bytes:&bytes); let original = try XCTUnwrap(windows.entries[10]?.icon)
        for size: Int32 in [0,-1,257,Int32.max] { icon(windows,size:size,bytes:&bytes) }
        icon(windows,id:UInt64.max,bytes:&bytes)
        var event = hb_rd_event(); event.type = HB_RD_EV_RAIL; event.code = Int32(HB_RD_RAIL_WINDOW_ICON.rawValue)
        event.id = 10; event.done = 1; event.w = 2; event.h = 2
        windows.receive(event)
        XCTAssertTrue(windows.entries[10]?.icon?.image === original.image)
    }
    func testWindowLifecycleRetainsNativeIdentityAndWaitsForDeleteReceipt() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        var controls: [RemoteAppWindows.Control] = []
        windows.onControl = { id,generation,control in XCTAssertEqual(id,10); XCTAssertEqual(generation,1); controls.append(control); return true }
        try window(windows)
        let first = try XCTUnwrap(windows.entries[10]); XCTAssertEqual(first.window.frame,CGRect(x:110,y:780,width:200,height:100))
        XCTAssertEqual(first.window.styleMask,.borderless); XCTAssertFalse(first.window.isOpaque)
        try window(windows,changes:["title":"Updated","x":60])
        XCTAssertTrue(windows.entries[10]?.window === first.window); XCTAssertEqual(first.window.title,"Updated")
        XCTAssertTrue(controls.isEmpty,"Peer geometry must not echo a move command")
        first.window.performClose(nil)
        XCTAssertEqual(controls,[.close]); XCTAssertNotNil(windows.entries[10],"Queueing close is not a server close receipt")
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED,generation:2); XCTAssertNotNil(windows.entries[10])
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED); XCTAssertNil(windows.entries[10])
        XCTAssertEqual(controls,[.close],"Local teardown must not send another close")
        try window(windows); XCTAssertTrue(windows.entries.isEmpty,"Late snapshot must not resurrect a deleted generation")
    }
    func testReusedIDsAndInvalidatedSessionsRejectOldNativeCallbacks() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        var calls: [(UInt64,RemoteAppWindows.Control)] = []
        windows.onControl = { _,gen,action in calls.append((gen,action)); return true }
        try window(windows)
        let old = try XCTUnwrap(windows.entries[10]), staleClose = old.window.onCloseRequest, staleActivate = old.window.onActivate
        try window(windows,generation:2,changes:["title":"Replacement"])
        let replacement = try XCTUnwrap(windows.entries[10]); XCTAssertFalse(replacement.window === old.window)
        staleClose?(); staleActivate?(true); XCTAssertTrue(calls.isEmpty)
        try window(windows,generation:1,changes:["title":"Stale"]); XCTAssertEqual(replacement.window.title,"Replacement")
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED,generation:1); XCTAssertEqual(windows.entries[10]?.generation,2)
        replacement.window.performClose(nil); XCTAssertEqual(calls.count,1); XCTAssertEqual(calls.first?.0,2)
        let closed = replacement.window.onCloseRequest
        windows.invalidate(); closed?(); XCTAssertEqual(calls.count,1); XCTAssertTrue(windows.entries.isEmpty)
        try window(windows,generation:3); XCTAssertTrue(windows.entries.isEmpty)
    }
    func testNativeMoveBackBeforePeerReceiptSubmitsBothPositionsOnce() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows)
        let entry = try XCTUnwrap(windows.entries[10])
        let original = entry.state.frame
        let moved = original.offsetBy(dx:80,dy:60)
        var moves: [CGRect] = []
        windows.onControl = { _,_,control in
            if case .move(let rect) = control { moves.append(rect) }
            return true
        }
        for rect in [moved,original] {
            entry.window.setFrame(windows.nativeFrame(rect),display:false)
            entry.window.onGeometry?()
            entry.window.onGeometry?()
            XCTAssertEqual(windows.entries[10]?.state.frame,original)
        }
        XCTAssertEqual(moves,[moved,original])
    }

    func testGeometryReadOnlyAndDesktopOrderAreIndependentFromPeerReceipts() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        var controls: [RemoteAppWindows.Control] = []
        windows.onControl = { _,_,action in controls.append(action); return true }
        try window(windows); try window(windows,id:20,generation:2)
        try send(windows,stage:HB_RD_RAIL_DESKTOP,json:["active":20,"order":[20,10]])
        XCTAssertEqual(windows.active,20); XCTAssertEqual(windows.order,[20,10])
        let entry = try XCTUnwrap(windows.entries[10]), rect = CGRect(x:200,y:500,width:300,height:200)
        entry.window.setFrame(rect,display:false); entry.window.onGeometry?()
        XCTAssertEqual(controls.last,.move(CGRect(x:200,y:400,width:600,height:400)))
        XCTAssertEqual(entry.state.frame,CGRect(x:20,y:40,width:400,height:200),"A queued move must not forge a peer receipt")
        let count = controls.count
        windows.viewOnly = true; entry.window.onActivate?(true); entry.window.performClose(nil); entry.window.onGeometry?()
        XCTAssertEqual(controls.count,count)
        try send(windows,stage:HB_RD_RAIL_CLEARED); XCTAssertTrue(windows.entries.isEmpty); XCTAssertEqual(windows.order,[])
        try window(windows,generation:1); XCTAssertTrue(windows.entries.isEmpty)
        try window(windows,generation:3); XCTAssertEqual(windows.entries.count,1)
    }
    func testNativeWindowModeRequestsWaitForPeerShowStateAndRejectStaleCallbacks() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        var controls: [RemoteAppWindows.Control] = []
        windows.onControl = { _,_,action in controls.append(action); return true }
        try window(windows,changes:["style":0x00030000])
        let entry = try XCTUnwrap(windows.entries[10]), frame = entry.window.frame
        entry.window.miniaturize(nil); entry.window.zoom(nil)
        XCTAssertEqual(controls,[.minimize,.maximize]); XCTAssertFalse(entry.window.isMiniaturized)
        XCTAssertEqual(windows.entries[10]?.state.show,5); XCTAssertFalse(entry.window.remoteMaximized)
        try window(windows,changes:["style":0x00030000,"show":3])
        XCTAssertTrue(entry.window.remoteMaximized); entry.window.zoom(nil); XCTAssertEqual(controls.last,.restore)
        let menu = windows.modeMenuEntries(10,generation:1)
        XCTAssertEqual(menu.map(\.enabled),[true,false,true]); menu.last?.fire?(); XCTAssertEqual(controls.last,.restore)
        try window(windows,changes:["style":0x00030000,"show":2,"width":1,"height":1])
        XCTAssertEqual(entry.window.frame,frame,"Minimized peer geometry must not shrink the native restore frame")
        windows.focus(10,generation:1); XCTAssertEqual(controls.last,.restore)
        let count = controls.count, old = entry.window.onSystemRequest
        windows.viewOnly = true; entry.window.zoom(nil); entry.window.miniaturize(nil); entry.window.deminiaturize(nil); windows.focus(10,generation:1)
        XCTAssertEqual(controls.count,count); windows.viewOnly = false
        try window(windows,generation:2,changes:["style":0x00030000]); old?(.minimize); XCTAssertEqual(controls.count,count)
        menu.first?.fire?(); menu.last?.fire?(); XCTAssertEqual(controls.count,count)
        try window(windows,generation:2,changes:["style":0]); windows.entries[10]?.window.miniaturize(nil); windows.entries[10]?.window.zoom(nil)
        XCTAssertEqual(controls.count,count,"Dialogs without the respective style bits must not receive mode commands")
    }
    func testServerTrackLimitsScaleToNativePointsAndRejectOutdatedResizeProposals() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        var commands: [RemoteAppWindows.Control] = []; windows.onControl = { _,_,c in commands.append(c); return true }
        let limits: [String:Any] = ["max_width":1600,"max_height":900,"max_x":-10,"max_y":20,
            "min_track_width":200,"min_track_height":100,"max_track_width":800,"max_track_height":600]
        try window(windows,changes:["minmax":limits])
        let entry = try XCTUnwrap(windows.entries[10]); XCTAssertEqual(entry.window.minSize,CGSize(width:100,height:50))
        XCTAssertEqual(entry.window.maxSize,CGSize(width:400,height:300))
        XCTAssertEqual(entry.state.minmax?.maxX,-10); XCTAssertEqual(entry.state.minmax?.maxWidth,1600)
        entry.window.setFrame(CGRect(x:110,y:780,width:450,height:100),display:false); entry.window.onGeometry?()
        XCTAssertTrue(commands.isEmpty); XCTAssertEqual(entry.window.frame,windows.nativeFrame(entry.state.frame))
        entry.window.setFrame(CGRect(x:110,y:680,width:300,height:200),display:false); entry.window.onGeometry?()
        XCTAssertEqual(commands.last,.move(CGRect(x:20,y:40,width:600,height:400)))
        var zero = limits; zero["min_track_width"]=0;zero["min_track_height"]=0;zero["max_track_width"]=0;zero["max_track_height"]=0
        try window(windows,changes:["minmax":zero]); XCTAssertEqual(entry.window.minSize,CGSize(width:0.5,height:0.5))
        XCTAssertEqual(entry.window.maxSize,CGSize(width:32767.5,height:32767.5))
        var bad = limits; bad["max_track_width"]=100
        try window(windows,changes:["title":"Invalid","minmax":bad]); XCTAssertNotEqual(entry.window.title,"Invalid")
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED);try window(windows,generation:2)
        XCTAssertNil(windows.entries[10]?.state.minmax)
    }
    func testFavoriteLauncherEmbedsSelectedWindowIconAfterWindowCloses() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let favorites = RemoteAppFavorites(dataDir:root,hostID:"office")
        try favorites.update("editor.exe",add:true)
        try window(windows)
        var red = Array(repeating:[UInt8]([0,0,255,255]),count:4).flatMap { $0 }
        icon(windows,bytes:&red)
        let program = NSTextField(string:"editor.exe")
        let popup = RemoteAppFavoritesMenu(favorites,sheet:HModal(title:"Test"),program:program,
            arguments:NSTextField(),directory:NSTextField(),error:NSTextField(),windows:windows)
        let menu = try XCTUnwrap(popup.menu)
        popup.menuNeedsUpdate(menu)
        let item = try XCTUnwrap(menu.items.compactMap { $0.submenu }.first?.items.first)
        XCTAssertEqual(item.title,"Editor")
        XCTAssertNotNil(item.image)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED)
        let snapshot = try XCTUnwrap(item.representedObject as? RemoteAppIcon)
        let app = try RemoteAppShortcut.install(program.stringValue,favorites:favorites,icon:snapshot,
            applications:root.appendingPathComponent("Applications"),harbor:root.appendingPathComponent("Harbor.app"))
        let bundle = try XCTUnwrap(Bundle(url:app))
        XCTAssertEqual(bundle.infoDictionary?["CFBundleIconFile"] as? String,"RemoteApp.icns")
        let url = try XCTUnwrap(bundle.url(forResource:"RemoteApp",withExtension:"icns"))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL,nil))
        let images = (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source,$0,nil) }
        XCTAssertTrue(Set([16,32,64,128,256]).isSubset(of:Set(images.map { $0.width })))
        let bitmap = NSBitmapImageRep(cgImage:try XCTUnwrap(images.first { $0.width == 256 }))
        let color = try XCTUnwrap(bitmap.colorAt(x:128,y:128)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(color.redComponent,0.98)
        XCTAssertLessThan(color.blueComponent,0.02)
    }
    func testMixedScaleSurfaceMigration() throws {
        guard ProcessInfo.processInfo.environment["HARBOR_RAIL_MIXED_DISPLAYS"] == "1" else {
            throw XCTSkip("Requires visible displays with different backing scales")
        }
        _ = NSApplication.shared
        NSApp.finishLaunching()
        let screens = NSScreen.screens
        let first = try XCTUnwrap(screens.first)
        XCTAssertGreaterThan(Set(screens.map(\.backingScaleFactor)).count,1)
        let (session,windows) = try fixture()
        defer { windows.invalidate(); session.free_() }
        try window(windows,changes:["width":800,"height":600,"client_width":800,"client_height":600,
                                    "visibility_known":false,"visibility":[]])
        let entry = try XCTUnwrap(windows.entries[10])
        let panel = entry.window, canvas = entry.canvas
        let policy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.accessory)
        defer { panel.orderOut(nil); NSApp.setActivationPolicy(policy) }
        NSApp.activate(ignoringOtherApps:true)
        var frame = hb_rd_event()
        frame.type = HB_RD_EV_RAIL; frame.code = Int32(HB_RD_RAIL_WINDOW_FRAME.rawValue)
        frame.id = 10; frame.done = 1; frame.w = 800; frame.h = 600
        var pixels = [UInt32](repeating:0xff202830,count:800*600)
        var requested: CGRect?
        windows.onControl = { id,_,control in
            if case .move(let rect) = control { requested = rect }
            return id == 10
        }
        for screen in screens + [first] {
            requested = nil
            panel.setFrameOrigin(CGPoint(x:screen.visibleFrame.midX-panel.frame.width/2,
                                         y:screen.visibleFrame.midY-panel.frame.height/2))
            panel.makeKeyAndOrderFront(nil)
            let moved = CACurrentMediaTime()+2
            while (requested == nil || panel.screen != screen || !panel.isKeyWindow) && CACurrentMediaTime()<moved {
                pumpWindowEvents(0.01)
            }
            let rect = try XCTUnwrap(requested)
            try window(windows,changes:["x":Int(rect.minX),"y":Int(rect.minY),"width":800,"height":600,
                                        "client_width":800,"client_height":600,"visibility_known":false,"visibility":[]])
            pumpWindowEvents(0.1)
            XCTAssertEqual(panel.screen,screen)
            XCTAssertTrue(panel.isKeyWindow)
            XCTAssertTrue(windows.entries[10]?.window === panel)
            let before = canvas.presentedFrames
            pixels.withUnsafeMutableBytes {
                frame.px = $0.baseAddress!.assumingMemoryBound(to:UInt8.self)
                windows.receive(frame)
            }
            let deadline = CACurrentMediaTime()+2
            while canvas.presentedFrames == before && CACurrentMediaTime()<deadline { pumpWindowEvents(0.01) }
            XCTAssertGreaterThan(canvas.presentedFrames,before)
            let gpu = try XCTUnwrap(canvas.imageLayer as? CAMetalLayer)
            XCTAssertEqual(gpu.contentsScale,screen.backingScaleFactor)
            XCTAssertEqual(gpu.drawableSize,canvas.convertToBacking(canvas.bounds).size)
            let center = try XCTUnwrap(canvas.fbPoint(CGPoint(x:canvas.bounds.midX,y:canvas.bounds.midY)))
            XCTAssertEqual(center.0,canvas.state.x+400)
            XCTAssertEqual(center.1,canvas.state.y+300)
            print("RAIL migration display=\(screen.localizedName) drawable=\(gpu.drawableSize)")
        }
    }
    func testDynamicSurfacePresentation() throws {
        let process = ProcessInfo.processInfo
        guard let target = process.environment["HARBOR_RAIL_DISPLAY"], ["builtin","primary"].contains(target) else {
            throw XCTSkip("Set HARBOR_RAIL_DISPLAY to builtin or primary for a visible benchmark")
        }
        _ = NSApplication.shared
        NSApp.finishLaunching()
        func displayID(_ screen: NSScreen) -> CGDirectDisplayID {
            (screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        }
        let screen = try XCTUnwrap(NSScreen.screens.first {
            target == "builtin" ? CGDisplayIsBuiltin(displayID($0)) != 0 : displayID($0) == CGMainDisplayID()
        }, "Requested display unavailable")
        let id = displayID(screen)
        let markerRate = try process.environment["HARBOR_RAIL_MARKER_FPS"].map { try XCTUnwrap(Int($0)) }
        let width = markerRate == nil ? 1280 : 1920, height = markerRate == nil ? 720 : 1080
        let origin = CGPoint(x:screen.visibleFrame.midX-CGFloat(width)/4-10,
                             y:screen.visibleFrame.midY+CGFloat(height)/4+20)
        let (session,windows) = try fixture(origin:origin)
        defer { windows.invalidate(); session.free_() }
        try window(windows,changes:["width":width,"height":height,"client_width":width,"client_height":height,
                                    "visibility_known":false,"visibility":[]])
        let entry = try XCTUnwrap(windows.entries[10])
        let panel = entry.window, canvas = entry.canvas
        let policy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.accessory)
        defer { panel.orderOut(nil); NSApp.setActivationPolicy(policy) }
        let pump = pumpWindowEvents
        NSApp.activate(ignoringOtherApps:true)
        panel.makeKeyAndOrderFront(nil)
        let deadline = CACurrentMediaTime()+3
        while !panel.occlusionState.contains(.visible), CACurrentMediaTime() < deadline {
            pump(0.01)
        }
        var frame = hb_rd_event()
        frame.type = HB_RD_EV_RAIL; frame.code = Int32(HB_RD_RAIL_WINDOW_FRAME.rawValue)
        frame.id = 10; frame.done = 1; frame.w = Int32(width); frame.h = Int32(height)
        var pixels = [UInt32](repeating:0xff202830,count:width*height)
        if let rate = markerRate {
            let sample = try XCTUnwrap(canvas.nativeSample)
            let seconds = try process.environment["HARBOR_RAIL_SECONDS"].map { try XCTUnwrap(Int($0)) } ?? 5
            guard (3...3600).contains(seconds) else { return XCTFail("Invalid benchmark duration") }
            XCTAssertEqual(panel.backingScaleFactor,2)
            let start = CACurrentMediaTime()
            for serial in 0...rate*seconds {
                let value = serial == 0 ? UInt32.max : UInt32(serial)
                let x = 192 + abs(512 - serial % 1024)
                for y in 96..<160 {
                    pixels[y*width+x-1] = 0xff202830
                    pixels[y*width+x+64] = 0xff202830
                    for i in x..<x+64 { pixels[y*width+i] = 0xff62c6ab }
                }
                pixels.withUnsafeMutableBytes { bytes in
                    let offset = (64*width+64)*4
                    let base = bytes.baseAddress!.assumingMemoryBound(to:UInt8.self)
                    XCTAssertTrue(hb_marker_write(base+offset,bytes.count-offset,width*4,value))
                    frame.px = base
                    windows.receive(frame)
                }
                frame.x = 64; frame.y = 64; frame.hx = 769; frame.hy = 160
                let next = start + 0.1 + Double(serial)/Double(rate)
                pump(max(0.0001,next-CACurrentMediaTime()))
                guard panel.screen.map(displayID) == id, screen.frame.contains(panel.frame),
                      panel.occlusionState.contains(.visible) else { return XCTFail("Display changed or window obscured") }
            }
            pump(0.1)
            let result = sample.report
            XCTAssertEqual(result.unreadable,0)
            XCTAssertEqual(result.lastMarker,UInt32(rate*seconds))
            XCTAssertGreaterThan(result.pacing.measured,1)
            XCTAssertGreaterThanOrEqual(result.pacing.fps,Double(rate)-0.5)
            XCTAssertLessThan(try XCTUnwrap(result.pacing.lossRatio),0.01)
            XCTAssertLessThan(result.pacing.longIntervalRatio,0.01)
            XCTAssertLessThan(1-Double(result.pacing.shown)/Double(rate*seconds),0.01)
            print("Local RAIL display=\(id) builtin=\(CGDisplayIsBuiltin(id)) maxHz=\(screen.maximumFramesPerSecond) lowPower=\(process.isLowPowerModeEnabled) generated=\(rate*seconds)")
            print(String(decoding:try JSONEncoder().encode(result),as:UTF8.self))
            return
        }
        var count = 0, partial = 0
        func feed(seconds: Double) throws {
            let end = CACurrentMediaTime()+seconds
            while CACurrentMediaTime() < end {
                let tick = CACurrentMediaTime()
                let x = 64 + count % 1024
                for y in 328..<392 {
                    pixels[y*width+x-1] = 0xff202830
                    pixels[y*width+x+63] = 0xff62c6ab
                }
                if count % 1024 == 0 {
                    for y in 328..<392 {
                        for i in 64..<1151 { pixels[y*width+i] = i < 128 ? 0xff62c6ab : 0xff202830 }
                    }
                    frame.hx = 0; frame.hy = 0
                } else {
                    frame.x = Int32(x-1); frame.y = 328; frame.hx = Int32(x+64); frame.hy = 392
                }
                pixels.withUnsafeMutableBytes {
                    frame.px = $0.baseAddress?.assumingMemoryBound(to:UInt8.self)
                    windows.receive(frame)
                }
                if canvas.lastUploadRegion?.size == CGSize(width:65,height:64) { partial += 1 }
                count += 1
                pump(max(0.0001,1.0/180-(CACurrentMediaTime()-tick)))
                _ = try XCTUnwrap(panel.screen.flatMap {
                    displayID($0) == id && screen.frame.contains(panel.frame) &&
                        panel.occlusionState.contains(.visible) ? $0 : nil
                }, "Expected display \(id), frame \(screen.frame), got \(panel.frame), visible \(panel.occlusionState)")
            }
        }
        try feed(seconds:1)
        XCTAssertTrue(panel.isKeyWindow)
        // Drain coalesced redraws before checking the sparse-update fast path.
        let drainDeadline = CACurrentMediaTime()+2
        var idle = false
        repeat {
            let prior = canvas.presentationDiagnostics["submitted"] as? Int
            pump(0.05)
            idle = panel.isKeyWindow && !canvas.needsDisplay &&
                canvas.presentationDiagnostics["awaitingDraw"] as? Int == 0 &&
                canvas.presentationDiagnostics["submitted"] as? Int == prior
        } while !idle && CACurrentMediaTime()<drainDeadline
        XCTAssertTrue(idle,"Canvas did not settle before sparse update")
        let submitted = canvas.presentationDiagnostics["submitted"] as? Int ?? 0
        pixels.withUnsafeMutableBytes {
            frame.px = $0.baseAddress?.assumingMemoryBound(to:UInt8.self)
            windows.receive(frame)
        }
        XCTAssertEqual(canvas.presentationDiagnostics["submitted"] as? Int,submitted+1)
        pump(0.05)
        let before = canvas.presentedFrames, initial = count, start = CACurrentMediaTime()
        canvas.beginPacingSample(targetFPS:max(1,screen.maximumFramesPerSecond))
        try feed(seconds:5)
        let elapsed = CACurrentMediaTime()-start
        let shown = canvas.presentedFrames-before
        let report = try XCTUnwrap(canvas.endPacingSample())
        XCTAssertNil(report.lossRatio)
        XCTAssertGreaterThan(report.measured,1)
        print(try report.json())
        print("RAIL display=\(id) builtin=\(CGDisplayIsBuiltin(id)) maxHz=\(screen.maximumFramesPerSecond) lowPower=\(process.isLowPowerModeEnabled) inputHz=\(Double(count-initial)/elapsed) callbackHz=\(Double(shown)/elapsed) presentedFPS=\(report.fps) sourceVerified=\(report.sourceVerified) diagnostics=\(canvas.presentationDiagnostics)")
        XCTAssertGreaterThan(shown,0)
        XCTAssertGreaterThan(partial,0)
    }
    func testIndependentSurfaceUsesWindowCoordinatesAndRejectsOldGenerations() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows,generation:2,changes:["visibility_known":false,"visibility":[],"rects_known":true,"rects":[[0,0,200,200]]])
        let canvas = try XCTUnwrap(windows.entries[10]?.canvas)
        var event = hb_rd_event()
        event.type = HB_RD_EV_RAIL; event.code = Int32(HB_RD_RAIL_WINDOW_FRAME.rawValue)
        event.id = 10; event.w = 100; event.h = 50
        var pixels = [UInt8](repeating:255,count:100*50*4)
        event.x = 12; event.y = 8; event.hx = 15; event.hy = 10
        pixels.withUnsafeMutableBufferPointer {
            event.px = $0.baseAddress
            event.done = 1; windows.receive(event)
            XCTAssertNil(canvas.surface)
            event.done = 2; windows.receive(event)
            XCTAssertEqual(canvas.lastUploadRegion,CGRect(x:0,y:0,width:100,height:50))
            windows.receive(event)
            XCTAssertEqual(canvas.lastUploadRegion,CGRect(x:12,y:8,width:3,height:2))
            XCTAssertEqual(canvas.presentationDiagnostics["coalescedUpdates"] as? Int,1)
            XCTAssertEqual(canvas.presentationDiagnostics["awaitingDraw"] as? Int,1)
        }
        XCTAssertEqual(canvas.surface?.width,100)
        XCTAssertEqual(canvas.surface?.height,50)
        XCTAssertNil(windows.source.texture)
        let point = try XCTUnwrap(canvas.fbPoint(CGPoint(x:canvas.bounds.width/4,y:canvas.bounds.height/2)))
        XCTAssertEqual(point.0,120); XCTAssertEqual(point.1,140)
        XCTAssertNil(canvas.fbPoint(CGPoint(x:canvas.bounds.width*0.75,y:canvas.bounds.height/2)))
        event.px = nil; event.w = 0; event.h = 0
        let previousTexture = try XCTUnwrap(canvas.surface)
        windows.receive(event)
        XCTAssertTrue(canvas.surface === previousTexture)
        XCTAssertNotNil(canvas.fbPoint(.zero))
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED,generation:2)
        try window(windows,generation:3)
        XCTAssertNil(windows.entries[10]?.canvas.surface)
    }
    func testProxyChoosesVisibleWindowWhenActiveIsGoneOrMinimized() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows)
        try window(windows,id:11,generation:2)
        try window(windows,id:12,generation:3,changes:["extended_style":0x80])
        try send(windows,stage:HB_RD_RAIL_DESKTOP,json:["active":10,"order":[12,11,10]])
        XCTAssertEqual(windows.activateFromProxy(),10)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED)
        XCTAssertEqual(windows.active,0)
        XCTAssertEqual(windows.order,[12,11])
        try window(windows,generation:4)
        XCTAssertEqual(windows.activateFromProxy(),11)
        try window(windows,generation:4,changes:["show":2])
        try send(windows,stage:HB_RD_RAIL_DESKTOP,json:["active":10,"order":[12,11,10]])
        var restores: [UInt32] = []
        windows.onControl = { id,_,control in if control == .restore { restores.append(id) }; return true }
        XCTAssertEqual(windows.activateFromProxy(),11)
        try window(windows,id:11,generation:2,changes:["show":2])
        windows.viewOnly = true
        XCTAssertNil(windows.activateFromProxy())
        XCTAssertTrue(restores.isEmpty)
        windows.viewOnly = false
        XCTAssertNil(windows.activateFromProxy())
        XCTAssertEqual(restores,[10])
        windows.invalidate()
        XCTAssertNil(windows.activateFromProxy())
        XCTAssertEqual(restores,[10])
    }
    func testDockAndProxyCoalesceRestoreUntilReceiptOrRetry() throws {
        let (session,windows) = try fixture()
        defer { windows.invalidate(); session.free_() }
        try window(windows,changes:["show":2])
        var requests = [UInt64]()
        windows.onControl = { _,generation,control in
            XCTAssertEqual(control,.restore)
            requests.append(generation)
            return requests.count > 1
        }
        let dock = DockMenuController(windows:{ windows.dockEntries(host:"Office") },newWindow:{},
                                      activate:{ _ in XCTFail("Must use RAIL restore") })
        let menu = dock.makeMenu()
        menu.performActionForItem(at:0)
        XCTAssertNil(windows.activateFromProxy())
        menu.performActionForItem(at:0)
        XCTAssertNil(windows.activateFromProxy())
        XCTAssertEqual(requests,[1,1])
        try window(windows)
        try window(windows,changes:["show":2])
        XCTAssertNil(windows.activateFromProxy())
        XCTAssertEqual(requests,[1,1,1])
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED)
        try window(windows,generation:2,changes:["show":2])
        XCTAssertNil(windows.activateFromProxy())
        XCTAssertEqual(requests,[1,1,1,2])
        pumpWindowEvents(1.05)
        XCTAssertNil(windows.activateFromProxy())
        XCTAssertEqual(requests,[1,1,1,2,2])
    }
    func testDockRestoresLiveRemoteWindowAndRejectsStaleTargets() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows,changes:["show":2])
        var pixels = [UInt8](repeating:255,count:16)
        icon(windows,bytes:&pixels)
        try window(windows,id:11,generation:2,changes:["extended_style":0x08000000])
        try window(windows,id:12,generation:3,changes:["extended_style":0x80])
        var controls: [RemoteAppWindows.Control] = []
        windows.onControl = { _,_,control in controls.append(control); return true }
        let dock = DockMenuController(windows:{ windows.dockEntries(host:"Office") },newWindow:{},
                                      activate:{ _ in XCTFail("Must use RAIL restore") })
        let menu = dock.makeMenu()
        XCTAssertEqual(windows.dockEntries(host:"Office").count,1)
        let item = try XCTUnwrap(menu.item(at:0))
        XCTAssertEqual(item.title,"Editor · Office")
        XCTAssertEqual(item.state,.mixed)
        XCTAssertEqual(item.image?.size,NSSize(width:16,height:16))
        menu.performActionForItem(at:0)
        XCTAssertEqual(controls,[.restore])
        windows.viewOnly = true
        XCTAssertFalse(dock.validateMenuItem(item))
        windows.viewOnly = false
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED)
        try window(windows,generation:4,changes:["show":2])
        XCTAssertFalse(dock.validateMenuItem(item))
        menu.performActionForItem(at:0)
        XCTAssertEqual(controls,[.restore])
    }
    func testPointerRoutingFollowsShapeAndVisibilityAndPreservesDrag() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        let pixels = [UInt8](repeating:0,count:440*260*4)
        XCTAssertTrue(pixels.withUnsafeBufferPointer { hb_test_rd_update(session.rd,$0.baseAddress,440,260,0,0,440,260) })
        _ = try XCTUnwrap(windows.source.prepare())
        try window(windows,changes:["rects_known":true,"rects":[[0,0,100,200]],"visibility":[[0,0,400,100]]])
        let entry = try XCTUnwrap(windows.entries[10])
        let inside = CGPoint(x:120,y:860), hole = CGPoint(x:160,y:860)
        windows.routeMouse(screen:inside,buttons:0)
        XCTAssertFalse(entry.window.ignoresMouseEvents)
        windows.routeMouse(screen:hole,buttons:1)
        XCTAssertFalse(entry.window.ignoresMouseEvents)
        windows.routeMouse(screen:hole,buttons:0)
        XCTAssertTrue(entry.window.ignoresMouseEvents)
        windows.routeMouse(screen:CGPoint(x:120,y:820),buttons:0)
        XCTAssertTrue(entry.window.ignoresMouseEvents)
        let partial = entry.canvas.state
        try window(windows)
        let full = entry.canvas.state
        entry.canvas.state = partial
        entry.canvas.updateMouseRouting(screen:hole,buttons:0)
        entry.canvas.state = full
        entry.canvas.updateMouseRouting(screen:hole,buttons:1)
        XCTAssertTrue(entry.window.ignoresMouseEvents)
        XCTAssertTrue(entry.canvas.needsMouseTracking)
        windows.routeMouse(screen:inside,buttons:0)
        XCTAssertFalse(entry.window.ignoresMouseEvents)
        XCTAssertFalse(entry.canvas.needsMouseTracking)
        try window(windows,changes:["visibility":[]])
        windows.routeMouse(screen:inside,buttons:0)
        XCTAssertTrue(entry.window.ignoresMouseEvents)
        XCTAssertFalse(entry.canvas.needsMouseTracking)
        try window(windows)
        windows.routeMouse(screen:inside,buttons:0)
        XCTAssertFalse(entry.window.ignoresMouseEvents)
        XCTAssertFalse(entry.canvas.needsMouseTracking)
    }
    func testClosingSiblingDoesNotReleaseAnotherWindowsDrag() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        let pixels = [UInt8](repeating:0,count:440*260*4)
        XCTAssertTrue(pixels.withUnsafeBufferPointer { hb_test_rd_update(session.rd,$0.baseAddress,440,260,0,0,440,260) })
        _ = try XCTUnwrap(windows.source.prepare())
        try window(windows)
        try window(windows,id:20,generation:2)
        let sibling = try XCTUnwrap(windows.entries[20])
        let entry = try XCTUnwrap(windows.entries[10])
        var releases = 0, moves = 0
        windows.onInput = {
            if case .releaseAll = $0 { releases += 1 }
            if case .pointer = $0 { moves += 1 }
        }
        entry.canvas.mouseDown(with:try mouse(.leftMouseDown,window:entry.window,remote:CGPoint(x:40,y:60)))
        XCTAssertTrue(entry.canvas.hasPressedPointerButtons)
        sibling.canvas.mouseMoved(with:try mouse(.mouseMoved,window:sibling.window,remote:CGPoint(x:50,y:60)))
        XCTAssertEqual(moves,1)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED,id:20,generation:2)
        XCTAssertNil(windows.entries[20])
        XCTAssertEqual(releases,0)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED,id:10)
        XCTAssertEqual(releases,1)
        XCTAssertFalse(entry.canvas.hasPressedPointerButtons)
    }

    func testDragReleaseInsideHoleUsesLastValidRemotePoint() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows,changes:["rects_known":true,"rects":[[0,0,100,200]]])
        let entry = try XCTUnwrap(windows.entries[10])
        let pixels = [UInt8](repeating:0,count:440*260*4)
        XCTAssertTrue(pixels.withUnsafeBufferPointer { hb_test_rd_update(session.rd,$0.baseAddress,440,260,0,0,440,260) })
        _ = try XCTUnwrap(windows.source.prepare())
        var events: [[Int]] = []
        windows.onInput = { if case .pointer(let x,let y,let mask) = $0 { events.append([Int(x),Int(y),Int(mask)]) } }
        let hole = CGPoint(x:220,y:100), last = CGPoint(x:70,y:80)
        entry.canvas.updateMouseRouting(screen:CGPoint(x:120,y:860),buttons:0)
        entry.canvas.mouseDown(with:try mouse(.leftMouseDown,window:entry.window,remote:CGPoint(x:40,y:60)))
        entry.canvas.mouseDragged(with:try mouse(.leftMouseDragged,window:entry.window,remote:last))
        // The system button state can change before AppKit dispatches mouseUp.
        entry.canvas.updateMouseRouting(screen:CGPoint(x:160,y:860),buttons:0)
        XCTAssertFalse(entry.window.ignoresMouseEvents)
        entry.canvas.mouseUp(with:try mouse(.leftMouseUp,window:entry.window,remote:hole))
        entry.canvas.updateMouseRouting(screen:CGPoint(x:160,y:860),buttons:0)
        XCTAssertTrue(entry.window.ignoresMouseEvents)
        entry.canvas.mouseDown(with:try mouse(.leftMouseDown,window:entry.window,remote:hole))
        entry.canvas.mouseDragged(with:try mouse(.leftMouseDragged,window:entry.window,remote:last))
        entry.canvas.mouseUp(with:try mouse(.leftMouseUp,window:entry.window,remote:last))
        XCTAssertEqual(events,[[40,60,1],[70,80,1],[70,80,0]])
    }
    func testRejectedMoveAndPeerCancellationReleasePointerExactlyOnce() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows)
        let entry = try XCTUnwrap(windows.entries[10])
        let pixels = [UInt8](repeating:0,count:440*260*4)
        XCTAssertTrue(pixels.withUnsafeBufferPointer { hb_test_rd_update(session.rd,$0.baseAddress,440,260,0,0,440,260) })
        _ = try XCTUnwrap(windows.source.prepare())
        var releases = 0, attempts = 0
        windows.onInput = { if case .releaseAll = $0 { releases += 1 } }
        windows.onMoveFinish = { _,_,_,_,_,_ in attempts += 1; return false }
        for interaction in UInt64(1)...2 {
            entry.canvas.mouseDown(with:try mouse(.leftMouseDown,window:entry.window,remote:CGPoint(x:27,y:48)))
            try drag(windows,interaction:interaction)
            let tracker = try XCTUnwrap(windows.localMove)
            if interaction == 1 {
                XCTAssertTrue(tracker.handle(try mouse(.leftMouseUp,window:entry.window,remote:CGPoint(x:47,y:78))))
            } else {
                try drag(windows,interaction:interaction,start:false)
            }
            XCTAssertNil(windows.localMove)
            XCTAssertFalse(entry.canvas.hasPressedPointerButtons)
            XCTAssertEqual(releases,Int(interaction))
            entry.canvas.releasePressedInput()
            XCTAssertEqual(releases,Int(interaction))
        }
        XCTAssertEqual(attempts,1)
    }

    func testRemoteMouseDragPreviewsLocallyAndCompletesExactlyOnceWithoutLatchingButtons() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows); let entry = try XCTUnwrap(windows.entries[10])
        let pixels = [UInt8](repeating:0,count:440*260*4)
        XCTAssertTrue(pixels.withUnsafeBufferPointer { hb_test_rd_update(session.rd,$0.baseAddress,440,260,0,0,440,260) })
        _ = try XCTUnwrap(windows.source.prepare())
        var plainMoves = 0, completions: [(UInt64,CGRect,CGPoint)] = [], pointers: [UInt32] = []
        windows.onControl = { _,_,c in if case .move = c { plainMoves += 1 };return true }
        windows.onInput = { if case .pointer(_,_,let mask) = $0 { pointers.append(mask) } }
        windows.onMoveFinish = { id,gen,interaction,rect,point,pointerDriven in
            XCTAssertTrue(pointerDriven); XCTAssertEqual(id,10); XCTAssertEqual(gen,1); completions.append((interaction,rect,point)); return true
        }
        entry.canvas.mouseDown(with:try mouse(.leftMouseDown,window:entry.window,remote:CGPoint(x:27,y:48)))
        try drag(windows); let tracker = try XCTUnwrap(windows.localMove)
        XCTAssertTrue(tracker.handle(try mouse(.leftMouseDragged,window:entry.window,remote:CGPoint(x:37,y:68))))
        XCTAssertEqual(entry.window.frame,windows.nativeFrame(CGRect(x:30,y:60,width:400,height:200)))
        XCTAssertEqual(windows.entries[10]?.state.frame,CGRect(x:20,y:40,width:400,height:200)); XCTAssertEqual(plainMoves,0)
        XCTAssertTrue(tracker.handle(try mouse(.leftMouseUp,window:entry.window,remote:CGPoint(x:47,y:78))))
        XCTAssertNil(windows.localMove); XCTAssertEqual(completions.count,1); XCTAssertEqual(completions[0].0,1)
        XCTAssertEqual(completions[0].1,CGRect(x:40,y:70,width:400,height:200)); XCTAssertEqual(completions[0].2,CGPoint(x:47,y:78))
        tracker.finish(cancel:false); XCTAssertEqual(completions.count,1)
        entry.window.onGeometry?(); pump(); entry.window.onGeometry?(); XCTAssertEqual(plainMoves,0)
        entry.canvas.mouseMoved(with:try mouse(.mouseMoved,window:entry.window,remote:CGPoint(x:60,y:90)))
        XCTAssertEqual(pointers.last,0,"Mouse-up consumed by tracking must clear the canvas's local left-button mask")
        try drag(windows); XCTAssertNil(windows.localMove,"A repeated start cannot revive the completed interaction")
    }
    func testRemoteDragRevocationAndPeerCancelRejectOldTrackersAndRestoreLatestPeerGeometry() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows); var finishes = 0; windows.onMoveFinish = { _,_,_,_,_,_ in finishes += 1; return true }
        try drag(windows); let old = try XCTUnwrap(windows.localMove)
        windows.viewOnly = true; XCTAssertNil(windows.localMove); old.finish(cancel:false); XCTAssertEqual(finishes,0)
        windows.viewOnly = false; try drag(windows); XCTAssertNil(windows.localMove)
        try drag(windows,interaction:2); let active = try XCTUnwrap(windows.localMove)
        let entry = try XCTUnwrap(windows.entries[10])
        XCTAssertTrue(active.handle(try mouse(.leftMouseDragged,window:entry.window,remote:CGPoint(x:37,y:68))))
        try window(windows,changes:["x":500,"y":400]); XCTAssertNotEqual(entry.window.frame,windows.nativeFrame(CGRect(x:500,y:400,width:400,height:200)))
        try drag(windows,interaction:1,start:false); XCTAssertTrue(windows.localMove === active)
        try drag(windows,interaction:2,start:false); XCTAssertNil(windows.localMove)
        XCTAssertEqual(entry.window.frame,windows.nativeFrame(CGRect(x:500,y:400,width:400,height:200))); XCTAssertEqual(finishes,0)
        try drag(windows,interaction:3); let replaced = try XCTUnwrap(windows.localMove)
        try window(windows,generation:2); replaced.finish(cancel:false); XCTAssertNil(windows.localMove); XCTAssertEqual(finishes,0)
        try drag(windows,interaction:4,generation:1); XCTAssertNil(windows.localMove)
        try drag(windows,interaction:4,generation:2); let closed = try XCTUnwrap(windows.localMove)
        windows.invalidate(); closed.finish(cancel:false); XCTAssertEqual(finishes,0)
    }
    func testKeyboardLocalMoveConsumesArrowsAndEscapeAndLateStartCannotMoveAnInactiveWindow() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows); let entry = try XCTUnwrap(windows.entries[10]); var frames: [CGRect] = [], pointerFinishes: [Bool] = []
        windows.onMoveFinish = { _,_,_,rect,_,pointerDriven in pointerFinishes.append(pointerDriven); frames.append(rect); return true }
        try drag(windows,type:10); let tracker = try XCTUnwrap(windows.localMove)
        func key(_ code: UInt16) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:entry.window.windowNumber,
                context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:code))
        }
        XCTAssertTrue(tracker.handle(try key(124))); XCTAssertEqual(tracker.model.frame,CGRect(x:21,y:40,width:400,height:200))
        XCTAssertTrue(tracker.handle(try key(124))); XCTAssertEqual(entry.window.frame,windows.nativeFrame(CGRect(x:22,y:40,width:400,height:200)))
        XCTAssertTrue(tracker.handle(try key(53))); XCTAssertEqual(frames,[CGRect(x:20,y:40,width:400,height:200)])
        XCTAssertEqual(entry.window.frame,windows.nativeFrame(CGRect(x:20,y:40,width:400,height:200)))
        try drag(windows,interaction:2); let late = try XCTUnwrap(windows.localMove)
        XCTAssertFalse(entry.window.isKeyWindow); late.start(observe:true)
        XCTAssertNil(windows.localMove); XCTAssertEqual(frames.last,CGRect(x:20,y:40,width:400,height:200))
        XCTAssertEqual(pointerFinishes,[false,true])
    }
    func testPeerCancelAfterQueuedFinishRestoresGeometryAndKeyboardReleasesStillPassDuringTracking() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows); let entry = try XCTUnwrap(windows.entries[10]); var releases = 0
        windows.onMoveFinish = { _,_,_,_,_,_ in true }
        windows.onInput = { if case .key(_,_,false) = $0 { releases += 1 } }
        try drag(windows,type:10); let tracker = try XCTUnwrap(windows.localMove)
        entry.canvas.onInput?(.key(keysym:109,kc:58,down:false)); XCTAssertEqual(releases,1)
        let keyUp = try XCTUnwrap(NSEvent.keyEvent(with:.keyUp,location:.zero,modifierFlags:[],timestamp:0,windowNumber:entry.window.windowNumber,
            context:nil,characters:"m",charactersIgnoringModifiers:"m",isARepeat:false,keyCode:46))
        XCTAssertFalse(tracker.handle(keyUp)); XCTAssertTrue(windows.localMove === tracker)
        let arrow = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.shift,timestamp:0,windowNumber:entry.window.windowNumber,
            context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:124))
        XCTAssertTrue(tracker.handle(arrow)); XCTAssertEqual(tracker.model.frame.minX,30)
        tracker.finish(cancel:false); XCTAssertEqual(entry.window.frame,windows.nativeFrame(CGRect(x:30,y:40,width:400,height:200)))
        entry.window.onGeometry?()
        try drag(windows,type:10,start:false); XCTAssertEqual(entry.window.frame,windows.nativeFrame(CGRect(x:20,y:40,width:400,height:200)))
        try drag(windows,type:10,interaction:2); let commandTracker = try XCTUnwrap(windows.localMove)
        let command = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:0,windowNumber:entry.window.windowNumber,
            context:nil,characters:"w",charactersIgnoringModifiers:"w",isARepeat:false,keyCode:13))
        XCTAssertFalse(commandTracker.handle(command)); XCTAssertNil(windows.localMove)
    }
    func testAppKitRoundingDoesNotEchoFractionalPeerGeometryBackToTheServer() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        var moves = 0; windows.onControl = { _,_,control in if case .move = control { moves += 1 };return true }
        try window(windows,changes:["x":21,"y":41])
        let entry = try XCTUnwrap(windows.entries[10]); entry.window.onGeometry?(); pump(); entry.window.onGeometry?()
        XCTAssertEqual(moves,0); XCTAssertEqual(windows.entries[10]?.state.x,21)
    }
    func testNewTrackingMinimaDoNotPreventMovingOrResizingOnlyTheOtherAxis() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        let mm: [String:Int] = ["max_width":1600,"max_height":900,"max_x":0,"max_y":0,
            "min_track_width":500,"min_track_height":300,"max_track_width":1000,"max_track_height":800]
        try window(windows,changes:["minmax":mm]); let entry = try XCTUnwrap(windows.entries[10])
        var moves: [CGRect] = []; windows.onControl = { _,_,control in if case .move(let rect) = control { moves.append(rect) };return true }
        entry.window.setFrame(windows.nativeFrame(CGRect(x:40,y:70,width:400,height:200)),display:false); entry.window.onGeometry?()
        XCTAssertEqual(moves.last,CGRect(x:40,y:70,width:400,height:200))
        entry.window.setFrame(windows.nativeFrame(CGRect(x:40,y:70,width:400,height:400)),display:false); entry.window.onGeometry?()
        XCTAssertEqual(moves.last,CGRect(x:40,y:70,width:400,height:400))
        let count = moves.count
        entry.window.setFrame(windows.nativeFrame(CGRect(x:40,y:70,width:450,height:200)),display:false); entry.window.onGeometry?()
        XCTAssertEqual(moves.count,count); XCTAssertEqual(entry.window.frame,windows.nativeFrame(entry.state.frame))
        XCTAssertEqual(windows.entries[10]?.state.frame,CGRect(x:20,y:40,width:400,height:200))
    }
    func testOwnedNativeWindowsKeepTheirOwnGeometryAndNeverAttachToAReusedOwnerID() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows)
        try window(windows,id:20,generation:2,changes:["owner":10,"owner_generation":"1","x":80,"y":90,"width":200,"height":100])
        try window(windows,id:30,generation:3,changes:["owner":20,"owner_generation":"2","x":100,"y":120,"width":100,"height":80])
        let owner = try XCTUnwrap(windows.entries[10]), child = try XCTUnwrap(windows.entries[20]), nested = try XCTUnwrap(windows.entries[30])
        XCTAssertTrue(child.window.parent === owner.window); XCTAssertTrue(nested.window.parent === child.window)
        XCTAssertTrue(child.canvas.source === owner.canvas.source)
        var moves = 0; windows.onControl = { _,_,control in if case .move = control { moves += 1 };return true }
        let childFrame = child.window.frame, nestedFrame = nested.window.frame
        try window(windows,changes:["x":300,"y":200]); pump(); child.window.onGeometry?(); nested.window.onGeometry?()
        XCTAssertEqual(child.window.frame,childFrame); XCTAssertEqual(nested.window.frame,nestedFrame); XCTAssertEqual(moves,0)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED)
        XCTAssertNil(child.window.parent); XCTAssertFalse(windows.relations.visible.contains(20)); XCTAssertFalse(windows.relations.visible.contains(30))
        XCTAssertEqual(windows.entries.count,2,"Owned windows keep their own remote deletion lifecycle")
        try window(windows,generation:4); XCTAssertNil(child.window.parent); XCTAssertFalse(windows.relations.visible.contains(20))
        try window(windows,id:20,generation:2,changes:["owner":10,"owner_generation":"4"])
        XCTAssertTrue(windows.entries[20]?.window === child.window); XCTAssertTrue(child.window.parent === windows.entries[10]?.window)
        XCTAssertTrue(windows.relations.visible.contains(30)); XCTAssertTrue(nested.window.parent === child.window)
        try window(windows,id:20,generation:2,changes:["owner":0,"owner_generation":"0"])
        XCTAssertNil(child.window.parent); XCTAssertTrue(windows.relations.visible.contains(20))
    }
    func testDisabledOwnersRedirectFocusAndBlockInputControlsAndFileDropsWithoutBlockingDialogs() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows,changes:["style":0x00030000]); try window(windows,id:20,generation:2,changes:["owner":10,"owner_generation":"1"])
        let owner = try XCTUnwrap(windows.entries[10]), dialog = try XCTUnwrap(windows.entries[20])
        XCTAssertEqual(windows.focus(10,generation:1),10)
        var downs = 0, pointers = 0, drops = 0, controls: [UInt32] = []
        windows.onInput = { input in if case .key(_,_,true) = input { downs += 1 };if case .pointer = input { pointers += 1 } }
        windows.onControl = { id,_,_ in controls.append(id);return true }; windows.onFilesHover = { true }
        windows.onFilesDrop = { _ in drops += 1;return true }
        try window(windows,changes:["style":0x08030000])
        XCTAssertFalse(owner.window.canBecomeKey); XCTAssertTrue(dialog.window.canBecomeKey)
        XCTAssertEqual(windows.focus(10,generation:1),20)
        owner.canvas.onInput?(.key(keysym:97,kc:38,down:true)); owner.canvas.onInput?(.pointer(x:30,y:40,mask:1))
        owner.window.performClose(nil); XCTAssertFalse(windows.requestMode(10,generation:1,control:.maximize))
        XCTAssertEqual(downs,0); XCTAssertEqual(pointers,0); XCTAssertTrue(controls.isEmpty)
        XCTAssertEqual(windows.modeMenuEntries(10,generation:1).map(\.enabled),[false,false,false])
        XCTAssertEqual(owner.canvas.onFilesHover?(),false)
        XCTAssertEqual(owner.canvas.onFilesDrop?([URL(fileURLWithPath:"/tmp/harbor-owner-fixture")]),false); XCTAssertEqual(drops,0)
        dialog.canvas.onInput?(.key(keysym:97,kc:38,down:true));dialog.canvas.onInput?(.pointer(x:30,y:40,mask:1))
        XCTAssertEqual(downs,1); XCTAssertEqual(pointers,1)
        XCTAssertEqual(dialog.canvas.onFilesDrop?([URL(fileURLWithPath:"/tmp/harbor-owner-fixture")]),true); XCTAssertEqual(drops,1)
        try window(windows,id:30,generation:3,changes:["owner":20,"owner_generation":"2","extended_style":0x08000000])
        let tooltip = try XCTUnwrap(windows.entries[30]); XCTAssertFalse(tooltip.window.canBecomeKey)
        XCTAssertEqual(windows.focus(30,generation:3),20)
        tooltip.canvas.onInput?(.key(keysym:98,kc:56,down:true));tooltip.canvas.onInput?(.pointer(x:32,y:42,mask:0))
        XCTAssertEqual(downs,1); XCTAssertEqual(pointers,2)
        tooltip.canvas.updateTrackingAreas()
        XCTAssertTrue(tooltip.canvas.trackingAreas.allSatisfy { $0.options.contains(.activeInActiveApp) && !$0.options.contains(.activeInKeyWindow) })
        try window(windows,changes:["style":0x00030000]); XCTAssertTrue(owner.window.canBecomeKey); XCTAssertEqual(windows.focus(10,generation:1),10)
    }
    func testOwnerShowStateSuppressesDescendantsWithoutForcingHiddenDialogsToReappear() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows,changes:["style":0x00030000]); try window(windows,id:20,generation:2,changes:["owner":10,"owner_generation":"1"])
        try window(windows,id:30,generation:3,changes:["owner":20,"owner_generation":"2","show":0])
        let owner = try XCTUnwrap(windows.entries[10]), frame = owner.window.frame
        try window(windows,changes:["style":0x00030000,"show":2,"width":1,"height":1])
        XCTAssertTrue(windows.relations.visible.isEmpty); XCTAssertEqual(owner.window.frame,frame)
        XCTAssertNil(windows.focus(20,generation:2)); XCTAssertFalse(windows.requestMode(20,generation:2,control:.maximize))
        try window(windows,changes:["style":0x00030000]); XCTAssertEqual(windows.relations.visible,[10,20])
        XCTAssertEqual(windows.entries[30]?.state.show,0); XCTAssertFalse(windows.entries[30]!.window.isVisible)
        XCTAssertTrue(windows.entries[20]?.window.parent === owner.window)
    }
    func testNativeOwnershipRejectsCyclesAndDoesNotCrossSessionBoundaries() throws {
        let (session,windows) = try fixture(), (otherSession,other) = try fixture()
        defer { windows.invalidate(); session.free_(); other.invalidate(); otherSession.free_() }
        try window(windows); try window(windows,id:20,generation:2,changes:["owner":10,"owner_generation":"1"])
        let owner = try XCTUnwrap(windows.entries[10]), child = try XCTUnwrap(windows.entries[20])
        try window(windows,changes:["owner":20,"owner_generation":"2"])
        XCTAssertNil(owner.window.parent); XCTAssertNil(child.window.parent); XCTAssertTrue(windows.relations.parents.isEmpty)
        try window(windows); XCTAssertTrue(child.window.parent === owner.window)
        try window(other,id:20,generation:1,changes:["owner":10,"owner_generation":"1"])
        let foreign = try XCTUnwrap(other.entries[20]); XCTAssertNil(foreign.window.parent); XCTAssertTrue(other.relations.visible.isEmpty)
        try window(other,id:10,generation:2); XCTAssertNil(foreign.window.parent)
        try window(other,id:20,generation:1,changes:["owner":10,"owner_generation":"2"])
        XCTAssertTrue(foreign.window.parent === other.entries[10]?.window); XCTAssertFalse(foreign.window.parent === owner.window)
        windows.invalidate(); XCTAssertNil(child.window.parent); XCTAssertNil(owner.window.parent); XCTAssertTrue(windows.entries.isEmpty)
        XCTAssertTrue(foreign.window.parent === other.entries[10]?.window)
    }
    func testDisablingOwnerReleasesHeldKeysAndRevokesLocalDragWithoutSendingItsFinish() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows); try window(windows,id:20,generation:2,changes:["owner":10,"owner_generation":"1"])
        let owner = try XCTUnwrap(windows.entries[10]); var downs = 0, ups = 0, finishes = 0
        windows.onInput = { if case .key(_,_,let down) = $0 { if down { downs += 1 } else { ups += 1 } } }
        windows.onMoveFinish = { _,_,_,_,_,_ in finishes += 1;return true }
        let down = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:owner.window.windowNumber,
            context:nil,characters:"a",charactersIgnoringModifiers:"a",isARepeat:false,keyCode:0))
        owner.canvas.keyDown(with:down); XCTAssertEqual(downs,1)
        try drag(windows); let captured = try XCTUnwrap(windows.localMove)
        try window(windows,changes:["style":0x08000000])
        XCTAssertNil(windows.localMove); XCTAssertEqual(ups,1); XCTAssertEqual(windows.focus(10,generation:1),20)
        captured.finish(cancel:false); XCTAssertEqual(finishes,0); XCTAssertFalse(owner.window.canBecomeKey)
    }
    func testLaunchRequestIsLiteralBoundedAndMenusRespectProtocol() throws {
        let request = try XCTUnwrap(RemoteAppLaunchRequest(program:" C:\\Apps\\Editor.exe ",arguments:"--name '$HOME;literal'",directory:"C:\\Work"))
        XCTAssertEqual(request.program,"C:\\Apps\\Editor.exe"); XCTAssertEqual(request.arguments,"--name '$HOME;literal'")
        XCTAssertNotNil(RemoteAppLaunchRequest(program:"||published-app"))
        for program in ["", "  ", "bad\n.exe", "bad.exe\t", String(repeating:"x",count:4097)] { XCTAssertNil(RemoteAppLaunchRequest(program:program)) }
        XCTAssertNil(RemoteAppLaunchRequest(program:"ok.exe",arguments:String(repeating:"x",count:8193)))
        XCTAssertNil(RemoteAppLaunchRequest(program:"ok.exe",directory:"bad\u{0}dir"))
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        hb_obj_set_str(object,"proto","rdp"); hb_obj_set_str(object,"address","fixture.invalid")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        let id = hb_obj_id(object).str; defer { Vault.shared.delete(id) }
        let tab = DesktopTab(hostId:id,title:"RemoteApp fixture"); defer { tab.kill() }
        XCTAssertTrue(tab.supportsRemoteApp); XCTAssertFalse(tab.remoteAppActive)
        XCTAssertTrue(tab.remoteMenuEntries(.view).contains { $0.title == L("融合窗口模式…") })
        hb_obj_set_str(object,"proto","vnc"); XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        let vnc = DesktopTab(hostId:id,title:"VNC fixture"); defer { vnc.kill() }
        XCTAssertFalse(vnc.supportsRemoteApp); XCTAssertFalse(vnc.remoteMenuEntries(.view).contains { $0.title == L("融合窗口模式…") })
        XCTAssertEqual(RemoteDesktopSettings.read(object),RemoteDesktopSettings())
    }
    private func pumpWindowEvents(_ interval: Double) {
        let until = Date(timeIntervalSinceNow:interval)
        while Date() < until, let event = NSApp.nextEvent(matching:.any,until:until,inMode:.default,dequeue:true) {
            NSApp.sendEvent(event)
        }
        NSApp.updateWindows()
    }
    private func pump() { RunLoop.current.run(until:Date().addingTimeInterval(0.08)) }
    private func descendants(_ v: NSView) -> [NSView] { [v]+v.subviews.flatMap(descendants) }
    @MainActor func testAcceptedLaunchWithoutWindowEventuallyReleasesProxy() async throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        let (other,additional) = try fixture(); defer { additional.invalidate(); other.free_() }
        var closes = 0
        windows.onLastWindowClosed = { closes += 1; return true }
        additional.onLastWindowClosed = { closes += 1; return true }
        windows.launchAccepted()
        try window(additional)
        try send(additional,stage:HB_RD_RAIL_WINDOW_DELETED)
        additional.additionalLaunchFinished(accepted:true)
        try await Task.sleep(nanoseconds:1_200_000_000)
        XCTAssertEqual(closes,0)
        try await Task.sleep(nanoseconds:30_000_000_000)
        XCTAssertEqual(closes,2)
        XCTAssertFalse(windows.invalidated || additional.invalidated)
    }

    @MainActor func testLastWindowCloseIgnoresReplacementResetAndStaleDeletion() async throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        var closes = 0
        windows.onLastWindowClosed = { closes += 1; return true }
        try window(windows)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED)
        try window(windows,generation:2)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED)
        try window(windows,id:20,generation:3)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED,generation:2)
        try await Task.sleep(nanoseconds:1_200_000_000)
        XCTAssertEqual(closes,0)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED,id:20,generation:3)
        try send(windows,stage:HB_RD_RAIL_CLEARED)
        try await Task.sleep(nanoseconds:1_200_000_000)
        XCTAssertEqual(closes,0)
        try window(windows,generation:4)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED,generation:4)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED,generation:4)
        windows.additionalLaunchFinished(accepted:true)
        try await Task.sleep(nanoseconds:1_200_000_000)
        XCTAssertEqual(closes,0)
        try window(windows,generation:5)
        try send(windows,stage:HB_RD_RAIL_WINDOW_DELETED,generation:5)
        windows.additionalLaunchFinished(accepted:false)
        XCTAssertEqual(closes,0)
        try await Task.sleep(nanoseconds:1_200_000_000)
        XCTAssertEqual(closes,1)
        windows.additionalLaunchFinished(accepted:false)
        try await Task.sleep(nanoseconds:1_200_000_000)
        XCTAssertEqual(closes,1)
    }

    func testShortcutBatchDoesNotDuplicateFailedColdStart() throws {
        let host = try XCTUnwrap(hb_obj_new("host"))
        defer { hb_obj_free(host) }
        hb_obj_set_str(host,"proto","rdp")
        hb_obj_set_str(host,"address","fixture.invalid")
        hb_obj_set_str(host,"tunnel","ssh")
        hb_obj_set_str(host,"via",UUID().uuidString)
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK)
        let id = hb_obj_id(host).str
        defer { Vault.shared.delete(id) }
        let favorites = RemoteAppFavorites(dataDir:Vault.shared.dataDir,hostID:id)
        let program = "||original"
        try favorites.update(program,add:true)
        defer { try? favorites.update(program,add:false) }
        let apps = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:apps) }
        let bundle = try RemoteAppShortcut.install(program,favorites:favorites,applications:apps,harbor:Bundle.main.bundleURL)
        let path = try XCTUnwrap(Bundle(url:bundle)?.infoDictionary?["HarborShortcut"] as? String)
        let url = URL(fileURLWithPath:path)
        defer { try? FileManager.default.removeItem(at:url) }
        let app = App()
        app.win = MainWindow(startServices:false)
        defer { app.mainWindows.forEach { window in window.tabs.forEach { $0.kill() }; window.close() } }
        func desktops() -> [DesktopTab] { app.mainWindows.flatMap(\.tabs).compactMap { $0 as? DesktopTab } }
        app.application(NSApp,open:[url,url])
        XCTAssertTrue(desktops().isEmpty)
        app.enableRemoteShortcuts()
        XCTAssertEqual(desktops().count,1)
        app.application(NSApp,open:[url,url])
        XCTAssertEqual(desktops().count,2)
        // Simulate an active association and move the tab before reopening.
        let tab = try XCTUnwrap(desktops().last)
        tab.shortcutKey = url.deletingPathExtension().lastPathComponent
        let other = app.newSessionWindow()
        XCTAssertTrue(app.win.moveTab(tab,to:other,at:other.tabs.count))
        other.select(0)
        app.application(NSApp,open:[url])
        XCTAssertEqual(desktops().count,2)
        XCTAssertTrue(other.tabs[other.selTab] === tab)
    }

    func testShortcutColdStartReleasesProxyWhenTunnelHostIsMissing() throws {
        let host = try XCTUnwrap(hb_obj_new("host"))
        defer { hb_obj_free(host) }
        hb_obj_set_str(host,"proto","rdp")
        hb_obj_set_str(host,"address","fixture.invalid")
        hb_obj_set_str(host,"tunnel","ssh")
        hb_obj_set_str(host,"via",UUID().uuidString)
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK)
        let id = hb_obj_id(host).str
        defer { Vault.shared.delete(id) }
        let window = MainWindow(startServices:false)
        defer { window.tabs.forEach { $0.kill() }; window.close() }
        let launch = try XCTUnwrap(RemoteAppLaunchRequest(program:"||original"))
        window.openDesktop(hostId:id,title:"RemoteApp",launch:launch,shortcutKey:UUID().uuidString)
        let tab = try XCTUnwrap(window.tabs.last as? DesktopTab)
        XCTAssertNil(tab.shortcutKey)
        XCTAssertEqual(tab.remoteAppRequest,launch)
    }

    func testShortcutOnlyEndsOnPrimaryLaunchFailureOrUnavailableRail() throws {
        let launch = try XCTUnwrap(RemoteAppLaunchRequest(program:"||original"))
        let tab = DesktopTab(hostId:UUID().uuidString,title:"RemoteApp",launch:launch)
        defer { tab.kill() }
        let key = UUID().uuidString
        var event = hb_rd_event()
        event.type = HB_RD_EV_RAIL
        event.code = Int32(HB_RD_RAIL_EXEC_FAILED.rawValue)
        event.id = 42
        tab.shortcutKey = key
        tab.receiveRemoteAppStatus(event)
        XCTAssertEqual(tab.shortcutKey,key)
        event.id = 0
        tab.receiveRemoteAppStatus(event)
        XCTAssertNil(tab.shortcutKey)
        tab.shortcutKey = key
        event.code = Int32(HB_RD_RAIL_UNAVAILABLE.rawValue)
        tab.receiveRemoteAppStatus(event)
        XCTAssertNil(tab.shortcutKey)
        XCTAssertEqual(tab.remoteAppRequest,launch)
    }

    func testChangingRemoteProgramReleasesShortcutOnlyAfterConfirmation() throws {
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        hb_obj_set_str(object,"proto","rdp"); hb_obj_set_str(object,"address","fixture.invalid")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        let id = hb_obj_id(object).str; defer { Vault.shared.delete(id) }
        let window = MainWindow(startServices:false)
        let tab = DesktopTab(hostId:id,title:"RemoteApp",launch:try XCTUnwrap(RemoteAppLaunchRequest(program:"||original")))
        let key = UUID().uuidString
        tab.shortcutKey = key
        window.tabs.append(tab); window.strip.tabs = window.tabs; window.select(window.tabs.count-1)
        window.makeKeyAndOrderFront(nil); pump()
        defer { (window.attachedSheet?.contentView as? HModal)?.dismiss(false); tab.kill(); window.close() }
        for accept in [false,true] {
            tab.configureRemoteApp(); pump()
            let modal = try XCTUnwrap(window.attachedSheet?.contentView as? HModal)
            let field = try XCTUnwrap(descendants(modal).first { $0.accessibilityIdentifier() == "remote-app-program" } as? NSTextField)
            field.stringValue = "||replacement"
            modal.dismiss(accept); pump()
            XCTAssertEqual(tab.remoteAppRequest?.program,accept ? "||replacement" : "||original")
            XCTAssertEqual(tab.shortcutKey,accept ? nil : key)
        }
    }

    func testLaunchSheetKeepsInvalidDraftAndCancelDoesNotRequestAConnection() throws {
        _ = NSApplication.shared
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        hb_obj_set_str(object,"proto","rdp"); hb_obj_set_str(object,"address","fixture.invalid")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        let id = hb_obj_id(object).str; defer { Vault.shared.delete(id) }
        let window = MainWindow(startServices:false), tab = DesktopTab(hostId:id,title:"RemoteApp")
        window.tabs.append(tab); window.strip.tabs = window.tabs; window.select(window.tabs.count-1)
        window.makeKeyAndOrderFront(nil); pump()
        defer { (window.attachedSheet?.contentView as? HModal)?.dismiss(false); tab.kill(); window.close() }
        tab.configureRemoteApp(); pump()
        let modal = try XCTUnwrap(window.attachedSheet?.contentView as? HModal)
        let program = try XCTUnwrap(descendants(modal).first { $0.accessibilityIdentifier() == "remote-app-program" } as? NSTextField)
        let arguments = try XCTUnwrap(descendants(modal).first { $0.accessibilityIdentifier() == "remote-app-arguments" } as? NSTextField)
        let launch = try XCTUnwrap(descendants(modal).first { $0.accessibilityIdentifier() == "remote-app-launch" } as? NSButton)
        program.stringValue = "bad\n.exe"; arguments.stringValue = "keep this draft"
        launch.performClick(nil); pump()
        XCTAssertTrue(window.attachedSheet?.contentView === modal)
        XCTAssertEqual(program.stringValue,"bad\n.exe"); XCTAssertEqual(arguments.stringValue,"keep this draft")
        XCTAssertFalse(tab.remoteAppActive); XCTAssertNil(tab.remoteAppWindows)
        modal.dismiss(false); pump(); XCTAssertNil(window.attachedSheet); XCTAssertFalse(tab.remoteAppActive)
        tab.performRemoteCommand("readonly"); tab.configureRemoteApp(); pump(); XCTAssertNil(window.attachedSheet)
        tab.performRemoteCommand("readonly"); tab.configureRemoteApp(); pump()
        let valid = try XCTUnwrap(window.attachedSheet?.contentView as? HModal)
        let appField = try XCTUnwrap(descendants(valid).first { $0.accessibilityIdentifier() == "remote-app-program" } as? NSTextField)
        appField.stringValue = "||published-app"
        let apply = try XCTUnwrap(descendants(valid).first { $0.accessibilityIdentifier() == "remote-app-launch" } as? NSButton)
        apply.performClick(nil); pump()
        XCTAssertTrue(tab.remoteAppActive); XCTAssertEqual(tab.remoteAppRequest?.program,"||published-app")
        XCTAssertTrue(tab.saveRemoteDefaults())
        let stored = try XCTUnwrap(Vault.shared.get(id)); defer { hb_obj_free(stored) }
        XCTAssertEqual(RemoteDesktopSettings.read(stored),RemoteDesktopSettings())
        XCTAssertEqual(hb_obj_get_str(stored,"remote_app").str,"")
        tab.exitRemoteApp(); XCTAssertFalse(tab.remoteAppActive); XCTAssertNil(tab.remoteAppRequest)
    }
    func testCloseMenuTargetsRemoteWindowAndReadOnlyReleasesHeldInputFirst() throws {
        let (session,windows) = try fixture(); defer { windows.invalidate(); session.free_() }
        try window(windows)
        let entry = try XCTUnwrap(windows.entries[10]); var closes = 0, releases = 0
        windows.onControl = { _,_,control in if control == .close { closes += 1 }; return true }
        windows.onInput = { input in if case .key(_,_,false) = input { releases += 1 } }
        let app = App(), previous = NSApp.delegate; NSApp.delegate = app
        defer { NSApp.delegate = previous }
        app.closeActiveTab(in:entry.window); XCTAssertEqual(closes,1); XCTAssertNotNil(windows.entries[10])
        let event = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
            windowNumber:entry.window.windowNumber,context:nil,characters:"a",charactersIgnoringModifiers:"a",isARepeat:false,keyCode:0))
        entry.canvas.keyDown(with:event); windows.viewOnly = true
        XCTAssertEqual(releases,1)
        app.closeActiveTab(in:entry.window); XCTAssertEqual(closes,1)
        var exit = hb_rd_event(); exit.type = HB_RD_EV_EXIT; windows.receive(exit)
        XCTAssertTrue(windows.invalidated); XCTAssertTrue(windows.entries.isEmpty)
        try window(windows,generation:2); XCTAssertTrue(windows.entries.isEmpty)
    }
}
