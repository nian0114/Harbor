import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class RemoteAppLauncherTests: XCTestCase {
    @MainActor func testProxyColdLaunchReactivationAndShutdown() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let host = root.appendingPathComponent("Receiver.app")
        let binary = host.appendingPathComponent("Contents/MacOS/Receiver")
        try fm.createDirectory(at:binary.deletingLastPathComponent(),withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:root) }
        let id = "app.harbor.test.receiver." + UUID().uuidString
        let info = ["CFBundleIdentifier":id,"CFBundleExecutable":"Receiver","CFBundlePackageType":"APPL","CFBundleVersion":"1"]
        try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0)
            .write(to:host.appendingPathComponent("Contents/Info.plist"))
        let source = root.appendingPathComponent("receiver.m")
        try #"""
        #import <AppKit/AppKit.h>
        @interface Receiver : NSObject <NSApplicationDelegate>
        @end
        @implementation Receiver
        - (void)application:(NSApplication *)app openURLs:(NSArray<NSURL *> *)urls {
            NSURL *dir = NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent;
            for (NSURL *url in urls) {
                NSString *name = [@"opened-" stringByAppendingString:NSUUID.UUID.UUIDString];
                [url.path writeToURL:[dir URLByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            }
        }
        @end
        int main(void) {
            @autoreleasepool {
                NSApplication *app = NSApplication.sharedApplication;
                __attribute__((objc_precise_lifetime)) Receiver *delegate = [Receiver new];
                app.delegate = delegate;
                [app run];
            }
            return 0;
        }
        """#.write(to:source,atomically:true,encoding:.utf8)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath:"/usr/bin/clang")
        compiler.arguments = ["-fobjc-arc","-framework","AppKit",source.path,"-o",binary.path]
        try compiler.run()
        compiler.waitUntilExit()
        guard compiler.terminationStatus == 0 else { return XCTFail("Receiver build failed") }
        let favorites = RemoteAppFavorites(dataDir:root,hostID:UUID().uuidString)
        try favorites.update("||fixture",add:true)
        let proxy = try RemoteAppShortcut.install("||fixture",favorites:favorites,applications:root,harbor:host)
        let proxyID = try XCTUnwrap(Bundle(url:proxy)?.bundleIdentifier)
        let key = String(proxyID.dropFirst("app.harbor.remote.".count))
        func processes(_ identifier:String) -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier:identifier)
        }
        defer {
            for app in processes(id) + processes(proxyID) { app.terminate() }
        }
        func waitUntil(_ predicate:() -> Bool) async throws {
            let end = ContinuousClock.now + .seconds(5)
            while !predicate() {
                guard ContinuousClock.now < end else { throw CocoaError(.executableLoad) }
                try await Task.sleep(nanoseconds:50_000_000)
            }
        }
        func records() -> [URL] {
            (try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil))?.filter {
                $0.lastPathComponent.hasPrefix("opened-")
            } ?? []
        }
        XCTAssertTrue(processes(id).isEmpty)
        let first = try await NSWorkspace.shared.openApplication(at:proxy,configuration:.init())
        try await waitUntil { !records().isEmpty && processes(id).first?.isActive == true }
        let receiver = try XCTUnwrap(processes(id).first)
        XCTAssertEqual(records().count,1)
        let second = try await NSWorkspace.shared.openApplication(at:proxy,configuration:.init())
        XCTAssertEqual(first.processIdentifier,second.processIdentifier)
        try await waitUntil { records().count >= 2 }
        XCTAssertEqual(processes(id).map(\.processIdentifier),[receiver.processIdentifier])
        XCTAssertEqual(records().count,2)
        for file in records() {
            let path = try String(contentsOf:file,encoding:.utf8)
            let resolved = try RemoteAppShortcut.resolve(URL(fileURLWithPath:path),dataDir:root)
            XCTAssertEqual(resolved.0,favorites.hostID)
            XCTAssertEqual(resolved.1.program,"||fixture")
        }
        RemoteAppShortcut.stopProxy(key)
        try await waitUntil { first.isTerminated }
        XCTAssertFalse(receiver.isTerminated)
        let restarted = try await NSWorkspace.shared.openApplication(at:proxy,configuration:.init())
        try await waitUntil { records().count >= 3 }
        XCTAssertTrue(receiver.terminate())
        try await waitUntil { receiver.isTerminated && restarted.isTerminated }
    }

    func testGoCatalogFixture() throws {
        guard let path = ProcessInfo.processInfo.environment["HARBOR_HELPER_FIXTURE"] else {
            throw XCTSkip("Use TestExportListingFixture from windows/helper")
        }
        let entries = try XCTUnwrap(RemoteAppCatalog.listings(String(contentsOfFile:path,encoding:.utf8)))
        XCTAssertEqual(entries.map(\.name),["Paint","Editor"])
        XCTAssertEqual(entries.compactMap(\.alias),["paint"])
        XCTAssertEqual(entries.map { $0.icon?.pixels.width },[256,256])
        XCTAssertEqual(entries.first?.path,"C:\\Windows\\mspaint.exe")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let favorites = RemoteAppFavorites(dataDir:root,hostID:"icons")
        try favorites.update("||Paint",add:true)
        var options = hb_rd_opts()
        options.proto = HB_RD_RDP
        options.port = 3389
        let session = "127.0.0.1".withCString { options.host = $0; return RdSession(opts:&options) }
        defer { session.free_() }
        session.allowCatalog(true)
        session.receiveCatalog(try String(contentsOfFile:path,encoding:.utf8),grant:session.catalogGrant)
        let program = NSTextField(string:"||Paint")
        let popup = RemoteAppFavoritesMenu(favorites,sheet:HModal(title:"Test"),program:program,
            arguments:NSTextField(),directory:NSTextField(),error:NSTextField(),session:session)
        let menu = try XCTUnwrap(popup.menu)
        popup.menuNeedsUpdate(menu)
        let icon = try XCTUnwrap(menu.items.compactMap { $0.representedObject as? RemoteAppIcon }.first)
        XCTAssertEqual(icon.pixels.width,256)
        let apps = root.appendingPathComponent("Apps")
        let app = try RemoteAppShortcut.install("||Paint",favorites:favorites,icon:icon,applications:apps)
        let icns = app.appendingPathComponent("Contents/Resources/RemoteApp.icns")
        let original = try Data(contentsOf:icns)
        _ = try RemoteAppShortcut.install("||Paint",favorites:favorites,replacing:true,applications:apps,
                                          harbor:root.appendingPathComponent("Moved.app"))
        XCTAssertEqual(try Data(contentsOf:icns),original)
    }

    func testRichCatalogSearchRefreshAndIconBounds() throws {
        func png(_ size: Int) throws -> String {
            let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,
                bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
                bytesPerRow:0,bitsPerPixel:0))
            return try XCTUnwrap(image.representation(using:.png,properties:[:])).base64EncodedString()
        }
        func envelope(_ rows: [[String:String]]) throws -> String {
            "HarborRemoteApps/2 " + (try JSONEncoder().encode(rows)).base64EncodedString()
        }
        let localizedName = "\u{753b}\u{56fe}"
        var paint = ["id":String(repeating:"a",count:64),"name":localizedName,"alias":"Paint",
                     "path":"C:\\Windows\\mspaint.exe","icon":try png(256)]
        let other = ["id":String(repeating:"b",count:64),"name":"Editor","path":"C:\\Editor.exe"]
        var inbox = RemoteAppCatalogInbox()
        inbox.waiting = true
        var duplicateAlias = other
        duplicateAlias["alias"] = "PAINT"
        inbox.receive(try envelope([paint,paint,duplicateAlias,other]))
        XCTAssertEqual(inbox.entries.count,2)
        let entry = try XCTUnwrap(inbox.entries.first)
        XCTAssertTrue(entry.matches(localizedName) && entry.matches("paint") && entry.matches("MSPAINT.EXE"))
        XCTAssertFalse(entry.matches("unknown"))
        XCTAssertEqual(entry.icon?.pixels.width,256)
        let program = NSTextField()
        let favorites = RemoteAppFavorites(dataDir:FileManager.default.temporaryDirectory,hostID:UUID().uuidString)
        let popup = RemoteAppFavoritesMenu(favorites,sheet:HModal(title:"Test"),program:program,
            arguments:NSTextField(),directory:NSTextField(),error:NSTextField())
        let menu = popup.results(inbox.entries)
        let publication = try XCTUnwrap(menu.items[1].submenu)
        XCTAssertTrue(menu.items[1].isEnabled)
        XCTAssertNil(menu.items[1].representedObject)
        XCTAssertEqual(publication.items.count,2)
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        popup.publicationPasteboard = clipboard
        program.stringValue = "draft"
        publication.performActionForItem(at:0)
        XCTAssertEqual(clipboard.string(forType:.string),other["path"])
        publication.performActionForItem(at:1)
        XCTAssertEqual(clipboard.string(forType:.string),RemoteAppPolicy.allowListCommand)
        XCTAssertEqual(program.stringValue,"draft")
        XCTAssertNotNil(menu.items[0].image)
        menu.performActionForItem(at:0)
        XCTAssertEqual(program.stringValue,"||Paint")
        paint["icon"] = try png(257)
        inbox.waiting = true
        inbox.receive(try envelope([paint]))
        XCTAssertEqual(inbox.entries.count,2)
        XCTAssertNil(RemoteAppCatalog.listings(try envelope([paint])))
        XCTAssertNil(RemoteAppCatalog.listings(try envelope(Array(repeating:other,count:257))))
    }

    func testLauncherControlsCatalogReceptionOnlyWhileAllowed() throws {
        let window = window()
        window.makeKeyAndOrderFront(nil)
        var options = hb_rd_opts()
        options.proto = HB_RD_RDP
        options.port = 3389
        let session = "127.0.0.1".withCString { options.host = $0; return RdSession(opts:&options) }
        let launcher = RemoteAppLauncher(isCurrent:{ true },available:{ true },send:{ _ in XCTFail("stale launch"); return 1 })
        defer { launcher.invalidate(); window.close(); session.free_() }
        launcher.session = session
        launcher.favorites = RemoteAppFavorites(dataDir:FileManager.default.temporaryDirectory,hostID:UUID().uuidString)
        var allowed = true
        launcher.catalogAllowed = { allowed }
        launcher.present(in:window)
        let modal = try XCTUnwrap(launcher.modal)
        let picker = try XCTUnwrap(descendants(modal).compactMap { $0 as? RemoteAppFavoritesMenu }.first)
        let menu = try XCTUnwrap(picker.menu)
        func invoke(_ title:String) throws {
            picker.menuNeedsUpdate(menu)
            let item = try XCTUnwrap(menu.item(withTitle:title))
            menu.performActionForItem(at:menu.index(of:item))
        }
        let receive = L("接收一次 Helper 应用列表")
        let catalog = "HarborRemoteApps/1 WyJDYWxjIl0="
        try invoke(receive)
        XCTAssertTrue(session.catalog.waiting)
        let cancelled = session.catalogGrant
        try invoke(L("取消接收 Helper 应用列表"))
        session.receiveCatalog(catalog,grant:session.catalogGrant)
        XCTAssertTrue(session.catalog.entries.isEmpty)
        try invoke(receive)
        XCTAssertNotEqual(cancelled,session.catalogGrant)
        session.receiveCatalog(catalog,grant:cancelled)
        XCTAssertTrue(session.catalog.waiting)
        XCTAssertTrue(session.catalog.entries.isEmpty)
        session.receiveCatalog(catalog,grant:session.catalogGrant)
        XCTAssertFalse(session.catalog.waiting)
        picker.results(session.catalog.entries).performActionForItem(at:0)
        try invoke(receive)
        try invoke(L("清除本次连接的 Helper 应用列表"))
        session.receiveCatalog(catalog,grant:session.catalogGrant)
        XCTAssertTrue(session.catalog.entries.isEmpty)
        XCTAssertFalse(try XCTUnwrap(modal.permitsDismissal)(true))
        picker.menuNeedsUpdate(menu)
        let old = try XCTUnwrap(menu.item(withTitle:receive))
        allowed = false
        menu.performActionForItem(at:menu.index(of:old))
        XCTAssertFalse(session.catalog.waiting)
        picker.menuNeedsUpdate(menu)
        XCTAssertNil(menu.item(withTitle:receive))
    }

    func testCatalogArrivesAfterLaunchFormAndReplacesOldMenu() throws {
        var options = hb_rd_opts()
        options.proto = HB_RD_RDP
        options.port = 3389
        let session = "127.0.0.1".withCString { options.host = $0; return RdSession(opts:&options) }
        defer { session.free_() }
        let sheet = HModal(title:"Test")
        let program = NSTextField(string:"draft"), error = NSTextField()
        let favorites = RemoteAppFavorites(dataDir:FileManager.default.temporaryDirectory,hostID:UUID().uuidString)
        let popup = RemoteAppFavoritesMenu(favorites,sheet:sheet,program:program,
            arguments:NSTextField(),directory:NSTextField(),error:error,session:session)
        func searches() -> Int {
            descendants(sheet).filter { $0.accessibilityIdentifier()=="remote-app-catalog-search" }.count
        }
        XCTAssertEqual(searches(),0)
        session.allowCatalog(true)
        session.receiveCatalog("HarborRemoteApps/1 WyJDYWxjIl0=",grant:session.catalogGrant)
        XCTAssertEqual(searches(),1)
        let old = popup.results(session.catalog.entries)
        session.allowCatalog(true)
        session.receiveCatalog("invalid",grant:session.catalogGrant)
        XCTAssertEqual(session.catalog.aliases,["Calc"])
        XCTAssertEqual(error.stringValue,L("Helper 应用目录刷新失败"))
        let menu = try XCTUnwrap(popup.menu)
        popup.menuNeedsUpdate(menu)
        XCTAssertNotNil(menu.item(withTitle:L("上次收到的 Helper 应用")))
        session.allowCatalog(true)
        session.receiveCatalog("HarborRemoteApps/1 WyJFZGl0b3IiXQ==",grant:session.catalogGrant)
        XCTAssertTrue(error.stringValue.isEmpty)
        popup.menuNeedsUpdate(menu)
        XCTAssertNil(menu.item(withTitle:L("上次收到的 Helper 应用")))
        XCTAssertNotNil(menu.item(withTitle:L("本次连接的 Helper 应用")))
        XCTAssertEqual(searches(),1)
        old.performActionForItem(at:0)
        XCTAssertEqual(program.stringValue,"draft")
        XCTAssertFalse(error.stringValue.isEmpty)
        popup.results(session.catalog.entries).performActionForItem(at:0)
        XCTAssertEqual(program.stringValue,"||Editor")
        XCTAssertTrue(error.stringValue.isEmpty)
        let search = try XCTUnwrap(descendants(sheet).compactMap { $0 as? NSSearchField }.first)
        search.stringValue = "Editor"
        session.setViewOnly(true)
        XCTAssertTrue(search.isHidden)
        XCTAssertTrue(search.stringValue.isEmpty)
        XCTAssertTrue(session.catalog.entries.isEmpty)
        popup.menuNeedsUpdate(menu)
        XCTAssertNil(menu.item(withTitle:L("本次连接的 Helper 应用")))
    }

    func testFavoriteTracksCurrentAliasTargetAcrossRefresh() throws {
        var options = hb_rd_opts()
        options.proto = HB_RD_RDP
        options.port = 3389
        let session = "127.0.0.1".withCString { options.host = $0; return RdSession(opts:&options) }
        defer { session.free_() }
        let favorites = RemoteAppFavorites(dataDir:FileManager.default.temporaryDirectory,hostID:UUID().uuidString)
        try favorites.update("||edit",add:true)
        defer { try? FileManager.default.removeItem(at:favorites.file) }
        let program = NSTextField(string:"draft"), error = NSTextField()
        let popup = RemoteAppFavoritesMenu(favorites,sheet:HModal(title:"Test"),program:program,
            arguments:NSTextField(),directory:NSTextField(),error:error,session:session)
        func refresh(_ path:String) throws {
            let record = ["id":String(repeating:"a",count:64),"name":"Editor","alias":"Edit","path":path]
            let data = try JSONEncoder().encode([record])
            session.allowCatalog(true)
            session.receiveCatalog("HarborRemoteApps/2 "+data.base64EncodedString(),grant:session.catalogGrant)
        }
        let menu = try XCTUnwrap(popup.menu)
        try refresh("old.exe")
        popup.menuNeedsUpdate(menu)
        let index = menu.indexOfItem(withTitle:"||edit")
        XCTAssertEqual(try XCTUnwrap(menu.item(at:index)).toolTip,"old.exe")
        try refresh("new.exe")
        menu.performActionForItem(at:index)
        XCTAssertEqual(program.stringValue,"draft")
        XCTAssertFalse(error.stringValue.isEmpty)
        popup.menuNeedsUpdate(menu)
        menu.performActionForItem(at:menu.indexOfItem(withTitle:"||edit"))
        XCTAssertEqual(program.stringValue,"||edit")
        popup.menuNeedsUpdate(menu)
        XCTAssertNotNil(menu.item(withTitle:L("取消收藏当前应用")))
        XCTAssertTrue(popup.validateSelection("||edit"))
        try refresh("replacement.exe")
        XCTAssertFalse(popup.validateSelection("||edit"))
    }

    func testPublicationMenuPreservesClipboardWhenAppBecomesPublished() throws {
        var options = hb_rd_opts()
        options.proto = HB_RD_RDP
        options.port = 3389
        let session = "127.0.0.1".withCString { options.host = $0; return RdSession(opts:&options) }
        defer { session.free_() }
        let favorites = RemoteAppFavorites(dataDir:FileManager.default.temporaryDirectory,hostID:UUID().uuidString)
        let error = NSTextField()
        let popup = RemoteAppFavoritesMenu(favorites,sheet:HModal(title:"Test"),program:NSTextField(),
            arguments:NSTextField(),directory:NSTextField(),error:error,session:session)
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        popup.publicationPasteboard = clipboard
        var record = ["id":String(repeating:"b",count:64),"name":"Editor","path":"editor.exe"]
        func refresh() throws {
            let data = try JSONEncoder().encode([record])
            session.allowCatalog(true)
            session.receiveCatalog("HarborRemoteApps/2 "+data.base64EncodedString(),grant:session.catalogGrant)
        }
        try refresh()
        let menu = try XCTUnwrap(popup.results(session.catalog.entries).items.first?.submenu)
        menu.performActionForItem(at:0)
        XCTAssertEqual(clipboard.string(forType:.string),"editor.exe")
        record["alias"] = "Edit"
        try refresh()
        XCTAssertEqual(session.catalog.entries.first?.alias,"Edit")
        let count = clipboard.changeCount
        menu.performActionForItem(at:0)
        menu.performActionForItem(at:1)
        XCTAssertEqual(clipboard.changeCount,count)
        XCTAssertFalse(error.stringValue.isEmpty)
    }

    func testOneShotHelperInbox() {
        let text = "HarborRemoteApps/1 WyJDYWxjIiwiRWRpdG9yIl0="
        var inbox = RemoteAppCatalogInbox()
        inbox.receive(text)
        XCTAssertTrue(inbox.aliases.isEmpty)
        inbox.waiting = true
        inbox.waiting = false
        inbox.receive(text)
        XCTAssertTrue(inbox.aliases.isEmpty)
        inbox.waiting = true
        inbox.receive(text)
        XCTAssertFalse(inbox.waiting)
        inbox.receive("invalid")
        XCTAssertEqual(inbox.aliases,["Calc","Editor"])
        inbox = .init()
        XCTAssertTrue(inbox.aliases.isEmpty)
        inbox.waiting = true
        inbox.receive("invalid")
        XCTAssertFalse(inbox.waiting)
        XCTAssertTrue(inbox.aliases.isEmpty)
    }

    func testHelperCatalogOnlyPrefillsPublishedAlias() throws {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        let program = NSTextField(string:"old"), args = NSTextField(string:"private"), dir = NSTextField(string:"old")
        let favorites = RemoteAppFavorites(dataDir:FileManager.default.temporaryDirectory,hostID:UUID().uuidString)
        let popup = RemoteAppFavoritesMenu(favorites,sheet:HModal(title:"Test"),program:program,arguments:args,directory:dir,error:NSTextField())
        XCTAssertTrue(pb.setString("HarborRemoteApps/1 WyJDYWxjIiwiRWRpdG9yIl0=\r\n",forType:.string))
        let menu = try XCTUnwrap(popup.catalogMenu(from:pb))
        XCTAssertEqual(menu.items.map(\.title),["Calc","Editor"])
        XCTAssertEqual(program.stringValue,"old")
        menu.performActionForItem(at:1)
        XCTAssertEqual(program.stringValue,"||Editor")
        XCTAssertEqual(args.stringValue,"")
        XCTAssertEqual(dir.stringValue,"")
        XCTAssertNil(RemoteAppCatalog.decode("HarborRemoteApps/2 WyJDYWxjIiwiRWRpdG9yIl0="))
        for aliases in [[],["a","A"],["||bad"],["bad\nalias"],["C:\\app.exe"],[String(repeating:"x",count:256)],(0...256).map(String.init)] {
            let payload = try JSONEncoder().encode(aliases).base64EncodedString()
            XCTAssertNil(RemoteAppCatalog.decode("HarborRemoteApps/1 " + payload))
        }
    }
    func testUpdateAndTrashOnlyMatchingLauncher() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:root) }
        let favorites = RemoteAppFavorites(dataDir:root,hostID:"fixture")
        let program = "||editor"
        try favorites.update(program,add:true)
        let apps = root.appendingPathComponent("Apps")
        let app = try RemoteAppShortcut.install(program,favorites:favorites,applications:apps)
        let next = root.appendingPathComponent("New Harbor.app")
        func update() throws -> URL {
            try RemoteAppShortcut.install(program,favorites:favorites,replacing:true,applications:apps,harbor:next)
        }
        let foreign = app.appendingPathComponent("unrelated")
        try Data([1]).write(to:foreign)
        XCTAssertThrowsError(try update())
        XCTAssertThrowsError(try RemoteAppShortcut.trash(program,favorites:favorites,applications:apps) { _ in XCTFail() })
        XCTAssertEqual(try Data(contentsOf:foreign),Data([1]))
        try fm.removeItem(at:foreign)
        XCTAssertEqual(try update().path,app.path)
        let data = try Data(contentsOf:app.appendingPathComponent("Contents/Info.plist"))
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from:data,format:nil) as? [String:String])
        XCTAssertEqual(info["HarborApplication"],next.path)
        let record = URL(fileURLWithPath:try XCTUnwrap(info["HarborShortcut"]))
        XCTAssertEqual(try RemoteAppShortcut.resolve(record,dataDir:root).0,favorites.hostID)
        try RemoteAppShortcut.trash(program,favorites:favorites,applications:apps) {
            try fm.moveItem(at:$0,to:root.appendingPathComponent("Trash"))
        }
        XCTAssertFalse(fm.fileExists(atPath:app.path))
        XCTAssertFalse(fm.fileExists(atPath:record.path))
        XCTAssertEqual(try favorites.load(),[program])
        XCTAssertThrowsError(try update())
    }

    func testShortcutMenuAllowsCleanupAfterUnfavoriting() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let apps = root.appendingPathComponent("Apps")
        let favorites = RemoteAppFavorites(dataDir:root,hostID:"menu")
        let program = NSTextField(string:"||editor")
        try favorites.update(program.stringValue,add:true)
        let app = try RemoteAppShortcut.install(program.stringValue,favorites:favorites,applications:apps)
        let popup = RemoteAppFavoritesMenu(favorites,sheet:HModal(title:"Test"),program:program,
            arguments:NSTextField(),directory:NSTextField(),error:NSTextField(),applications:apps)
        let menu = try XCTUnwrap(popup.menu)
        for saved in [true,false,true] {
            try favorites.update(program.stringValue,add:saved)
            popup.menuNeedsUpdate(menu)
            XCTAssertNotNil(menu.item(withTitle:L("将 Mac 启动应用移到废纸篓")))
            XCTAssertEqual(menu.item(withTitle:L("更新 Mac 启动应用…")) != nil,saved)
            XCTAssertTrue(FileManager.default.fileExists(atPath:app.path))
        }
        program.stringValue = "||other"
        popup.menuNeedsUpdate(menu)
        XCTAssertNil(menu.item(withTitle:L("将 Mac 启动应用移到废纸篓")))
    }

    func testShortcutRollbackOnlyRemovesItsOwnNewRecord() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:root) }
        let favorites = RemoteAppFavorites(dataDir:root,hostID:"rollback")
        let program = "||editor"
        try favorites.update(program,add:true)
        let apps = root.appendingPathComponent("Apps")
        let app = try RemoteAppShortcut.install(program,favorites:favorites,applications:apps)
        let dir = root.appendingPathComponent("remote-app-shortcuts")
        let url = try XCTUnwrap(fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil).first)
        let bytes = try Data(contentsOf:url)
        let record = try JSONDecoder().decode(RemoteAppShortcut.self,from:bytes)
        try fm.removeItem(at:app)
        var attempts = 0
        func fail() throws {
            attempts += 1
            throw CocoaError(.fileWriteNoPermission)
        }
        XCTAssertThrowsError(try record.publish(in:root,installBundle:fail))
        XCTAssertEqual(attempts,1)
        XCTAssertEqual(try Data(contentsOf:url),bytes)
        try fm.removeItem(at:url)
        XCTAssertThrowsError(try record.publish(in:root) {
            XCTAssertThrowsError(try record.publish(in:root) { XCTFail("Concurrent install used a pending record") }) {
                XCTAssertEqual(($0 as? POSIXError)?.code,.EBUSY)
            }
            try fail()
        })
        XCTAssertEqual(attempts,2)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath:dir.path),[])
        let replacement = Data("other".utf8)
        XCTAssertThrowsError(try record.publish(in:root) {
            try replacement.write(to:url,options:.atomic)
            try fail()
        })
        XCTAssertEqual(attempts,3)
        XCTAssertEqual(try Data(contentsOf:url),replacement)
        XCTAssertThrowsError(try record.publish(in:root,installBundle:fail))
        XCTAssertEqual(attempts,3)
        XCTAssertEqual(try Data(contentsOf:url),replacement)
    }

    func testShortcutResolvesOnlyCurrentLocalFavoriteAndNeverOverwritesBundle() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Harbor's \(UUID().uuidString)")
        defer { try? fm.removeItem(at:root) }
        let favorites = RemoteAppFavorites(dataDir:root,hostID:"test/host")
        let program = "C:\\Apps\\Bob's Tools\\Editor.exe"
        let apps = root.appendingPathComponent("Applications")
        let harbor = root.appendingPathComponent("Harbor's Build.app")
        func install() throws -> URL {
            try RemoteAppShortcut.install(program,favorites:favorites,applications:apps,harbor:harbor)
        }
        XCTAssertThrowsError(try install())
        try favorites.update(program,add:true)
        let app = try install()
        XCTAssertEqual(app.pathExtension,"app")
        let executable = try XCTUnwrap(Bundle(url:app)?.executableURL)
        XCTAssertTrue(fm.isExecutableFile(atPath:executable.path))
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/RemoteAppProxy")
        XCTAssertTrue(fm.contentsEqual(atPath:executable.path,andPath:helper.path))
        let info = try XCTUnwrap(Bundle(url:app)?.infoDictionary)
        XCTAssertEqual(info["HarborApplication"] as? String,harbor.path)
        XCTAssertThrowsError(try install())
        XCTAssertTrue(fm.contentsEqual(atPath:executable.path,andPath:helper.path))
        let dir = root.appendingPathComponent("remote-app-shortcuts")
        let record = try XCTUnwrap(fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil).first)
        let path = try XCTUnwrap(info["HarborShortcut"] as? String)
        XCTAssertEqual(URL(fileURLWithPath:path).resolvingSymlinksInPath().path,record.resolvingSymlinksInPath().path)
        let (host,request) = try RemoteAppShortcut.resolve(record,dataDir:root)
        XCTAssertEqual(host,favorites.hostID)
        XCTAssertEqual(request,RemoteAppLaunchRequest(program:program))
        XCTAssertThrowsError(try RemoteAppShortcut.resolve(record,dataDir:apps))
        let copy = dir.appendingPathComponent("other.harborremoteapp")
        try fm.copyItem(at:record,to:copy)
        XCTAssertThrowsError(try RemoteAppShortcut.resolve(copy,dataDir:root))
        try favorites.update(program,add:false)
        XCTAssertThrowsError(try RemoteAppShortcut.resolve(record,dataDir:root))
        XCTAssertTrue(RemoteAppShortcut.installed(program,favorites:favorites,applications:apps))
        XCTAssertThrowsError(try RemoteAppShortcut.install(program,favorites:favorites,replacing:true,applications:apps))
        let original = try Data(contentsOf:record)
        let mismatch = RemoteAppShortcut(hostID:"another",programHash:"unrelated")
        try JSONEncoder().encode(mismatch).write(to:record,options:.atomic)
        XCTAssertThrowsError(try RemoteAppShortcut.trash(program,favorites:favorites,applications:apps) { _ in XCTFail() })
        try original.write(to:record,options:.atomic)
        try RemoteAppShortcut.trash(program,favorites:favorites,applications:apps) {
            try fm.moveItem(at:$0,to:root.appendingPathComponent("Trash"))
        }
        XCTAssertFalse(fm.fileExists(atPath:record.path))
        XCTAssertFalse(fm.fileExists(atPath:executable.path))
        XCTAssertEqual(try favorites.load(),[])
    }
    func testFavoriteSelectionRequiresConfirmationAndDropsOldArguments() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let favorites = RemoteAppFavorites(dataDir:root,hostID:"host/a")
        let window = window()
        var sent: [RemoteAppLaunchRequest] = []
        let launcher = RemoteAppLauncher(isCurrent:{ true },available:{ true },send:{ sent.append($0); return 1 })
        launcher.favorites = favorites
        defer { launcher.invalidate(); window.close(); try? FileManager.default.removeItem(at:root) }
        launcher.present(in:window); pump()
        let modal = try XCTUnwrap(launcher.modal)
        let popup = try XCTUnwrap(descendants(modal).compactMap { $0 as? RemoteAppFavoritesMenu }.first)
        let menu = try XCTUnwrap(popup.menu)
        let program = try field(launcher,"program")
        program.stringValue = " ||editor "
        try field(launcher,"arguments").stringValue = "--private"
        try field(launcher,"directory").stringValue = "private"
        XCTAssertTrue(menu.delegate === popup)
        popup.menuNeedsUpdate(menu)
        XCTAssertTrue(try XCTUnwrap(menu.item(at:1)).isEnabled)
        menu.performActionForItem(at:1)
        XCTAssertEqual(try favorites.load(),["||editor"])
        XCTAssertEqual(try RemoteAppFavorites(dataDir:root,hostID:"host/b").load(),[])
        program.stringValue = "other.exe"
        popup.menuNeedsUpdate(menu)
        let item = try XCTUnwrap(menu.items.firstIndex { $0.representedObject as? String == "||editor" })
        menu.performActionForItem(at:item)
        XCTAssertEqual(program.stringValue,"||editor")
        popup.menuNeedsUpdate(menu)
        menu.performActionForItem(at:1)
        XCTAssertEqual(try favorites.load(),[])
        XCTAssertTrue(sent.isEmpty)
        try submit(launcher)
        XCTAssertEqual(sent,[RemoteAppLaunchRequest(program:"||editor")!])
    }

    func testFavoriteLimitAndCorruptFilePreservation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let favorites = RemoteAppFavorites(dataDir:root,hostID:"a")
        for i in 0..<64 { try favorites.update("app-\(i)",add:true) }
        try favorites.update("app-0",add:true)
        XCTAssertThrowsError(try favorites.update("overflow",add:true))
        XCTAssertEqual(try favorites.load().count,64)
        let corrupt = try JSONEncoder().encode(["bad\npath"])
        try corrupt.write(to:favorites.file)
        XCTAssertThrowsError(try favorites.update("app",add:true))
        XCTAssertEqual(try Data(contentsOf:favorites.file),corrupt)
    }
    private func pump() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05)) }
    private func window() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect:NSRect(x:100,y:100,width:900,height:800),styleMask:.titled,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; return window
    }
    private func descendants(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func field(_ launcher: RemoteAppLauncher,_ name: String) throws -> NSTextField {
        let modal = try XCTUnwrap(launcher.modal)
        return try XCTUnwrap(descendants(modal).first { $0.accessibilityIdentifier() == "remote-app-add-"+name } as? NSTextField)
    }
    private func submit(_ launcher: RemoteAppLauncher) throws {
        let modal = try XCTUnwrap(launcher.modal)
        let button = try XCTUnwrap(descendants(modal).first { $0.accessibilityIdentifier() == "remote-app-add-launch" } as? NSButton)
        button.performClick(nil); pump()
    }
    private func receipt(_ launcher: RemoteAppLauncher,id: UInt64,stage: hb_rd_rail_stage = HB_RD_RAIL_APP_STARTED,key: String = "") {
        var event = hb_rd_event(); event.type = HB_RD_EV_RAIL; event.id = id; event.code = Int32(stage.rawValue)
        key.withCString { event.text = UnsafeMutablePointer(mutating:$0); launcher.receive(event) }
    }
    func testChangedAliasTargetRequiresReselectionBeforeLaunch() throws {
        let window = window()
        window.makeKeyAndOrderFront(nil)
        var options = hb_rd_opts()
        options.proto = HB_RD_RDP
        options.port = 3389
        let session = "127.0.0.1".withCString { options.host = $0; return RdSession(opts:&options) }
        var requests = [RemoteAppLaunchRequest]()
        let launcher = RemoteAppLauncher(isCurrent:{ true },available:{ true },send:{ requests.append($0); return 1 })
        defer { launcher.invalidate(); window.close(); session.free_() }
        launcher.session = session
        launcher.favorites = RemoteAppFavorites(dataDir:FileManager.default.temporaryDirectory,hostID:UUID().uuidString)
        func publish(_ path:String) throws {
            let data = try JSONEncoder().encode([["id":String(repeating:"a",count:64),"name":"Editor","alias":"Edit","path":path]])
            session.allowCatalog(true)
            session.receiveCatalog("HarborRemoteApps/2 "+data.base64EncodedString(),grant:session.catalogGrant)
            XCTAssertEqual(session.catalog.entries.first?.path,path)
        }
        try publish("old.exe")
        launcher.present(in:window)
        let modal = try XCTUnwrap(launcher.modal)
        let menu = try XCTUnwrap(descendants(modal).compactMap { $0 as? RemoteAppFavoritesMenu }.first)
        menu.results(session.catalog.entries).performActionForItem(at:0)
        XCTAssertEqual(try field(launcher,"program").stringValue,"||Edit")
        let arguments = try field(launcher,"arguments"), directory = try field(launcher,"directory")
        arguments.stringValue = "--draft"
        directory.stringValue = "C:\\Documents"
        try publish("new.exe")
        XCTAssertFalse(try XCTUnwrap(modal.permitsDismissal)(true))
        XCTAssertTrue(menu.validateSelection("manual.exe"))
        XCTAssertFalse(menu.validateSelection(" ||edit "))
        let choices = try XCTUnwrap(menu.menu)
        menu.menuNeedsUpdate(choices)
        let save = try XCTUnwrap(choices.item(withTitle:L("在本机收藏当前路径或别名")))
        choices.performActionForItem(at:choices.index(of:save))
        let favorites = try XCTUnwrap(launcher.favorites)
        defer { try? FileManager.default.removeItem(at:favorites.file) }
        XCTAssertTrue(try favorites.load().isEmpty)
        XCTAssertTrue(requests.isEmpty)
        XCTAssertTrue(launcher.modal === modal)
        XCTAssertEqual(arguments.stringValue,"--draft")
        XCTAssertEqual(directory.stringValue,"C:\\Documents")
        guard requests.isEmpty else { return }
        menu.results(session.catalog.entries).performActionForItem(at:0)
        XCTAssertEqual(try field(launcher,"program").stringValue,"||Edit")
        XCTAssertTrue(launcher.canLaunch)
        try submit(launcher)
        XCTAssertEqual(requests.map(\.program),["||Edit"])
        XCTAssertNil(launcher.modal)
    }

    func testLauncherWithCatalogAcrossThemes() throws {
        let window = window()
        window.makeKeyAndOrderFront(nil)
        var options = hb_rd_opts()
        options.proto = HB_RD_RDP
        options.port = 3389
        let launcher = RemoteAppLauncher(isCurrent:{ true },available:{ true },send:{ _ in XCTFail(); return 0 })
        defer { launcher.invalidate(); window.close() }
        launcher.favorites = RemoteAppFavorites(dataDir:FileManager.default.temporaryDirectory,hostID:UUID().uuidString)
        try ThemeCapture.run(in:window,widths:[680]) { name in
            let session = "127.0.0.1".withCString { options.host = $0; return RdSession(opts:&options) }
            defer { session.free_() }
            launcher.session = session
            let early = window.contentView?.bounds.width == 1440
            func deliver() {
                session.allowCatalog(true)
                session.receiveCatalog("HarborRemoteApps/1 WyJDYWxjIl0=",grant:session.catalogGrant)
            }
            if early { deliver() }
            launcher.present(in:window)
            let modal = try XCTUnwrap(launcher.modal)
            let program = try field(launcher,"program")
            program.stringValue = "||Calc"
            if !early { deliver() }
            XCTAssertEqual(program.stringValue,"||Calc")
            modal.window?.contentView?.layoutSubtreeIfNeeded()
            let views = descendants(modal)
            let search = try XCTUnwrap(views.first { $0.accessibilityIdentifier()=="remote-app-catalog-search" })
            let favorites = try XCTUnwrap(views.first { $0.accessibilityIdentifier()=="remote-app-favorites" })
            let stack = try XCTUnwrap(search.superview as? NSStackView)
            XCTAssertLessThan(try XCTUnwrap(stack.arrangedSubviews.firstIndex(of:search)),
                              try XCTUnwrap(stack.arrangedSubviews.firstIndex(of:favorites)))
            let launch = try XCTUnwrap(views.first { $0.accessibilityIdentifier()=="remote-app-add-launch" })
            var rects = [NSRect]()
            for control in [search,favorites,program,try field(launcher,"arguments"),try field(launcher,"directory"),launch] {
                let rect = control.convert(control.bounds,to:modal)
                XCTAssertFalse(control.isHiddenOrHasHiddenAncestor || rect.isEmpty,name)
                XCTAssertTrue(modal.bounds.contains(rect),name)
                XCTAssertFalse(rects.contains { $0.intersects(rect) },name)
                rects.append(rect)
            }
            try ThemeCapture.snapshot(modal,name:"launcher-"+name)
            modal.dismiss(false)
            pump()
        }
    }
    func testExplicitFormKeepsInvalidDraftAndQueuesExactlyOneLiteralLaunch() throws {
        let window = window(); var requests: [RemoteAppLaunchRequest] = []
        let launcher = RemoteAppLauncher(isCurrent:{ true },available:{ true },send:{ requests.append($0);return 41 })
        defer { launcher.invalidate(); window.close() }
        launcher.present(in:window); pump()
        let program = try field(launcher,"program"), arguments = try field(launcher,"arguments"), directory = try field(launcher,"directory")
        program.stringValue = "bad\n.exe"; arguments.stringValue = "--literal \"a b\""
        try submit(launcher); XCTAssertNotNil(launcher.modal); XCTAssertTrue(requests.isEmpty)
        XCTAssertEqual(arguments.stringValue,"--literal \"a b\"")
        program.stringValue = "C:\\Program Files\\App\\app.exe"; directory.stringValue = "C:\\App Data"
        try submit(launcher)
        XCTAssertNil(launcher.modal); XCTAssertEqual(launcher.pendingID,41); XCTAssertFalse(launcher.canLaunch)
        XCTAssertEqual(requests,[RemoteAppLaunchRequest(program:program.stringValue,arguments:arguments.stringValue,directory:directory.stringValue)!])
        launcher.present(in:window); pump(); XCTAssertNil(launcher.modal); XCTAssertEqual(requests.count,1)
    }
    func testAvailabilityChangeAndQueueRejectionPreserveDraftAndCancelNeverSubmits() throws {
        let window = window(); var available = true, sent = 0
        let launcher = RemoteAppLauncher(isCurrent:{ true },available:{ available },send:{ _ in sent += 1;return 0 })
        defer { launcher.invalidate(); window.close() }
        launcher.present(in:window); pump(); let program = try field(launcher,"program"); program.stringValue = "||editor"
        available = false; try submit(launcher); XCTAssertEqual(sent,0); XCTAssertNotNil(launcher.modal)
        available = true; try submit(launcher); XCTAssertEqual(sent,1); XCTAssertNotNil(launcher.modal)
        XCTAssertEqual(program.stringValue,"||editor"); XCTAssertNil(launcher.pendingID)
        launcher.modal?.dismiss(false); pump(); XCTAssertNil(launcher.modal); XCTAssertEqual(sent,1)
        available = false; launcher.present(in:window); XCTAssertNil(launcher.modal)
    }
    func testPublicationGuideUsesOnlyMatchingDeniedProgram() throws {
        let window = window()
        let launcher = RemoteAppLauncher(isCurrent:{ true },available:{ true },send:{ _ in 41 })
        defer { launcher.invalidate(); window.close() }
        var targets = [String]()
        launcher.onPolicy = { [weak launcher] in targets.append(launcher?.deniedProgram ?? "") }
        launcher.present(in:window); pump()
        try field(launcher,"program").stringValue = "||Editor"
        try submit(launcher)
        receipt(launcher,id:41,stage:HB_RD_RAIL_EXEC_FAILED,key:"execute_response_timeout")
        receipt(launcher,id:40,stage:HB_RD_RAIL_EXEC_FAILED,key:"not_in_allowlist")
        XCTAssertTrue(targets.isEmpty)
        receipt(launcher,id:41,stage:HB_RD_RAIL_EXEC_FAILED,key:"not_in_allowlist")
        XCTAssertEqual(targets,["||Editor"])
        XCTAssertTrue(launcher.canLaunch)
        let command = RemoteAppPolicy.allowListCommand
        XCTAssertTrue(command.contains("New-RDRemoteApp"))
        XCTAssertTrue(command.contains("-ceq 'YES'"))
        XCTAssertTrue(command.contains("-CommandLineSetting DoNotAllow"))
        XCTAssertFalse(command.contains("||Editor"))
        XCTAssertFalse(command.contains("fDisabledAllowList"))
    }
    func testUnknownResultsKeepReservationAndOnlyTheMatchingLateReceiptAllowsAnotherLaunch() throws {
        for key in ["execute_response_timeout","execute_send_failed"] {
            let window = window(); var sent: UInt64 = 0
            let launcher = RemoteAppLauncher(isCurrent:{ true },available:{ true },send:{ _ in sent += 1; return sent })
            defer { launcher.invalidate(); window.close() }
            launcher.present(in:window); pump(); try field(launcher,"program").stringValue = "editor.exe"; try submit(launcher)
            receipt(launcher,id:0); receipt(launcher,id:999)
            XCTAssertEqual(launcher.pendingID,1)
            receipt(launcher,id:1,stage:HB_RD_RAIL_EXEC_FAILED,key:key)
            XCTAssertEqual(launcher.pendingID,1); XCTAssertFalse(launcher.canLaunch)
            XCTAssertEqual(launcher.status,L("新应用启动结果未知；为避免重复启动，将等待回执。也可手动重新连接。"))
            launcher.present(in:window); XCTAssertNil(launcher.modal); XCTAssertEqual(sent,1)
            receipt(launcher,id:1); XCTAssertNil(launcher.pendingID); XCTAssertTrue(launcher.canLaunch)
            launcher.present(in:window); pump(); try field(launcher,"program").stringValue = "second.exe"; try submit(launcher)
            receipt(launcher,id:1); XCTAssertEqual(launcher.pendingID,2)
            receipt(launcher,id:2,stage:HB_RD_RAIL_EXEC_FAILED,key:"file_not_found")
            XCTAssertNil(launcher.pendingID); XCTAssertTrue(launcher.canLaunch); XCTAssertEqual(sent,2)
        }
    }
    func testWhitelistAndReadOnlyFailuresAreScopedToTheAdditionalRequest() throws {
        let window = window(); var sent: UInt64 = 0, policies = 0
        let launcher = RemoteAppLauncher(isCurrent:{ true },available:{ true },send:{ _ in sent += 1;return sent })
        launcher.onPolicy = { policies += 1 }; defer { launcher.invalidate(); window.close() }
        for key in ["not_in_allowlist","request_revoked","view_only"] {
            launcher.present(in:window); pump(); try field(launcher,"program").stringValue = "editor.exe"; try submit(launcher)
            receipt(launcher,id:sent,stage:HB_RD_RAIL_EXEC_FAILED,key:key)
            XCTAssertNil(launcher.pendingID); XCTAssertTrue(launcher.canLaunch)
            receipt(launcher,id:sent,stage:HB_RD_RAIL_EXEC_FAILED,key:key)
        }
        XCTAssertEqual(policies,1); XCTAssertEqual(launcher.status,L("只读切换已撤销新应用启动请求。"))
    }
    func testChangedConnectionAndInvalidatedSheetCannotStartAnApplication() throws {
        let window = window(); var current = true, sent = 0
        let launcher = RemoteAppLauncher(isCurrent:{ current },available:{ true },send:{ _ in sent += 1;return 1 })
        defer { launcher.invalidate(); window.close() }
        launcher.present(in:window); pump(); try field(launcher,"program").stringValue = "editor.exe"
        current = false; try submit(launcher); XCTAssertEqual(sent,0); XCTAssertNotNil(launcher.modal)
        let old = try XCTUnwrap(launcher.modal); launcher.invalidate(); pump()
        XCTAssertNil(launcher.modal); current = true
        XCTAssertFalse(old.permitsDismissal?(true) ?? true); XCTAssertEqual(sent,0)
        launcher.present(in:window); XCTAssertNil(launcher.modal)
        receipt(launcher,id:1); XCTAssertNil(launcher.status)
    }
}
