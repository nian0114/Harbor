import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class SleepPolicyTests: AppControllerTestCase {
    private final class Tab: TermTab {
        var online: Bool
        var reconnectable: Bool
        var disconnects = 0
        var restarts = 0
        init(title: String, online: Bool = true, reconnectable: Bool = true) {
            self.online = online
            self.reconnectable = reconnectable
            super.init(title: title, view: NSView())
        }
        override var onlineCount: Int { online ? 1 : 0 }
        override var wakeReconnectable: Bool { reconnectable }
        override func disconnect() { disconnects += 1; online = false }
        override func restart() { restarts += 1; online = true }
    }

    private func withApp(_ body: (App) -> Void) {
        let previous = NSApp.delegate
        let app = App()
        app.win = MainWindow(startServices: false)
        NSApp.delegate = app
        defer {
            Vault.shared.setSettingsBool("keep_connected", false)
            SleepPolicy.shared.refreshAssertion()
            SleepPolicy.shared.devWake()
            app.win.close()
            NSApp.delegate = previous
        }
        body(app)
    }

    private func systemAssertionPresent() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g", "assertions"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try? p.run()
        p.waitUntilExit()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return text.contains("pid \(getpid())(") && text.contains("named: \"Harbor\"")
    }

    private func pump(_ seconds: TimeInterval = 0.2) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(condition())
    }

    func testDefaultSleepDisconnectsAndWakeReconnectsOnlyOnlineReconnectables() {
        withApp { app in
            let mainOnline = Tab(title: "main online")
            let mainOffline = Tab(title: "main offline", online: false)
            let mainNonReconnectable = Tab(title: "main non reconnectable", reconnectable: false)
            app.win.tabs.append(contentsOf: [mainOnline, mainOffline, mainNonReconnectable])

            let wsOnline = Tab(title: "ws online")
            let wsOffline = Tab(title: "ws offline", online: false)
            let wsNonReconnectable = Tab(title: "ws non reconnectable", reconnectable: false)
            let workspace = WsTab(leaves: [wsOnline, wsOffline, wsNonReconnectable])
            let auxiliary = app.newSessionWindow()
            defer { auxiliary.close() }
            auxiliary.appendTransferredTab(workspace)

            SleepPolicy.shared.devSleep()
            XCTAssertEqual(mainOnline.disconnects, 1)
            XCTAssertEqual(mainOffline.disconnects, 0)
            XCTAssertEqual(mainNonReconnectable.disconnects, 1)
            XCTAssertEqual(wsOnline.disconnects, 1)
            XCTAssertEqual(wsNonReconnectable.disconnects, 1)
            XCTAssertFalse(mainOnline.online)
            XCTAssertFalse(wsOnline.online)

            SleepPolicy.shared.devWake()
            XCTAssertEqual(mainOnline.restarts, 1)
            XCTAssertEqual(mainOffline.restarts, 0)
            XCTAssertEqual(mainNonReconnectable.restarts, 0)
            XCTAssertEqual(wsOnline.restarts, 1)
            XCTAssertEqual(wsOffline.restarts, 0)
            XCTAssertEqual(wsNonReconnectable.restarts, 0)
            XCTAssertTrue(mainOnline.online)
            XCTAssertTrue(wsOnline.online)
        }
    }

    func testRepeatedSleepAndWakeCallbacksAndUserDisconnectBeforeSleep() {
        withApp { app in
            let online = Tab(title: "online")
            let userDisconnected = Tab(title: "user disconnected")
            userDisconnected.disconnect()
            XCTAssertEqual(userDisconnected.disconnects, 1)
            app.win.tabs.append(contentsOf: [online, userDisconnected])

            SleepPolicy.shared.devSleep()
            SleepPolicy.shared.devSleep()
            XCTAssertEqual(online.disconnects, 1)
            SleepPolicy.shared.devWake()
            SleepPolicy.shared.devWake()
            XCTAssertEqual(online.restarts, 1)
            XCTAssertEqual(userDisconnected.disconnects, 1)
            XCTAssertEqual(userDisconnected.restarts, 0)
        }
    }

    func testSystemSleepNotificationsDriveLifecycle() {
        SleepPolicy.shared.install()
        withApp { app in
            let tab = Tab(title: "notification")
            app.win.tabs.append(tab)
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            pump()
            XCTAssertEqual(tab.disconnects, 1)
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            pump()
            XCTAssertEqual(tab.restarts, 1)
        }
    }

    func testKeepConnectedAssertionAcquireDisableAndSessionLoss() {
        withApp { app in
            let tab = Tab(title: "assert", online: false)
            app.win.tabs.append(tab)

            Vault.shared.setSettingsBool("keep_connected", false)
            SleepPolicy.shared.refreshAssertion()
            XCTAssertFalse(SleepPolicy.shared.devAssertionHeld)
            XCTAssertFalse(systemAssertionPresent())

            Vault.shared.setSettingsBool("keep_connected", true)
            SleepPolicy.shared.refreshAssertion()
            XCTAssertFalse(SleepPolicy.shared.devAssertionHeld)
            XCTAssertFalse(systemAssertionPresent())

            tab.online = true
            SleepPolicy.shared.refreshAssertion()
            XCTAssertTrue(SleepPolicy.shared.devAssertionHeld)
            XCTAssertTrue(systemAssertionPresent())
            SleepPolicy.shared.refreshAssertion()
            XCTAssertTrue(SleepPolicy.shared.devAssertionHeld)
            XCTAssertTrue(systemAssertionPresent())

            Vault.shared.setSettingsBool("keep_connected", false)
            SleepPolicy.shared.refreshAssertion()
            XCTAssertFalse(SleepPolicy.shared.devAssertionHeld)
            XCTAssertFalse(systemAssertionPresent())

            Vault.shared.setSettingsBool("keep_connected", true)
            SleepPolicy.shared.refreshAssertion()
            XCTAssertTrue(SleepPolicy.shared.devAssertionHeld)
            XCTAssertTrue(systemAssertionPresent())

            tab.disconnect()
            SleepPolicy.shared.refreshAssertion()
            XCTAssertFalse(SleepPolicy.shared.devAssertionHeld)
            XCTAssertFalse(systemAssertionPresent())
        }
    }

    func testForcedSleepDisconnectsEvenWhileKeepConnectedAssertionHeld() {
        withApp { app in
            let tab = Tab(title: "forced")
            app.win.tabs.append(tab)
            Vault.shared.setSettingsBool("keep_connected", true)
            SleepPolicy.shared.refreshAssertion()
            XCTAssertTrue(SleepPolicy.shared.devAssertionHeld)

            SleepPolicy.shared.devSleep()
            XCTAssertEqual(tab.disconnects, 1)
            XCTAssertFalse(tab.online)
            SleepPolicy.shared.devWake()
            XCTAssertEqual(tab.restarts, 1)
            XCTAssertTrue(tab.online)
            SleepPolicy.shared.refreshAssertion()
            XCTAssertTrue(SleepPolicy.shared.devAssertionHeld)
        }
    }

    func testLocalTerminalSleepWakeClearsStaleInputModes() {
        withApp { app in
            let leaf = TermTab.local(rows: 24, cols: 80)
            let workspace = WsTab(leaf: leaf)
            app.win.appendTransferredTab(workspace)
            leaf.startSession()
            waitUntil { leaf.session?.alive == true }
            let old = leaf.session!
            let vt = old.vt!
            let setup = "\u{1b}[?1049h\u{1b}[?1003h\u{1b}[?1006h\u{1b}[?1h\u{1b}=\u{1b}[?2004hTUI"
            setup.withCString { hb_vt_feed(vt, $0, setup.utf8.count) }
            XCTAssertTrue(hb_vt_altscreen(vt))
            XCTAssertEqual(hb_vt_mouse_mode(vt), 3)
            XCTAssertTrue(hb_vt_bracketed_paste(vt))
            XCTAssertTrue(hb_vt_app_cursor(vt))
            XCTAssertTrue(hb_vt_app_keypad(vt))

            SleepPolicy.shared.devSleep()
            XCTAssertEqual(leaf.onlineCount, 0)
            waitUntil { old.exited }

            SleepPolicy.shared.devWake()
            waitUntil { leaf.session !== old && leaf.session?.alive == true }
            let newVt = leaf.session?.vt
            XCTAssertEqual(newVt, vt)
            XCTAssertFalse(hb_vt_altscreen(vt))
            XCTAssertEqual(hb_vt_mouse_mode(vt), 0)
            XCTAssertFalse(hb_vt_bracketed_paste(vt))
            XCTAssertFalse(hb_vt_app_cursor(vt))
            XCTAssertFalse(hb_vt_app_keypad(vt))
            leaf.kill()
        }
    }

    func testTerminationHandlerReleasesAssertion() {
        withApp { app in
            let tab = Tab(title: "terminate")
            app.win.tabs.append(tab)
            Vault.shared.setSettingsBool("keep_connected", true)
            SleepPolicy.shared.refreshAssertion()
            XCTAssertTrue(SleepPolicy.shared.devAssertionHeld)
            XCTAssertTrue(systemAssertionPresent())

            app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
            XCTAssertFalse(SleepPolicy.shared.devAssertionHeld)
            XCTAssertFalse(systemAssertionPresent())
        }
    }
}
