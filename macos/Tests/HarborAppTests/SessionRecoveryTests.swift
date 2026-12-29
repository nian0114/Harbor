import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SessionRecoveryTests: AppControllerTestCase {
    func testPendingSessionsBarMatchesTerminalControls() throws {
        let window = MainWindow(startServices:false)
        defer { window.close() }
        var clicks = 0
        let bar = SessionRecoveryBar.pending(message:"17 sessions pending", count:17) { clicks += 1 }
        for width:CGFloat in [640,2560] {
            window.setContentSize(NSSize(width:width,height:640))
            let original = window.content.frame
            window.setRecoveryBanner(bar)
            bar.layoutSubtreeIfNeeded()
            let row = try XCTUnwrap(bar.subviews.compactMap { $0 as? NSStackView }.first)
            let button = try XCTUnwrap(row.arrangedSubviews.last as? TBtn)
            let label = try XCTUnwrap(row.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
            XCTAssertEqual(label.font?.pointSize,12)
            XCTAssertEqual(button.contentFont.pointSize,12)
            XCTAssertTrue(button.titleText.hasSuffix("(17)"))
            XCTAssertEqual(row.frame.minX,14)
            XCTAssertEqual(row.frame.maxX,bar.bounds.width-14)
            XCTAssertEqual(bar.frame.height,button.frame.height+13)
            XCTAssertEqual(window.content.frame.maxY,bar.frame.minY)
            button.performClick(nil)
            window.setRecoveryBanner(nil)
            XCTAssertEqual(window.content.frame,original)
        }
        XCTAssertEqual(clicks,2)
    }
    private var previousDelegate: NSApplicationDelegate?
    private var settings: OpaquePointer?
    private var app: App!
    private var directory: URL!
    override func setUpWithError() throws {
        try super.setUpWithError()
        previousDelegate = NSApp.delegate; app = App(); app.win = MainWindow(startServices:false); NSApp.delegate = app
        XCTAssertEqual(hb_vault_settings(Vault.shared.vault,&settings),HB_OK)
        Vault.shared.setSetting("session_exit_policy","ask")
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDownWithError() throws {
        app.recovery?.ignore(); app.recovery?.finish(restoreOnLaunch:false)
        app.mainWindows.forEach { $0.close() }; app.recovery = nil
        if let settings { _ = hb_vault_put(Vault.shared.vault,settings); hb_obj_free(settings) }
        NSApp.delegate = previousDelegate; app = nil
        try? FileManager.default.removeItem(at:directory)
        try super.tearDownWithError()
    }
    private func layout(clean:Bool = false,restore:Bool = true) -> SessionLayout {
        let local = SessionLayout.Pane(kind:.local,cwd:NSHomeDirectory(),title:"Saved local")
        let tab = SessionLayout.Tab(kind:.local,title:"Saved local",panes:[local],split:.init(paneID:local.id))
        return .init(cleanExit:clean,restoreOnLaunch:restore,windows:[.init(x:100,y:100,width:1000,height:700,selectedTabID:tab.id,tabs:[tab])])
    }
    @discardableResult private func start(_ saved:SessionLayout) throws -> SessionRecoveryCoordinator {
        let recovery = SessionRecoveryCoordinator(app:app,directory:directory)
        try recovery.store.write(saved); app.recovery = recovery; try recovery.start(); return recovery
    }
    private func descendants(_ v:NSView) -> [NSView] { [v]+v.subviews.flatMap(descendants) }
    func testEmptyTabSelectionDoesNotInvalidateRestorableSessions() throws {
        let recovery = SessionRecoveryCoordinator(app:app,directory:directory)
        let window = try XCTUnwrap(app.win)
        let tab = WsTab(leaf: TermTab.local(rows:24,cols:80))
        window.appendTransferredTab(tab)
        XCTAssertEqual(recovery.snapshot().windows.first?.selectedTabID,tab.id)
        window.newTabPage()
        let snapshot = recovery.snapshot()
        XCTAssertNil(snapshot.windows.first?.selectedTabID)
        XCTAssertEqual(snapshot.windows.first?.tabs.map(\.id),[tab.id])
        try recovery.store.write(snapshot)
    }
    func testCorruptSnapshotPreservesOriginalAndContinuesLayoutPersistence() throws {
        let recovery = SessionRecoveryCoordinator(app:app,directory:directory); app.recovery = recovery
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let bytes = Data("{incomplete".utf8); try bytes.write(to:recovery.store.file)
        try recovery.start()
        XCTAssertEqual(recovery.pendingTabCount,0); XCTAssertNil(recovery.lastWriteError)
        XCTAssertNil(app.win.attachedSheet)
        app.win.newLocalTab()
        XCTAssertTrue(recovery.finish(restoreOnLaunch:true))
        let saved = try XCTUnwrap(recovery.store.read())
        XCTAssertTrue(saved.cleanExit); XCTAssertTrue(saved.restoreOnLaunch)
        XCTAssertEqual(saved.windows.first?.tabs.count,1)
        let rejected = try XCTUnwrap(FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil).first { $0.lastPathComponent.hasPrefix("session-state-rejected-") })
        XCTAssertEqual(try Data(contentsOf:rejected),bytes)
    }
    func testIgnoringFocusedBannerReturnsToLocalTerminal() throws {
        let recovery=try start(layout())
        app.win.makeKeyAndOrderFront(nil)
        app.win.newLocalTab()
        let terminal=try XCTUnwrap(app.win.tabs[app.win.selTab].term)
        let ignore=try XCTUnwrap(descendants(app.win.contentView!).first {
            $0.accessibilityIdentifier()=="session-recovery-ignore"
        } as? HBtn)
        XCTAssertTrue(app.win.makeFirstResponder(ignore))
        XCTAssertTrue(app.win.firstResponder === ignore)
        ignore.performClick(nil)
        XCTAssertEqual(recovery.pendingTabCount,0)
        XCTAssertTrue(app.win.firstResponder === terminal)
    }
    func testEnglishRecoveryBanner() throws { try checkBanner("en",recover:false) }
    func testChineseRecoveryBanner() throws { try checkBanner("zh_CN",recover:true) }
    private func checkBanner(_ locale:String,recover:Bool) throws {
        let saved=(Lang.appliedChoice,Lang.activeCode,Lang.table)
        defer { Lang.apply(saved.0.rawValue,preferredLanguages:[saved.1],enTable:saved.2) }
        let root=Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        Lang.apply(locale,bundle:try XCTUnwrap(Bundle(url:root.appendingPathComponent("Harbor.app"))))
        let state=layout(),recovery=try start(state)
        let banner=try XCTUnwrap(descendants(app.win.contentView!).first { $0.accessibilityIdentifier()=="session-recovery-banner" })
        let buttons=descendants(banner).compactMap { $0 as? HBtn }
        if locale=="en" {
            let message=try XCTUnwrap(descendants(banner).compactMap { $0 as? NSTextField }.first)
            XCTAssertTrue(message.stringValue.contains("previous tab and its split layout"))
        }
        XCTAssertEqual(buttons.count,2)
        try ThemeCapture.run(in:app.win,widths:[640,900]) { name in
            for button in buttons {
                let rect=button.convert(button.bounds,to:banner)
                XCTAssertTrue(banner.bounds.contains(rect),name)
                XCTAssertGreaterThanOrEqual(rect.width,button.intrinsicContentSize.width,name)
                XCTAssertEqual(button.contentFont.pointSize,12,name)
                XCTAssertEqual(rect.height,button.paddedContentSize.height,accuracy:0.5,name)
                // The bottom separator occupies one point in the unflipped banner.
                let content = banner.bounds.divided(atDistance:1,from:.minYEdge).remainder
                XCTAssertEqual(rect.midY,content.midY,accuracy:0.5,name)
                let center=button.convert(NSPoint(x:button.bounds.midX,y:button.bounds.midY),to:banner.superview)
                XCTAssertTrue(banner.hitTest(center)?.isDescendant(of:button) == true,name)
            }
            try ThemeCapture.snapshot(banner,name:"recovery-"+locale+"-"+name)
        }
        let action=recover ? "session-recover" : "session-recovery-ignore"
        try XCTUnwrap(buttons.first { $0.accessibilityIdentifier()==action }).performClick(nil)
        XCTAssertNil(banner.superview)
        XCTAssertEqual(recovery.pendingTabCount,0)
        XCTAssertEqual(app.mainWindows.flatMap(\.tabs).filter { $0.id==state.windows[0].tabs[0].id }.count,recover ? 1 : 0)
    }
    func testDirtyLaunchShowsBannerWithoutStartingSessionsAndKeepsNewWorkOnRecovery() throws {
        let saved = layout(),recovery = try start(saved)
        XCTAssertEqual(app.win.tabs.count,2); XCTAssertEqual(recovery.pendingTabCount,1)
        XCTAssertNil(app.win.attachedSheet)
        let banner = try XCTUnwrap(descendants(app.win.contentView!).first { $0.accessibilityIdentifier() == "session-recovery-banner" })
        XCTAssertLessThanOrEqual(app.win.content.frame.maxY,banner.frame.minY)
        app.win.newLocalTab()
        let newID = app.win.tabs.last!.id
        recovery.recover()
        XCTAssertEqual(recovery.pendingTabCount,0)
        XCTAssertTrue(app.mainWindows.flatMap(\.tabs).contains { $0.id == newID })
        let restored = try XCTUnwrap(app.mainWindows.flatMap(\.tabs).first { $0.id == saved.windows[0].tabs[0].id } as? WsTab)
        XCTAssertTrue(restored.ws.focusedLeaf!.restorationPending)
        XCTAssertTrue(restored.allSessions.isEmpty)
        recovery.recover()
        XCTAssertEqual(app.mainWindows.flatMap(\.tabs).filter { $0.id == restored.id }.count,1)
    }
    func testUndecidedCrashLayoutSurvivesNewWorkAndCleanQuit() throws {
        let saved = layout(),recovery = try start(saved)
        app.win.newLocalTab()
        XCTAssertTrue(recovery.finish(restoreOnLaunch:false))
        let disk = try XCTUnwrap(recovery.store.read())
        XCTAssertTrue(disk.cleanExit); XCTAssertFalse(disk.restoreOnLaunch)
        XCTAssertEqual(disk.pendingRecoveryWindows,saved.windows)
        XCTAssertEqual(disk.windows.first?.tabs.count,1)
        let nextApp = App(); nextApp.win = MainWindow(startServices:false)
        defer { nextApp.mainWindows.forEach { $0.close() } }
        let next = SessionRecoveryCoordinator(app:nextApp,directory:directory)
        try next.start()
        XCTAssertEqual(next.pendingTabCount,1); XCTAssertEqual(nextApp.win.tabs.count,2)
        next.ignore(); XCTAssertTrue(next.finish(restoreOnLaunch:false))
        XCTAssertNil(try next.store.read()?.pendingRecoveryWindows)
    }
    func testQuitBeforeQueuedFullScreenRestorePreservesBothWindows() throws {
        var saved = layout(clean:true)
        saved.windows.append(layout(clean:true).windows[0])
        for i in saved.windows.indices { saved.windows[i].fullScreen = true }
        let recovery = try start(saved)
        // Finish synchronously, before AppKit starts the first Space transition.
        XCTAssertTrue(recovery.finish(restoreOnLaunch:true))
        let restored = try XCTUnwrap(recovery.store.read())
        XCTAssertEqual(Set(restored.windows.filter { $0.fullScreen == true }.map(\.id)),
                       Set(saved.windows.map(\.id)))
    }

    func testCleanRestoreOnlyStartsVisibleLocalAndPreservesGeometry() throws {
        var saved = layout(clean:true)
        var background = saved.windows[0].tabs[0]; background.id = UUID()
        background.panes[0].id = UUID(); background.split = .init(paneID:background.panes[0].id)
        saved.windows[0].tabs.append(background)
        let recovery = try start(saved)
        XCTAssertEqual(recovery.pendingTabCount,0)
        XCTAssertEqual(app.win.sessionLayoutID,saved.windows[0].id)
        XCTAssertEqual(app.win.frame.width,1000,accuracy:1)
        let selected = try XCTUnwrap(app.win.tabs[app.win.selTab] as? WsTab)
        XCTAssertEqual(selected.id,saved.windows[0].tabs[0].id)
        XCTAssertTrue(selected.ws.focusedLeaf?.session?.alive == true)
        let other = try XCTUnwrap(app.win.tabs.last as? WsTab)
        XCTAssertTrue(other.ws.focusedLeaf!.restorationPending); XCTAssertTrue(other.allSessions.isEmpty)
        app.win.select(app.win.tabs.count-1)
        XCTAssertTrue(other.ws.focusedLeaf?.session?.alive == true)
    }
    func testMixedScaleReopenTargetsOriginalWindowAndPersistsQuitLayout() throws {
        guard let first = NSScreen.screens.first,
              let second = NSScreen.screens.first(where: { $0.backingScaleFactor != first.backingScaleFactor })
        else { throw XCTSkip("Requires displays with different backing scales") }
        var saved = layout(clean:true)
        saved.windows.append(layout(clean:true).windows[0])
        for (index, screen) in [first,second].enumerated() {
            saved.windows[index].tabs.append(layout().windows[0].tabs[0])
            saved.windows[index].x = screen.visibleFrame.midX - 500
            saved.windows[index].y = screen.visibleFrame.midY - 350
        }
        let recovery = try start(saved)
        let windows = try saved.windows.map { record in
            try XCTUnwrap(app.mainWindows.first { $0.sessionLayoutID == record.id })
        }
        for (index, screen) in [first,second].enumerated() {
            let target = windows[index]
            XCTAssertEqual(target.screen, screen)
            XCTAssertEqual(target.backingScaleFactor, screen.backingScaleFactor)
            let tab = target.tabs[target.selTab]
            let old = try XCTUnwrap(tab.session)
            target.closeTabNow(target.selTab)
            XCTAssertNil(old.sess)
            XCTAssertTrue(windows[1-index].reopenClosedTab())
            XCTAssertEqual(target.tabs[target.selTab].id, tab.id)
            XCTAssertTrue(target.tabs[target.selTab].session?.alive == true)
            XCTAssertEqual(target.screen, screen)
        }
        app.acceptQuit(restore:true,remember:true)
        XCTAssertTrue(recovery.finish(restoreOnLaunch:app.restoreAtQuit))
        let result = try XCTUnwrap(recovery.store.read())
        XCTAssertTrue(result.cleanExit && result.restoreOnLaunch)
        XCTAssertEqual(result.windows.count,2)
        for original in saved.windows {
            let record = try XCTUnwrap(result.windows.first { $0.id == original.id })
            XCTAssertEqual(record.x,original.x,accuracy:1)
            XCTAssertEqual(record.y,original.y,accuracy:1)
            XCTAssertEqual(record.selectedTabID,original.selectedTabID)
        }
    }
    func testReopenFallsBackToCallerWhenSecondaryWindowClosed() throws {
        var saved = layout(clean:true)
        saved.windows.append(layout(clean:true).windows[0])
        try start(saved)
        let secondary = try XCTUnwrap(app.mainWindows.first { $0 !== app.win })
        app.win.orderFront(nil)
        secondary.makeKeyAndOrderFront(nil)
        let id = secondary.tabs[secondary.selTab].id
        secondary.closeTabNow(secondary.selTab)
        XCTAssertEqual(app.mainWindows.count,1)
        XCTAssertTrue(app.win.reopenClosedTab())
        XCTAssertEqual(app.win.tabs[app.win.selTab].id,id)
        XCTAssertTrue(app.win.tabs[app.win.selTab].session?.alive == true)
    }
    func testCleanPolicySuppressesNormalRestoreButNeverSuppressesCrashBanner() throws {
        Vault.shared.setSetting("session_exit_policy","clean")
        let recovery = try start(layout(clean:true))
        XCTAssertEqual(app.win.tabs.count,2); XCTAssertEqual(recovery.pendingTabCount,0)
        XCTAssertFalse(app.restoreAtQuit)
        recovery.finish(restoreOnLaunch:false)
        let next = try start(layout(clean:false))
        XCTAssertEqual(next.pendingTabCount,1); XCTAssertEqual(app.win.tabs.count,2)
    }
    func testMissingHostStaysPendingInsteadOfDroppingTheSavedTab() throws {
        var saved = layout()
        saved.windows[0].tabs[0].kind = .ssh
        saved.windows[0].tabs[0].panes[0].kind = .ssh
        saved.windows[0].tabs[0].panes[0].hostID = UUID().uuidString
        let recovery = try start(saved); recovery.recover()
        XCTAssertEqual(recovery.pendingTabCount,1); XCTAssertEqual(app.win.tabs.count,2)
        XCTAssertTrue(recovery.finish(restoreOnLaunch:true))
        XCTAssertEqual(try recovery.store.read()?.pendingRecoveryWindows?.first?.tabs,saved.windows[0].tabs)
    }
    func testCheckpointDebouncesAndPersistsLatestTitleAndSftpLocation() throws {
        let recovery = try start(SessionLayout(cleanExit:true))
        app.win.newLocalTab(); let tab = app.win.tabs.last!
        _ = tab.rename("Latest name")
        let location = SessionLayout.FileLocation(hostID:UUID().uuidString,path:"/srv/files")
        app.win.sftpTab.sftp.panes[1].restoreLocation(location)
        recovery.schedule()
        XCTAssertEqual(try recovery.store.read()?.windows.count,0)
        let persisted = expectation(description:"debounced layout")
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { persisted.fulfill() }
        wait(for:[persisted],timeout:3)
        let disk = try XCTUnwrap(recovery.store.read())
        XCTAssertFalse(disk.cleanExit)
        XCTAssertEqual(disk.windows[0].tabs[0].customTitle,"Latest name")
        XCTAssertEqual(disk.windows[0].sftpRight,location)
        XCTAssertNil(app.win.sftpTab.sftp.panes[1].sess)
        XCTAssertEqual(app.win.sftpTab.sftp.panes[1].layoutLocation,location)
    }
    func testDockReopenRestoresHiddenSessionDespiteVisibleAuxiliaryWindow() {
        let original = app.win!
        original.orderOut(nil)
        XCTAssertTrue(app.applicationShouldHandleReopen(NSApp,hasVisibleWindows:true))
        XCTAssertTrue(original.isVisible)
        XCTAssertTrue(app.win === original)
    }
    func testDockReopenKeepsVisibleSecondarySession() {
        let secondary = app.newSessionWindow()
        app.win.orderOut(nil)
        XCTAssertTrue(app.applicationShouldHandleReopen(NSApp,hasVisibleWindows:true))
        XCTAssertFalse(app.win.isVisible)
        XCTAssertTrue(secondary.isVisible)
    }
    func testIdleWindowClosesWithoutQuittingAndDockReopenCreatesFreshWindow() throws {
        let old = app.win!
        XCTAssertTrue(old.windowShouldClose(old))
        XCTAssertFalse(app.applicationShouldTerminateAfterLastWindowClosed(NSApp))
        XCTAssertEqual(app.applicationShouldTerminate(NSApp),.terminateNow)
        old.close()
        XCTAssertTrue(app.mainWindows.isEmpty)
        XCTAssertTrue(app.applicationShouldHandleReopen(NSApp,hasVisibleWindows:false))
        XCTAssertFalse(app.win === old); XCTAssertEqual(app.win.tabs.count,2)
        XCTAssertEqual(app.mainWindows.count,1)
    }
    func testDesktopPreferenceAndPresentationEditsCheckpointWithoutTabOrWindowChanges() throws {
        let recovery = try start(SessionLayout(cleanExit:true))
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        hb_obj_set_str(object,"proto","rdp"); hb_obj_set_str(object,"address","127.0.0.1"); hb_obj_set_int(object,"port",1)
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        let id = hb_obj_id(object).str; defer { Vault.shared.delete(id) }
        let tab = DesktopTab(hostId:id,title:"Checkpoint desktop")
        app.win.tabs.append(tab); app.win.strip.tabs = app.win.tabs; app.win.select(app.win.tabs.count-1)
        func checkpoint() throws -> SessionLayout.RemoteDisplay {
            let written = expectation(description:"metadata checkpoint")
            DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { written.fulfill() }
            wait(for:[written],timeout:3)
            return try XCTUnwrap(recovery.store.read()?.windows.first?.tabs.first?.remote)
        }
        XCTAssertEqual(try checkpoint().audio,true)
        var settings = tab.remoteSettings; settings.audio = false; settings.clipboard = .none; settings.toolbarPinned = false
        XCTAssertTrue(tab.applyRemoteSettings(settings)); tab.performRemoteCommand("readonly"); tab.performRemoteCommand("fit"); tab.performRemoteCommand("pass")
        tab.moveToPopout(present:false)
        let changed = try checkpoint()
        XCTAssertFalse(changed.audio); XCTAssertEqual(changed.clipboard,"none"); XCTAssertFalse(changed.toolbarPinned)
        XCTAssertEqual(changed.viewOnly,true); XCTAssertEqual(changed.originalSize,true); XCTAssertTrue(changed.passthrough)
        XCTAssertEqual(changed.mode,.fullscreen)
        tab.restoreFromPopout(activate:false)
        XCTAssertEqual(try checkpoint().mode,.embedded)
    }
    func testQuitChoiceChangesPreferencesOnlyWhenAccepted() throws {
        Vault.shared.setSettingsBool("session_restore_choice",false)
        let (_,restore,remember) = app.makeQuitAlert()
        XCTAssertEqual(restore.state,.off); XCTAssertEqual(remember.state,.off)
        restore.state = .on; remember.state = .on
        XCTAssertEqual(app.exitPolicy,"ask")
        XCTAssertFalse(Vault.shared.settingsBool("session_restore_choice",true))
        app.acceptQuit(restore:true,remember:true)
        XCTAssertEqual(app.exitPolicy,"restore"); XCTAssertTrue(app.restoreAtQuit)
        app.acceptQuit(restore:false,remember:true)
        XCTAssertEqual(app.exitPolicy,"clean"); XCTAssertFalse(app.restoreAtQuit)
    }
}
