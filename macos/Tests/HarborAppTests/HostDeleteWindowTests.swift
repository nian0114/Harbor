import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class HostDeleteWindowTests: AppControllerTestCase {
    private var previous: NSApplicationDelegate?
    private var app: App!
    private var cleanupHosts: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        previous = NSApp.delegate
        app = App()
        app.win = MainWindow(startServices: false)
        NSApp.delegate = app
        app.win.alphaValue = 0
        app.win.setContentSize(NSSize(width: 1400, height: 900))
        app.win.orderBack(nil)
        app.win.select(0)
        app.win.vaultTab.showSection(0)
    }

    override func tearDownWithError() throws {
        app.mainWindows.forEach { window in
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            OperationFeedback.dismissAll(in: window)
            window.tabs.forEach { $0.kill() }
            window.close()
        }
        if let vault = Vault.shared.vault {
            cleanupHosts.forEach { _ = hb_vault_delete(vault, $0) }
        }
        cleanupHosts.removeAll()
        app = nil
        NSApp.delegate = previous
        try super.tearDownWithError()
    }

    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)); CATransaction.flush()
    }
    private func wait(_ condition: () -> Bool, timeout: TimeInterval = 4) {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition(), Date() < deadline { spin(0.01) }
    }

    func testDeleteConfirmClosesAssociatedTabInAnotherWindow() throws {
        let prefix = "Lifecycle-X-" + UUID().uuidString.prefix(6)
        let store = HostStore()
        var host = HostRec(id: "")
        host.name = prefix + "B"; host.address = "127.0.0.1"; host.proto = "ssh"
        host.port = 22; host.user = "fixture"
        let object = try XCTUnwrap(store.apply(host))
        let target = String(cString: hb_obj_id(object))
        cleanupHosts.append(target)

        let window = app.win!
        let root = try XCTUnwrap(window.contentView)
        root.layoutSubtreeIfNeeded()
        let hosts = try XCTUnwrap(all(root).compactMap { $0 as? HostsPage }.first)
        hosts.devSearch(prefix); spin(0.1)
        let other = app.newSessionWindow()
        other.alphaValue = 0
        other.orderBack(nil)
        let leaf = SSHTab(hostId: target, quickTarget: nil, window: other, title: "Lifecycle tab")
        let tab = WsTab(leaf: leaf)
        other.tabs.append(tab)
        other.strip.tabs = other.tabs
        XCTAssertTrue(other.tabs.contains { $0 === tab })

        XCTAssertTrue(hosts.devDelete(id: target))
        wait { window.attachedSheet != nil }
        let sheet = try XCTUnwrap(window.attachedSheet)
        let delete = try XCTUnwrap(all(try XCTUnwrap(sheet.contentView)).compactMap { $0 as? NSButton }
            .first { $0.title == L("删除") })
        delete.performClick(nil)
        wait { window.attachedSheet == nil }
        wait { !hosts.previewHostIDs.contains(target) }
        XCTAssertFalse(other.tabs.contains { $0.referencedHostIDs.contains(target) },
                       "Deleting a host must close every open tab that references it, including other windows")
    }
}
