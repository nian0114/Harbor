import AppKit
import CHarbor
import HarborKit
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class SleepPolicySSHIntegrationTests: AppControllerTestCase {
    private var previous: NSApplicationDelegate?
    private var app: App!
    private var fixture: UnsafeMutableRawPointer?
    private var ids: [String] = []
    private var hostID = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        previous = NSApp.delegate
        app = App()
        app.win = MainWindow(startServices: false)
        NSApp.delegate = app
        app.win.makeKeyAndOrderFront(nil)
        var status: Int32 = 0
        fixture = hb_test_sshd_start(&status)
        guard let fixture else { throw XCTSkip("Isolated sshd unavailable: \(status)") }
        var options = hb_ssh_opts()
        hb_test_sshd_options(fixture, &options)
        let key = try XCTUnwrap(hb_obj_new("key"))
        let host = try XCTUnwrap(hb_obj_new("host"))
        defer { hb_obj_free(key); hb_obj_free(host) }
        hb_obj_set_str(key, "name", "Sleep policy fixture key")
        hb_obj_set_str(key, "kind", "ed25519")
        XCTAssertEqual(hb_vault_create_key(Vault.shared.vault, key, options.target.privkey, nil), HB_OK)
        let keyID = hb_obj_id(key).str
        ids.append(keyID)
        hb_obj_set_str(host, "name", "Sleep policy SSH fixture")
        hb_obj_set_str(host, "proto", "ssh")
        hb_obj_set_str(host, "auth", "key")
        hb_obj_set_str(host, "address", options.target.host)
        hb_obj_set_str(host, "user", options.target.user)
        hb_obj_set_int(host, "port", Int64(options.target.port))
        hb_obj_set_str(host, "key_id", keyID)
        hb_obj_set_str(host, "session_mode", "ssh")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, host), HB_OK)
        hostID = hb_obj_id(host).str
        ids.append(hostID)
        let known = try XCTUnwrap(hb_obj_new("known"))
        defer { hb_obj_free(known) }
        hb_obj_set_str(known, "line", options.known_lines?[0])
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, known), HB_OK)
        ids.append(hb_obj_id(known).str)
    }

    override func tearDownWithError() throws {
        Vault.shared.setSettingsBool("keep_connected", false)
        SleepPolicy.shared.refreshAssertion()
        if let app {
            for window in app.mainWindows {
                window.tabs.forEach { $0.kill() }
                window.tabs.removeAll()
                window.close()
            }
            app.recovery?.ignore()
            _ = app.recovery?.finish(restoreOnLaunch: false)
            app.recovery = nil
        }
        SleepPolicy.shared.devWake()
        ids.forEach { Vault.shared.delete($0) }
        if let fixture { hb_test_sshd_stop(fixture) }
        app = nil
        NSApp.delegate = previous
        try super.tearDownWithError()
    }

    private func pump() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        app.win.contentView?.layoutSubtreeIfNeeded()
    }

    private func wait(_ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 15)
        while !condition(), Date() < deadline { pump() }
        XCTAssertTrue(condition())
    }

    private func sshLeaf() -> SSHTab? {
        app.win.tabs.compactMap { ($0 as? WsTab)?.ws.leavesList }.flatMap { $0 }
            .compactMap { $0 as? SSHTab }.first
    }

    func testSSHSleepDisconnectsAndWakeReconnectsRealIsolatedServer() throws {
        app.win.openSSH(hostId: hostID, quickTarget: nil, title: "Sleep SSH fixture")
        let leaf = try XCTUnwrap(sshLeaf())
        wait { leaf.onboarding == nil && leaf.session?.alive == true }
        let before = try XCTUnwrap(leaf.session)
        let firstIdentity = before.inputIdentity

        SleepPolicy.shared.devSleep()
        XCTAssertEqual(leaf.onlineCount, 0)
        XCTAssertFalse(before.alive)

        SleepPolicy.shared.devWake()
        wait { leaf.session != nil && leaf.session !== before && leaf.session?.alive == true }
        let after = try XCTUnwrap(leaf.session)
        XCTAssertNotEqual(after.inputIdentity, firstIdentity)
        XCTAssertTrue(after.alive)
    }

    func testUserDisconnectedSSHStaysDisconnectedAcrossSleepAndWake() throws {
        app.win.openSSH(hostId: hostID, quickTarget: nil, title: "Sleep SSH fixture")
        let leaf = try XCTUnwrap(sshLeaf())
        wait { leaf.onboarding == nil && leaf.session?.alive == true }
        let before = try XCTUnwrap(leaf.session)
        leaf.disconnect()
        XCTAssertFalse(before.alive)
        pump()
        SleepPolicy.shared.devSleep()
        SleepPolicy.shared.devWake()
        pump()
        XCTAssertFalse(before.alive)
        XCTAssertTrue(leaf.session == nil || leaf.session === before)
        XCTAssertEqual(leaf.onlineCount, 0)
    }
}
