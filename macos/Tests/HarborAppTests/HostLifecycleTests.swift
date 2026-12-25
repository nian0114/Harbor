import AppKit
import CHarbor
import HarborKit
import HarborFrameTestSupport
import SQLite3
import XCTest
@testable import Harbor

final class HostLifecycleTests: AppControllerTestCase {
    private var previous: NSApplicationDelegate?
    private var app: App!
    private var cleanupHosts: [String] = []
    private var cleanupGroups: [String] = []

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
        cleanupGroups.forEach { Vault.shared.delete($0) }
        cleanupGroups.removeAll()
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
    private func page(in window: MainWindow) throws -> HostsPage {
        let root = try XCTUnwrap(window.contentView)
        root.layoutSubtreeIfNeeded()
        return try XCTUnwrap(all(root).compactMap { $0 as? HostsPage }.first)
    }
    private func sql(_ statement: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(Vault.shared.dataDir.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, statement, nil, nil, nil), SQLITE_OK)
    }
    private func makeGroup(_ name: String) throws -> String {
        let object = try XCTUnwrap(hb_obj_new("group")); defer { hb_obj_free(object) }
        hb_obj_set_str(object, "name", name)
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
        let id = String(cString: hb_obj_id(object))
        cleanupGroups.append(id)
        return id
    }
    private func toastText(_ card: SftpToast) -> String {
        all(card).compactMap { $0 as? NSTextField }
            .first { $0.accessibilityIdentifier() == "toast-body" }?.stringValue ?? ""
    }
    private func event(_ type: NSEvent.EventType, _ point: NSPoint, _ window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }
    private func withStandalonePage(_ body: (NSWindow, HostsPage) throws -> Void) throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let page = HostsPage(frame: window.contentView!.bounds)
        window.contentView = page
        window.makeKeyAndOrderFront(nil)
        window.contentView!.layoutSubtreeIfNeeded()
        spin(0.05)
        defer {
            page.cancelHostInteraction(); OperationFeedback.dismissAll(in: window); window.close()
        }
        try body(window, page)
    }
    private func dragPoint(_ index: Int, in page: HostsPage, list: Bool, after: Bool = false) throws -> NSPoint {
        page.layoutSubtreeIfNeeded()
        if list {
            let table = try XCTUnwrap(all(page).compactMap { $0 as? NSTableView }.first)
            let rect = table.rect(ofRow: index)
            return table.convert(NSPoint(x: 80, y: rect.minY + rect.height * (after ? 0.75 : 0.3)), to: nil)
        }
        let grid = try XCTUnwrap(all(page).compactMap { $0 as? NSCollectionView }.first)
        let rect = try XCTUnwrap(grid.collectionViewLayout?.layoutAttributesForItem(at: IndexPath(item: index, section: 0))).frame
        return grid.convert(NSPoint(x: rect.minX + rect.width * (after ? 0.75 : 0.15), y: rect.midY), to: nil)
    }
    private func makeHost(_ name: String, address: String = "127.0.0.1",
                          port: Int = 22, group: String = "", jumps: [String] = []) throws -> String {
        let store = HostStore()
        var host = HostRec(id: "")
        host.name = name; host.address = address; host.proto = "ssh"; host.port = port
        host.user = "fixture"; host.group = group; host.jumps = jumps
        host.tags = ["alpha", "beta"]
        let object = try XCTUnwrap(store.apply(host))
        let id = String(cString: hb_obj_id(object))
        cleanupHosts.append(id)
        return id
    }
    private func manualOrder(_ ids: [String]) {
        let strings = ids.map { strdup($0)! }
        defer { strings.forEach { free($0) } }
        XCTAssertEqual(hb_vault_reorder_hosts(Vault.shared.vault, strings.map { UnsafePointer($0) }, strings.count), HB_OK)
    }
    private func attachTab(referencing id: String, to window: MainWindow) -> WsTab {
        let leaf = SSHTab(hostId: id, quickTarget: nil, window: window, title: "Lifecycle tab")
        let tab = WsTab(leaf: leaf)
        window.tabs.append(tab)
        window.strip.tabs = window.tabs
        return tab
    }
    private func pressAttached(_ title: String, in window: NSWindow) -> Bool {
        guard let root = window.attachedSheet?.contentView,
              let button = all(root).compactMap({ $0 as? NSButton }).first(where: {
                  $0.title == title || $0.accessibilityIdentifier() == title
              }) else { return false }
        button.performClick(nil)
        return true
    }
    private func confirmAlert(_ window: NSWindow, title: String) {
        wait { window.attachedSheet != nil }
        XCTAssertTrue(pressAttached(title, in: window))
        wait { window.attachedSheet == nil }
        spin(0.05)
    }
    private func toast(in window: NSWindow) -> SftpToast? {
        window.contentView.flatMap { all($0).compactMap { $0 as? SftpToast }.first { $0.actionButton != nil } }
    }

    func testDeleteConfirmClosesConnectingTabAndUndoRestoresOrderFieldsAndSecret() throws {
        let prefix = "Lifecycle-" + UUID().uuidString.prefix(6)
        let first = try makeHost(prefix + "A")
        let second = try makeHost(prefix + "B", group: "Staging-" + prefix)
        let third = try makeHost(prefix + "C", jumps: [first])
        cleanupGroups.append("Staging-" + prefix)
        let order = [first, second, third]
        let strings = order.map { strdup($0)! }
        defer { strings.forEach { free($0) } }
        XCTAssertEqual(hb_vault_reorder_hosts(try XCTUnwrap(Vault.shared.vault),
            strings.map { UnsafePointer($0) }, strings.count), HB_OK)
        XCTAssertEqual(hb_vault_set_secret(try XCTUnwrap(Vault.shared.vault), second, "password", "secret fixture"), HB_OK)

        let window = app.win!
        let hosts = try page(in: window)
        hosts.devSearch(prefix)
        spin(0.1)
        XCTAssertEqual(hosts.previewHostIDs, order)

        let kept = attachTab(referencing: first, to: window)
        let removed = attachTab(referencing: second, to: window)
        let leaf = try XCTUnwrap(removed.ws.focusedLeaf as? SSHTab)
        XCTAssertEqual(leaf.sessionListState, .connecting)
        XCTAssertTrue(removed.referencedHostIDs.contains(second))
        XCTAssertTrue(hosts.devDelete(id: second))
        confirmAlert(window, title: L("删除"))

        XCTAssertFalse(hosts.previewHostIDs.contains(second))
        XCTAssertFalse(window.tabs.contains { $0 === removed })
        XCTAssertTrue(window.tabs.contains { $0 === kept })
        var stored: OpaquePointer?
        XCTAssertEqual(hb_vault_get(try XCTUnwrap(Vault.shared.vault), second, &stored), HB_OK)
        if let stored { XCTAssertTrue(hb_obj_tombstone(stored)); hb_obj_free(stored) }

        let card = try XCTUnwrap(toast(in: window))
        XCTAssertEqual(card.actionButton?.titleText, L("撤销"))
        card.actionButton?.performClick(nil)
        spin(0.1)

        XCTAssertEqual(hosts.previewHostIDs, order)
        let restored = try XCTUnwrap(Vault.shared.get(second)); defer { hb_obj_free(restored) }
        XCTAssertFalse(hb_obj_tombstone(restored))
        XCTAssertEqual(hb_obj_get_str(restored, "name").str, prefix + "B")
        XCTAssertEqual(hb_obj_get_str(restored, "group").str, "Staging-" + prefix)
        XCTAssertEqual(hb_obj_get_str(restored, "user").str, "fixture")
        XCTAssertEqual(hb_obj_get_int(restored, "order", -1), 1)
        XCTAssertFalse(window.tabs.contains { $0.referencedHostIDs.contains(second) })
        let secret = try XCTUnwrap(hb_vault_get_secret(Vault.shared.vault, second, "password"))
        defer { hb_secret_free(secret) }
        XCTAssertEqual(String(cString: secret), "secret fixture")
    }

    func testCancelDeleteKeepsHostRecordAndReferencingTab() throws {
        let prefix = "Lifecycle-C-" + UUID().uuidString.prefix(6)
        let target = try makeHost(prefix + "B")
        let window = app.win!
        let hosts = try page(in: window)
        hosts.devSearch(prefix); spin(0.1)
        let tab = attachTab(referencing: target, to: window)
        XCTAssertTrue(hosts.devDelete(id: target))
        confirmAlert(window, title: L("取消"))
        let stored = try XCTUnwrap(Vault.shared.get(target)); defer { hb_obj_free(stored) }
        XCTAssertFalse(hb_obj_tombstone(stored))
        XCTAssertEqual(hosts.previewHostIDs, [target])
        XCTAssertTrue(window.tabs.contains { $0 === tab })
        XCTAssertNil(toast(in: window))
    }

    func testSearchKeepsFocusAndStacksWithChipSortViewAndEmptyClear() throws {
        let prefix = "Lifecycle-S-" + UUID().uuidString.prefix(6)
        let groupOne = "One-" + prefix, groupTwo = "Two-" + prefix
        _ = try makeGroup(groupOne); _ = try makeGroup(groupTwo)
        let z = try makeHost(prefix + "Z", group: groupOne)
        let m = try makeHost(prefix + "M", group: groupTwo)
        let a = try makeHost(prefix + "A", group: groupTwo)
        manualOrder([z, m, a])
        Vault.shared.setSetting("hosts_sort", "name")
        defer { Vault.shared.setSetting("hosts_sort", "name") }
        try withStandalonePage { window, page in
            page.devSearch(prefix)
            let search = try XCTUnwrap(all(page).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hosts-search" })
            XCTAssertTrue(window.makeFirstResponder(search))
            let focus = window.firstResponder
            search.stringValue = prefix
            page.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
            XCTAssertTrue(window.firstResponder === focus)
            XCTAssertEqual(Set(page.previewHostIDs), [z, m, a])

            let chip = try XCTUnwrap(all(page).compactMap { $0 as? HostGroupChip }.first { $0.title == groupTwo })
            chip.performClick(nil)
            XCTAssertEqual(page.previewHostIDs, [a, m], "name sort should reorder the chip-filtered matches")
            XCTAssertEqual(search.stringValue, prefix)
            XCTAssertTrue(window.firstResponder === focus)

            page.devMode(list: true)
            XCTAssertEqual(page.previewHostIDs, [a, m])
            page.devMode(list: false)
            XCTAssertEqual(page.previewHostIDs, [a, m])

            let selector = try XCTUnwrap(all(page).compactMap { $0 as? SortSel }.first)
            selector.onPick?(1)
            XCTAssertEqual(page.hostSortMode, "name")
            XCTAssertEqual(page.previewHostIDs, [a, m])
            XCTAssertEqual(search.stringValue, prefix)

            let allChip = try XCTUnwrap(all(page).compactMap { $0 as? HostGroupChip }.first { $0.title == L("全部") })
            allChip.performClick(nil)
            XCTAssertEqual(page.previewHostIDs, [a, m, z])
            XCTAssertTrue(window.firstResponder === focus)

            search.stringValue = "no-such-host-" + prefix
            page.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
            XCTAssertTrue(page.previewHostIDs.isEmpty)
            let clear = try XCTUnwrap(all(page).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "hosts-empty-clear" })
            XCTAssertFalse(clear.isHiddenOrHasHiddenAncestor)
            clear.performClick(nil)
            XCTAssertEqual(search.stringValue, "")
            XCTAssertEqual(page.previewHostIDs.filter { [a, m, z].contains($0) }, [a, m, z])
        }
    }

    func testDuplicateCreatesIndependentlyEditableCopy() throws {
        let prefix = "Lifecycle-D-" + UUID().uuidString.prefix(6)
        let original = try makeHost(prefix + "Original", port: 2222, group: "CopyGroup")
        let window = app.win!
        let hosts = try page(in: window)
        hosts.devSearch(prefix); spin(0.1)
        XCTAssertTrue(hosts.devSelect(id: original))
        let duplicate = try XCTUnwrap(all(window.contentView!).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "drawer-dup" })
        duplicate.performClick(nil)
        spin(0.1)
        XCTAssertFalse(hosts.isDrawerOpen)
        let records = HostStore(); records.reload()
        let copy = try XCTUnwrap(records.hosts.first { $0.name == String(format: L("%@ (副本)"), prefix + "Original") })
        cleanupHosts.append(copy.id)
        XCTAssertNotEqual(copy.id, original)
        XCTAssertEqual(copy.address, "127.0.0.1"); XCTAssertEqual(copy.port, 2222)
        XCTAssertEqual(copy.user, "fixture"); XCTAssertEqual(copy.group, "CopyGroup")
        XCTAssertEqual(copy.tags, ["alpha", "beta"])

        var edited = copy; edited.name = prefix + "CopyEdited"; edited.address = "127.0.0.2"; edited.group = "Other"
        XCTAssertNotNil(records.apply(edited))
        records.reload()
        let originalAfter = try XCTUnwrap(records.hosts.first { $0.id == original })
        let copyAfter = try XCTUnwrap(records.hosts.first { $0.id == copy.id })
        XCTAssertEqual(originalAfter.name, prefix + "Original"); XCTAssertEqual(originalAfter.address, "127.0.0.1")
        XCTAssertEqual(copyAfter.name, prefix + "CopyEdited"); XCTAssertEqual(copyAfter.address, "127.0.0.2")
        XCTAssertEqual(copyAfter.group, "Other")
    }

    func testReorderWriteFailureRevertsPreviewAndPreservesSortPreference() throws {
        let prefix = "Lifecycle-R-" + UUID().uuidString.prefix(6)
        let c = try makeHost(prefix + "C")
        let a = try makeHost(prefix + "A")
        let b = try makeHost(prefix + "B")
        manualOrder([c, a, b])
        Vault.shared.setSetting("hosts_sort", "name")
        defer { Vault.shared.setSetting("hosts_sort", "name") }
        try withStandalonePage { window, page in
            page.devSearch(prefix); page.layoutSubtreeIfNeeded(); spin(0.05)
            XCTAssertEqual(page.previewHostIDs, [a, b, c])
            sql("CREATE TRIGGER deny_reorder_ui BEFORE UPDATE ON objects WHEN NEW.id='\(a)' BEGIN SELECT RAISE(ABORT,'denied'); END")
            defer { sql("DROP TRIGGER IF EXISTS deny_reorder_ui") }
            page.hostGesture.handle(try event(.leftMouseDown, try dragPoint(0, in: page, list: false), window))
            spin(0.28)
            let target = try dragPoint(2, in: page, list: false, after: true)
            page.hostGesture.handle(try event(.leftMouseDragged, target, window))
            XCTAssertEqual(page.previewHostIDs, [b, c, a])
            page.hostGesture.handle(try event(.leftMouseUp, target, window))
            spin(0.1)
            XCTAssertEqual(page.previewHostIDs, [a, b, c])
            XCTAssertEqual(page.hostSortMode, "name")
            XCTAssertEqual(Vault.shared.setting("hosts_sort"), "name")
            let store = HostStore(); store.reload()
            XCTAssertEqual(store.hosts.filter { [a, b, c].contains($0.id) }.map(\.id), [c, a, b])
            let card = try XCTUnwrap(all(window.contentView!).compactMap { $0 as? SftpToast }.first)
            XCTAssertTrue(toastText(card).contains(L("保存主机顺序失败")))
            XCTAssertNil(card.actionButton)

            sql("DROP TRIGGER deny_reorder_ui")
            page.hostGesture.handle(try event(.leftMouseDown, try dragPoint(0, in: page, list: false), window))
            spin(0.28)
            let retry = try dragPoint(2, in: page, list: false, after: true)
            page.hostGesture.handle(try event(.leftMouseDragged, retry, window))
            XCTAssertEqual(page.previewHostIDs, [b, c, a])
            page.hostGesture.handle(try event(.leftMouseUp, retry, window))
            spin(0.1)
            XCTAssertEqual(page.hostSortMode, "manual")
            let saved = HostStore(); saved.reload()
            XCTAssertEqual(saved.hosts.filter { [a, b, c].contains($0.id) }.map(\.id), [b, c, a])
        }
    }

    func testGroupDropWriteFailureKeepsOriginalGroup() throws {
        let prefix = "Lifecycle-G-" + UUID().uuidString.prefix(6)
        let name = "Drop-" + prefix
        _ = try makeGroup(name)
        let host = try makeHost(prefix + "A")
        try withStandalonePage { window, page in
            page.devSearch(prefix); page.layoutSubtreeIfNeeded(); spin(0.05)
            sql("CREATE TRIGGER deny_group_ui BEFORE UPDATE ON objects WHEN OLD.id='\(host)' BEGIN SELECT RAISE(ABORT,'denied'); END")
            defer { sql("DROP TRIGGER IF EXISTS deny_group_ui") }
            func drop() throws {
                page.hostGesture.handle(try event(.leftMouseDown, try dragPoint(0, in: page, list: false), window))
                spin(0.28)
                XCTAssertTrue(page.hostGesture.dragging)
                let chip = try XCTUnwrap(all(page).compactMap { $0 as? HostGroupChip }.first { $0.title == name })
                let target = chip.convert(NSPoint(x: chip.bounds.midX, y: chip.bounds.midY), to: nil)
                page.hostGesture.handle(try event(.leftMouseDragged, target, window))
                page.hostGesture.handle(try event(.leftMouseUp, target, window))
                spin(0.1)
            }
            try drop()
            let failedHost = try XCTUnwrap(Vault.shared.get(host)); defer { hb_obj_free(failedHost) }
            XCTAssertEqual(hb_obj_get_str(failedHost, "group").str, "")
            XCTAssertEqual(page.previewHostIDs, [host])
            let failed = try XCTUnwrap(all(window.contentView!).compactMap { $0 as? SftpToast }.first)
            XCTAssertTrue(toastText(failed).contains(L("移动主机失败")))
            XCTAssertNil(failed.actionButton)

            sql("DROP TRIGGER deny_group_ui")
            try drop()
            let savedHost = try XCTUnwrap(Vault.shared.get(host)); defer { hb_obj_free(savedHost) }
            XCTAssertEqual(hb_obj_get_str(savedHost, "group").str, name)
            XCTAssertEqual(page.previewHostIDs, [host])
        }
    }

    func testDeleteWriteFailureKeepsHostAndTabAndShowsError() throws {
        let prefix = "Lifecycle-F-" + UUID().uuidString.prefix(6)
        let target = try makeHost(prefix + "B")
        let window = app.win!
        let hosts = try page(in: window)
        hosts.devSearch(prefix); spin(0.1)
        let tab = attachTab(referencing: target, to: window)
        sql("CREATE TRIGGER deny_host_del BEFORE UPDATE ON objects WHEN OLD.id='\(target)' BEGIN SELECT RAISE(ABORT,'denied'); END")
        defer { sql("DROP TRIGGER IF EXISTS deny_host_del") }
        XCTAssertTrue(hosts.devDelete(id: target))
        confirmAlert(window, title: L("删除"))
        var stored: OpaquePointer?
        XCTAssertEqual(hb_vault_get(try XCTUnwrap(Vault.shared.vault), target, &stored), HB_OK)
        if let stored { XCTAssertFalse(hb_obj_tombstone(stored)); hb_obj_free(stored) }
        XCTAssertEqual(hosts.previewHostIDs, [target])
        XCTAssertTrue(window.tabs.contains { $0 === tab })
        let card = try XCTUnwrap(all(window.contentView!).compactMap { $0 as? SftpToast }.first)
        XCTAssertTrue(toastText(card).contains(L("删除失败，数据未更改")))
        XCTAssertNil(card.actionButton)

        sql("DROP TRIGGER deny_host_del")
        OperationFeedback.dismissAll(in: window)
        XCTAssertTrue(hosts.devDelete(id: target))
        confirmAlert(window, title: L("删除"))
        XCTAssertFalse(hosts.previewHostIDs.contains(target))
        XCTAssertFalse(window.tabs.contains { $0 === tab })
    }

    private func presentEditor(_ hosts: HostsPage, id: String, in window: NSWindow) throws -> (NSWindow, HostForm) {
        let host = try XCTUnwrap(hosts.store.hosts.first { $0.id == id })
        hosts.editHost(host)
        wait { NSApp.windows.contains { $0.sheetParent === window } }
        let sheet = try XCTUnwrap(NSApp.windows.first { $0.sheetParent === window })
        let form = try XCTUnwrap(sheet.contentView as? HostForm)
        return (sheet, form)
    }

    func testEditSaveUpdatesCardListAndReopenedDrawerWithToastAndCancelKeepsDraft() throws {
        let prefix = "Lifecycle-E-" + UUID().uuidString.prefix(6)
        let id = try makeHost(prefix + "Old")
        let window = app.win!
        let hosts = try page(in: window)
        hosts.devSearch(prefix); spin(0.1)
        let (sheet, form) = try presentEditor(hosts, id: id, in: window)
        let syncHint = try XCTUnwrap(all(form).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hf-sync-text" })
        XCTAssertTrue(syncHint.stringValue.contains("E2EE"))
        let alias = try XCTUnwrap(all(form).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hf-alias" })
        let address = try XCTUnwrap(all(form).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hf-address" })
        alias.stringValue = prefix + "New"
        address.stringValue = "127.0.0.9"
        let save = try XCTUnwrap(all(form).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "hf-save" })
        save.performClick(nil)
        wait { sheet.sheetParent == nil }
        spin(0.05)

        let stored = try XCTUnwrap(Vault.shared.get(id)); defer { hb_obj_free(stored) }
        XCTAssertEqual(hb_obj_get_str(stored, "name").str, prefix + "New")
        XCTAssertEqual(hb_obj_get_str(stored, "address").str, "127.0.0.9")
        XCTAssertEqual(hb_obj_id(stored).str, id)
        let updated = try XCTUnwrap(hosts.store.hosts.first { $0.id == id })
        XCTAssertEqual(updated.id, id); XCTAssertEqual(updated.name, prefix + "New")
        XCTAssertEqual(hosts.previewHostIDs, [id])
        let card = try XCTUnwrap(all(hosts).compactMap { $0 as? HostCard }.first { $0.host?.id == id })
        XCTAssertEqual(card.host?.name, prefix + "New")
        XCTAssertTrue(all(card).compactMap { ($0 as? NSTextField)?.stringValue }.contains(prefix + "New"))
        let saveToast = try XCTUnwrap(all(window.contentView!).compactMap { $0 as? SftpToast }.first)
        XCTAssertTrue(toastText(saveToast).contains(L("主机已更新")))
        XCTAssertNil(saveToast.actionButton)

        hosts.devMode(list: true); spin(0.05)
        let table = try XCTUnwrap(all(hosts).compactMap { $0 as? NSTableView }.first)
        let nameCell = try XCTUnwrap(hosts.tableView(table, viewFor: table.tableColumns[0], row: 0) as? HostListCell)
        XCTAssertEqual(nameCell.label.stringValue, prefix + "New")

        XCTAssertTrue(hosts.devSelect(id: id))
        let drawer = try XCTUnwrap(all(window.contentView!).compactMap { $0 as? HostDrawer }.first)
        let title = try XCTUnwrap(all(drawer).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "drawer-title" })
        let addressRow = try XCTUnwrap(all(drawer).compactMap { $0 as? HostDrawerRow }.first { $0.accessibilityIdentifier() == "drawer-row-address" })
        XCTAssertEqual(title.stringValue, prefix + "New")
        XCTAssertEqual(addressRow.valueLabel.stringValue, "127.0.0.9:22")
        hosts.closeDrawer()

        OperationFeedback.dismissAll(in: window)
        let (cancelSheet, cancelForm) = try presentEditor(hosts, id: id, in: window)
        let cancelAlias = try XCTUnwrap(all(cancelForm).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hf-alias" })
        cancelAlias.stringValue = prefix + "Cancelled"
        let cancel = try XCTUnwrap(all(cancelForm).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "hf-cancel" })
        cancel.performClick(nil)
        wait { cancelSheet.sheetParent == nil }
        let unchanged = try XCTUnwrap(hosts.store.hosts.first { $0.id == id })
        XCTAssertEqual(unchanged.name, prefix + "New")
        XCTAssertTrue(all(window.contentView!).compactMap { $0 as? SftpToast }.isEmpty)
    }

    func testEditWriteFailureKeepsSheetAndDraftThenRetries() throws {
        let prefix = "Lifecycle-EF-" + UUID().uuidString.prefix(6)
        let id = try makeHost(prefix + "Old")
        let window = app.win!
        let hosts = try page(in: window)
        hosts.devSearch(prefix); spin(0.1)
        let (sheet, form) = try presentEditor(hosts, id: id, in: window)
        let alias = try XCTUnwrap(all(form).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hf-alias" })
        let save = try XCTUnwrap(all(form).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "hf-save" })
        alias.stringValue = prefix + "Draft"
        sql("CREATE TRIGGER deny_host_edit BEFORE UPDATE ON objects WHEN OLD.id='\(id)' BEGIN SELECT RAISE(ABORT,'denied'); END")
        defer { sql("DROP TRIGGER IF EXISTS deny_host_edit") }
        save.performClick(nil)
        spin(0.1)
        XCTAssertNotNil(sheet.sheetParent)
        XCTAssertEqual(alias.stringValue, prefix + "Draft")
        let stored = try XCTUnwrap(hosts.store.hosts.first { $0.id == id })
        XCTAssertEqual(stored.name, prefix + "Old")
        let failure = all(window.contentView!).compactMap { $0 as? SftpToast }.first
        XCTAssertTrue(failure.map { toastText($0).contains(L("保存主机失败")) } ?? false)

        sql("DROP TRIGGER deny_host_edit")
        save.performClick(nil)
        wait { sheet.sheetParent == nil }
        spin(0.05)
        let updated = try XCTUnwrap(hosts.store.hosts.first { $0.id == id })
        XCTAssertEqual(updated.name, prefix + "Draft")
        OperationFeedback.dismissAll(in: window)
    }

    func testFilteredDragKeepsHiddenHostSlotAndReducedMotionSkipsFlip() throws {
        let prefix = "Lifecycle-M-" + UUID().uuidString.prefix(6)
        let hidden = try makeHost("Outside-" + UUID().uuidString.prefix(6))
        let c = try makeHost(prefix + "C")
        let a = try makeHost(prefix + "A")
        let b = try makeHost(prefix + "B")
        manualOrder([hidden, c, a, b])
        let hiddenBefore = try XCTUnwrap(Vault.shared.get(hidden)); defer { hb_obj_free(hiddenBefore) }
        let hiddenOrder = hb_obj_get_int(hiddenBefore, "order", -1)
        let previous = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = true
        defer { ViewEntrance.devReduceMotion = previous }
        try withStandalonePage { window, page in
            page.devSearch(prefix); page.layoutSubtreeIfNeeded(); spin(0.05)
            XCTAssertEqual(page.previewHostIDs, [c, a, b])
            page.hostGesture.handle(try event(.leftMouseDown, try dragPoint(0, in: page, list: false), window))
            spin(0.28)
            let target = try dragPoint(2, in: page, list: false, after: true)
            page.hostGesture.handle(try event(.leftMouseDragged, target, window))
            XCTAssertEqual(page.previewHostIDs, [a, b, c])
            XCTAssertTrue(all(page).compactMap { $0.layer }.allSatisfy {
                $0.animation(forKey: "host-reorder") == nil
            })
            page.hostGesture.handle(try event(.leftMouseUp, target, window))
            spin(0.05)
            XCTAssertEqual(page.previewHostIDs, [a, b, c])
            XCTAssertEqual(page.hostSortMode, "manual")
            let store = HostStore(); store.reload()
            XCTAssertEqual(store.hosts.map(\.id).filter { [hidden, c, a, b].contains($0) }, [hidden, a, b, c])
            let hiddenObject = try XCTUnwrap(Vault.shared.get(hidden)); defer { hb_obj_free(hiddenObject) }
            XCTAssertEqual(hb_obj_get_int(hiddenObject, "order", -1), hiddenOrder)
        }
    }

    func testUIExportImportRoundTripRestoresDeletedHostAndReferences() throws {
        let prefix = "Lifecycle-IO-" + UUID().uuidString.prefix(6)
        let group = "ExportGroup-" + prefix
        _ = try makeGroup(group)
        let jump = try makeHost(prefix + "Jump")
        let target = try makeHost(prefix + "Target", address: "target.invalid", port: 2200, group: group, jumps: [jump])
        let window = app.win!
        let hosts = try page(in: window)
        hosts.devSearch(prefix); spin(0.1)
        XCTAssertEqual(hosts.previewHostIDs, [jump, target])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("harbor-export-" + UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        hosts.exportJSON(path: url.path)
        let exported = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(exported.contains(prefix + "Target"))
        XCTAssertEqual(hb_vault_delete(try XCTUnwrap(Vault.shared.vault), target), HB_OK)
        hosts.reload(); hosts.devSearch(prefix); spin(0.05)
        XCTAssertEqual(hosts.previewHostIDs, [jump])
        OperationFeedback.dismissAll(in: window)
        hosts.importJSON(path: url.path)
        spin(0.1)
        let restored = try XCTUnwrap(hosts.store.hosts.first { $0.name == prefix + "Target" })
        cleanupHosts.append(restored.id)
        XCTAssertNotEqual(restored.id, target)
        XCTAssertEqual(restored.address, "target.invalid")
        XCTAssertEqual(restored.port, 2200)
        XCTAssertEqual(restored.user, "fixture")
        XCTAssertEqual(restored.group, group)
        XCTAssertEqual(restored.tags, ["alpha", "beta"])
        XCTAssertEqual(restored.jumps, [jump])
        XCTAssertTrue(hosts.previewHostIDs.contains(restored.id))
        let toast = try XCTUnwrap(all(window.contentView!).compactMap { $0 as? SftpToast }.first)
        XCTAssertTrue(toastText(toast).contains(L("已导入")))
    }

    private func knownIDs() -> Set<String> {
        let objects = Vault.shared.list("known")
        defer { objects.forEach { hb_obj_free($0) } }
        return Set(objects.map { String(cString: hb_obj_id($0)) })
    }

    func testUnknownHostFingerprintRejectStopsAndTrustSavesThenContinues() throws {
        var status: Int32 = 0
        guard let fixture = hb_test_sshd_start(&status) else {
            throw XCTSkip("Isolated sshd unavailable: \(status)")
        }
        defer { hb_test_sshd_stop(fixture) }
        var options = hb_ssh_opts(); hb_test_sshd_options(fixture, &options)
        let vault = try XCTUnwrap(Vault.shared.vault)
        let knownBefore = knownIDs()
        defer {
            for id in knownIDs().subtracting(knownBefore) { _ = hb_vault_delete(vault, id) }
        }
        let key = try XCTUnwrap(hb_obj_new("key")); defer { hb_obj_free(key) }
        hb_obj_set_str(key, "name", "TOFU fixture key"); hb_obj_set_str(key, "kind", "ed25519")
        XCTAssertEqual(hb_vault_create_key(vault, key, options.target.privkey, nil), HB_OK)
        let keyID = String(cString: hb_obj_id(key)); cleanupHosts.append(keyID)
        let host = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(host) }
        hb_obj_set_str(host, "name", "TOFU fixture"); hb_obj_set_str(host, "proto", "ssh")
        hb_obj_set_str(host, "auth", "key"); hb_obj_set_str(host, "key_id", keyID)
        hb_obj_set_str(host, "address", options.target.host); hb_obj_set_str(host, "user", options.target.user)
        hb_obj_set_int(host, "port", Int64(options.target.port)); hb_obj_set_str(host, "session_mode", "ssh")
        XCTAssertEqual(hb_vault_put(vault, host), HB_OK)
        let hostID = String(cString: hb_obj_id(host)); cleanupHosts.append(hostID)
        let window = app.win!
        func records() -> [(host: String, port: Int64)] {
            Vault.shared.list("known").map { object in
                defer { hb_obj_free(object) }
                return (hb_obj_get_str(object, "host").map { String(cString: $0) } ?? "",
                        hb_obj_get_int(object, "port", 22))
            }
        }
        func startTab() -> (WsTab, SSHTab) {
            let leaf = SSHTab(hostId: hostID, quickTarget: nil, window: window, title: "TOFU fixture")
            let tab = WsTab(leaf: leaf)
            window.appendTransferredTab(tab); tab.ws.layoutNow()
            leaf.startSession()
            return (tab, leaf)
        }
        func control(_ id: String, in view: NSView) throws -> NSButton {
            try XCTUnwrap(all(view).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "ssh-onboarding-" + id })
        }

        let (rejectedTab, rejectedLeaf) = startTab()
        wait { rejectedLeaf.onboarding?.phase == .hostKey }
        XCTAssertEqual(rejectedLeaf.onboarding?.phase, .hostKey)
        try control("close", in: rejectedLeaf.view).performClick(nil)
        wait { window.attachedSheet != nil }
        XCTAssertTrue(pressAttached(L("关闭"), in: window))
        wait { !window.tabs.contains { $0 === rejectedTab } }
        spin(0.25)
        XCTAssertNil(rejectedLeaf.conn.sess)
        XCTAssertNotEqual(rejectedLeaf.onboarding?.phase, .connected)
        XCTAssertFalse(records().contains { $0.host == options.target.host.str && $0.port == Int64(options.target.port) })

        let (trustedTab, trustedLeaf) = startTab()
        wait { trustedLeaf.onboarding?.phase == .hostKey }
        XCTAssertEqual(trustedLeaf.onboarding?.phase, .hostKey)
        try control("trust", in: trustedLeaf.view).performClick(nil)
        wait { trustedLeaf.onboarding == nil && trustedLeaf.session?.alive == true }
        XCTAssertTrue(records().contains { $0.host == options.target.host.str && $0.port == Int64(options.target.port) })
        XCTAssertTrue(window.tabs.contains { $0 === trustedTab })
    }
}
