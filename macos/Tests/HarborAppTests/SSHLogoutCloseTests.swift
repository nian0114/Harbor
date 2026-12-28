import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SSHLogoutCloseTests: AppControllerTestCase {
    private func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
    private func leaf(_ window: MainWindow) -> SSHTab {
        SSHTab(hostId: nil, quickTarget: nil, window: window, title: "Logout fixture")
    }
    private func install(_ tabs: [TermTab], in window: MainWindow) {
        window.tabs.append(contentsOf: tabs); window.strip.tabs = window.tabs
    }
    private func withSetting(_ enabled: Bool, body: () throws -> Void) rethrows {
        let previous = Vault.shared.settingsBool("ssh_close_on_exit", true)
        Vault.shared.setSettingsBool("ssh_close_on_exit", enabled)
        defer { Vault.shared.setSettingsBool("ssh_close_on_exit", previous) }
        try body()
    }
    func testNormalShellExitClosesOnlyItsStableTabForZeroAndNonzeroStatuses() {
        withSetting(true) {
            for code in [0, 1] {
                let window = MainWindow(); window.isReleasedWhenClosed = false
                defer { window.close() }
                let ssh = leaf(window), next = TermTab.local(rows: 24, cols: 80)
                install([ssh, next], in: window); window.select(window.tabs.count - 2)
                ssh.connConnected(ssh.conn)
                ssh.connExited(ssh.conn, code: code, reason: "SSH channel EOF")
                ssh.connExited(ssh.conn, code: code, reason: "duplicate")
                XCTAssertTrue(window.tabs.contains { $0 === ssh }, "Removal must wait for the current native event drain")
                settle()
                XCTAssertFalse(window.tabs.contains { $0 === ssh })
                XCTAssertTrue(window.tabs[window.selTab] === next)
                XCTAssertNil(window.attachedSheet)
            }
        }
    }
    func testDisabledSettingAndDisconnectOrPreconnectionExitKeepTheTab() {
        for (enabled, connected, code) in [(false, true, 0), (true, true, -1), (true, false, 0)] {
            withSetting(enabled) {
                let window = MainWindow(); window.isReleasedWhenClosed = false
                defer { window.close() }
                let ssh = leaf(window); install([ssh], in: window); window.select(window.tabs.count - 1)
                if connected { ssh.connConnected(ssh.conn) }
                ssh.connExited(ssh.conn, code: code, reason: "fixture")
                settle()
                XCTAssertTrue(window.tabs.contains { $0 === ssh })
                XCTAssertEqual(ssh.terminalExitCode, Int32(code))
            }
        }
    }
    func testBackgroundLogoutDoesNotStealTheActiveTabOrKeyboardFocus() {
        withSetting(true) {
            let window = MainWindow(); window.isReleasedWhenClosed = false
            defer { window.close() }
            let ssh = leaf(window), active = TermTab.local(rows: 24, cols: 80)
            install([ssh, active], in: window); window.select(window.tabs.count - 1)
            ssh.connConnected(ssh.conn)
            let responder = window.firstResponder
            ssh.connExited(ssh.conn, code: 0, reason: "SSH channel EOF"); settle()
            XCTAssertFalse(window.tabs.contains { $0 === ssh })
            XCTAssertTrue(window.tabs[window.selTab] === active)
            XCTAssertTrue(window.firstResponder === responder)
        }
    }
    func testWorkspaceLogoutRemovesOnlyTheExitedPaneAndPreservesOtherFocus() throws {
        try withSetting(true) {
            let window = MainWindow(); window.isReleasedWhenClosed = false
            defer { window.close() }
            let ssh = leaf(window), other = TermTab.local(rows: 24, cols: 80), focused = TermTab.local(rows: 24, cols: 80)
            let tab = WsTab(leaves: [ssh, other, focused], balanced: true)
            install([tab], in: window); window.select(window.tabs.count - 1)
            ssh.connConnected(ssh.conn)
            tab.ws.focus(try XCTUnwrap(tab.ws.leafById(focused.wsLeafId)), grab: true)
            let responder = window.firstResponder
            ssh.connExited(ssh.conn, code: 0, reason: "SSH channel EOF")
            let deadline = Date(timeIntervalSinceNow:2)
            while tab.ws.pages[ssh.wsLeafId] != nil && Date() < deadline { settle() }
            XCTAssertTrue(window.tabs.contains { $0 === tab })
            XCTAssertEqual(tab.ws.paneCount, 2)
            XCTAssertNil(tab.ws.pages[ssh.wsLeafId])
            XCTAssertTrue(tab.ws.focusedLeaf === focused)
            XCTAssertTrue(window.firstResponder === responder)
            XCTAssertTrue(tab.ws.pages[other.wsLeafId] === other)
        }
    }
    func testAReconnectedSessionInvalidatesTheQueuedClose() {
        withSetting(true) {
            let window = MainWindow(); window.isReleasedWhenClosed = false
            defer { window.close() }
            let ssh = leaf(window); install([ssh], in: window); window.select(window.tabs.count - 1)
            ssh.connConnected(ssh.conn)
            ssh.connExited(ssh.conn, code: 0, reason: "SSH channel EOF")
            ssh.connConnected(ssh.conn)
            settle()
            XCTAssertTrue(window.tabs.contains { $0 === ssh })
            XCTAssertNil(ssh.terminalExitCode)
        }
    }
    func testAppearanceControlPersistsTheOptOut() throws {
        try withSetting(true) {
            let panel = AppearancePanel()
            func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
            let control = try XCTUnwrap(all(panel).first { $0.accessibilityIdentifier() == "appearance-ssh-close-on-exit" } as? VSwitch)
            XCTAssertTrue(control.isOn)
            control.setOn(false, notify: true)
            XCTAssertFalse(Vault.shared.settingsBool("ssh_close_on_exit", true))
            let reopened = try XCTUnwrap(all(AppearancePanel()).first { $0.accessibilityIdentifier() == "appearance-ssh-close-on-exit" } as? VSwitch)
            XCTAssertFalse(reopened.isOn)
        }
    }
}
