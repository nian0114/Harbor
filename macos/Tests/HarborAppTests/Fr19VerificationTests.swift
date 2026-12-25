import AppKit
import CHarbor
import HarborKit
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class Fr19VerificationTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }

    private func settle(_ target: Any? = nil, timeout: TimeInterval = 15, until ready: () -> Bool = { true }) {
        let deadline = Date(timeIntervalSinceNow: timeout)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            if let view = target as? NSView { view.layoutSubtreeIfNeeded() }
            else if let window = target as? NSWindow { window.contentView?.layoutSubtreeIfNeeded() }
        } while !ready() && Date() < deadline
        XCTAssertTrue(ready(), "Timed out waiting for state")
    }

    private func mount(_ view: SftpView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.frame = window.contentView!.bounds
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        settle(view)
        return window
    }

    private final class Fixture {
        var sshd: UnsafeMutableRawPointer?
        var ids: [String] = []
        var hostID = ""
        var keyID = ""
        var knownID = ""
        let root: URL

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var status: Int32 = 0
            guard let sshd = hb_test_sshd_start(&status) else {
                if status == 77 { throw XCTSkip("Isolated sshd unavailable") }
                throw NSError(domain: "Fr19", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "sshd fixture failed"])
            }
            self.sshd = sshd
            var options = hb_ssh_opts()
            hb_test_sshd_options(sshd, &options)
            let key = try XCTUnwrap(hb_obj_new("key")), host = try XCTUnwrap(hb_obj_new("host")), known = try XCTUnwrap(hb_obj_new("known"))
            defer { hb_obj_free(key); hb_obj_free(host); hb_obj_free(known) }
            hb_obj_set_str(key, "name", "FR19 software key"); hb_obj_set_str(key, "kind", "ed25519")
            XCTAssertEqual(hb_vault_create_key(Vault.shared.vault, key, options.target.privkey, nil), HB_OK)
            keyID = hb_obj_id(key).str; ids.append(keyID)
            hb_obj_set_str(host, "name", "FR19 SFTP fixture"); hb_obj_set_str(host, "proto", "ssh")
            hb_obj_set_str(host, "auth", "key"); hb_obj_set_str(host, "key_id", keyID)
            hb_obj_set_str(host, "address", options.target.host); hb_obj_set_str(host, "user", options.target.user)
            hb_obj_set_int(host, "port", Int64(options.target.port)); hb_obj_set_str(host, "session_mode", "ssh")
            XCTAssertEqual(hb_vault_put(Vault.shared.vault, host), HB_OK)
            hostID = hb_obj_id(host).str; ids.append(hostID)
            hb_obj_set_str(known, "line", options.known_lines?[0])
            XCTAssertEqual(hb_vault_put(Vault.shared.vault, known), HB_OK)
            knownID = hb_obj_id(known).str; ids.append(knownID)
        }

        func stop() {
            ids.forEach { Vault.shared.delete($0) }
            if let sshd { hb_test_sshd_stop(sshd) }
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func connectRemote(_ pane: SftpPane, fixture: Fixture, view: SftpView, directory: URL? = nil) {
        pane.pick(fixture.hostID)
        settle(view) { pane.state == .browse && pane.cwd != nil && pane.fs != nil }
        if let directory {
            pane.browseTo(directory.path, nav: true)
            settle(view) { pane.cwd == directory.path }
        }
    }

    private func pressModalButton(_ window: NSWindow, _ title: String) {
        settle(window) { window.attachedSheet != nil }
        let root = window.attachedSheet?.contentView
        let button = root.flatMap { all($0).compactMap { $0 as? NSButton }.first { $0.title == title } }
        XCTAssertNotNil(button, "Missing modal button \(title)")
        button?.performClick(nil)
        settle(window) { window.attachedSheet == nil }
    }

    private func field(_ id: String, in window: NSWindow) -> NSTextField? {
        window.attachedSheet?.contentView.flatMap { all($0).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == id } }
    }

    private func toastWithAction(in window: NSWindow) -> SftpToast? {
        window.contentView.flatMap { all($0).compactMap { $0 as? SftpToast }.first { $0.actionButton != nil && $0.superview != nil } }
    }

    private func toastText(_ toast: SftpToast) -> String {
        all(toast).compactMap { $0 as? NSTextField }.filter {
            ["toast-title", "toast-body"].contains($0.accessibilityIdentifier())
        }.map(\.stringValue).joined(separator: " ")
    }

    func testRealSftpConnectionStageLogsStartOverCloseAndLateCallbacks() throws {
        let fixture = try Fixture(); defer { fixture.stop() }
        let view = SftpView(notifications: NotifyCenter(system: NoopSystemNotifier()))
        let window = mount(view); defer { view.teardown(); window.close() }
        let left = view.panes[0], right = view.panes[1]
        right.pick(nil)
        settle(view) { right.state == .browse }
        let rightFs = right.fs, rightGeneration = right.transferGeneration, rightCwd = right.cwd, rightHost = right.hostId

        left.pick(fixture.hostID)
        XCTAssertEqual(left.state, .conn)
        let page = try XCTUnwrap(all(view).compactMap { $0 as? SftpConnectionPage }.first)
        var maxObservedLines = 0
        settle(view, timeout: 15) {
            maxObservedLines = max(maxObservedLines, page.lines.count)
            return left.state == .browse && left.cwd != nil
        }
        XCTAssertGreaterThanOrEqual(page.lines.count, 5, "\(page.lines)")
        XCTAssertTrue(page.lines.contains { $0.contains("TCP") }, "\(page.lines)")
        XCTAssertTrue(page.lines.contains { $0.contains("SSH") }, "\(page.lines)")
        XCTAssertTrue(page.lines.contains { $0.contains("SFTP") }, "\(page.lines)")
        XCTAssertGreaterThanOrEqual(maxObservedLines, 2)
        XCTAssertTrue(right.state == .browse && right.fs === rightFs && right.transferGeneration == rightGeneration
                      && right.cwd == rightCwd && right.hostId == rightHost)

        // Start over only reconnects the current pane and ignores the old controller's late events.
        let oldController = try XCTUnwrap(left.ctl)
        let oldGeneration = left.transferGeneration
        let retry = try XCTUnwrap(all(view).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "sftp-retry-0" })
        retry.performClick(nil)
        settle(view) { left.state == .browse && left.ctl !== oldController && left.transferGeneration != oldGeneration }
        XCTAssertNil(oldController.delegate)
        XCTAssertTrue(right.state == .browse && right.fs === rightFs && right.transferGeneration == rightGeneration)
        XCTAssertEqual(right.cwd, rightCwd)
        XCTAssertGreaterThanOrEqual(page.lines.count, 5, "\(page.lines)")
        XCTAssertFalse(page.lines.contains { $0.contains(L("连接失败")) })
        left.connFailed(oldController, code: 1, title: "late old failure", details: nil)
        left.connDisconnected(oldController)
        XCTAssertEqual(left.state, .browse)
        XCTAssertNil(left.ctl?.delegate === oldController ? oldController : nil)

        // Close only returns this pane to host selection; old callbacks cannot revive it.
        let closingController = try XCTUnwrap(left.ctl)
        let close = try XCTUnwrap(all(view).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "sftp-close-0" })
        close.performClick(nil)
        XCTAssertEqual(left.state, .select)
        XCTAssertNil(left.fs); XCTAssertNil(left.ctl); XCTAssertNil(left.sess); XCTAssertNil(left.cwd)
        XCTAssertTrue(left.shown.isEmpty)
        XCTAssertNil(closingController.delegate)
        left.connDisconnected(closingController)
        left.connFailed(closingController, code: 1, title: "late close failure", details: nil)
        settle(view)
        XCTAssertEqual(left.state, .select)
        XCTAssertTrue(right.state == .browse && right.fs === rightFs)

        // Start over also targets the current Local connection, not a hard-coded pane/host.
        let oldLocalFs = try XCTUnwrap(right.fs)
        let oldLocalGeneration = right.transferGeneration
        let localRetry = try XCTUnwrap(all(view).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "sftp-retry-1" })
        localRetry.performClick(nil)
        settle(view) { right.state == .browse && right.fs !== oldLocalFs && right.transferGeneration != oldLocalGeneration }
        XCTAssertTrue(right.isLocal); XCTAssertNil(right.connHostId)
        XCTAssertEqual(left.state, .select)
    }

    func testRealSftpFileOperationsUpdateListingAndDeleteUndoRestores() throws {
        let fixture = try Fixture(); defer { fixture.stop() }
        let remote = fixture.root.appendingPathComponent("remote")
        try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
        try Data("alpha".utf8).write(to: remote.appendingPathComponent("alpha.txt"))
        let view = SftpView(notifications: NotifyCenter(system: NoopSystemNotifier()))
        let window = mount(view); defer { view.teardown(); window.close() }
        let pane = view.panes[0]
        connectRemote(pane, fixture: fixture, view: view, directory: remote)
        settle(view) { pane.shown.map(\.name).contains("alpha.txt") }

        // New folder through the real prompt modal.
        pane.actMkdir()
        settle(window) { window.attachedSheet != nil }
        let mkdirField = try XCTUnwrap(field("sftp-mkdir", in: window))
        mkdirField.stringValue = "created"
        pressModalButton(window, L("确定"))
        settle(view) { pane.shown.contains { $0.name == "created" && $0.isDir } }
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: remote.appendingPathComponent("created").path, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)

        // Rename through the real prompt modal.
        let alphaIndex = try XCTUnwrap(pane.shown.firstIndex { $0.name == "alpha.txt" })
        pane.devSelect([alphaIndex])
        pane.actRename()
        settle(window) { window.attachedSheet != nil }
        let renameField = try XCTUnwrap(field("sftp-rename", in: window))
        renameField.stringValue = "renamed.txt"
        pressModalButton(window, L("确定"))
        settle(view) { pane.shown.contains { $0.name == "renamed.txt" } && !pane.shown.contains { $0.name == "alpha.txt" } }
        XCTAssertFalse(FileManager.default.fileExists(atPath: remote.appendingPathComponent("alpha.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: remote.appendingPathComponent("renamed.txt").path))

        // Chmod through the real matrix/octal sheet.
        let renamedIndex = try XCTUnwrap(pane.shown.firstIndex { $0.name == "renamed.txt" })
        pane.devSelect([renamedIndex])
        pane.actChmod()
        settle(window) { window.attachedSheet != nil }
        let oct = try XCTUnwrap(field("chmod-oct", in: window))
        oct.stringValue = "600"
        oct.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: oct))
        pressModalButton(window, L("应用"))
        settle(view) {
            let mode = (try? FileManager.default.attributesOfItem(atPath: remote.appendingPathComponent("renamed.txt").path)[.posixPermissions] as? NSNumber)?.uint32Value
            return mode == 0o600 && pane.shown.first { $0.name == "renamed.txt" }.map { $0.mode & 0o777 == 0o600 } == true
        }
        XCTAssertEqual((try XCTUnwrap(FileManager.default.attributesOfItem(atPath: remote.appendingPathComponent("renamed.txt").path)[.posixPermissions] as? NSNumber)).uint32Value, 0o600)

        // Delete + Undo restores the listing and keeps the real file.
        let target = remote.appendingPathComponent("renamed.txt")
        let idx = try XCTUnwrap(pane.shown.firstIndex { $0.name == "renamed.txt" })
        pane.devSelect([idx])
        pane.actDelete()
        pressModalButton(window, L("删除"))
        settle(view) { !pane.shown.contains { $0.name == "renamed.txt" } }
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        let undoToast = try XCTUnwrap(toastWithAction(in: window))
        undoToast.actionButton?.performClick(nil)
        settle(view) { pane.shown.contains { $0.name == "renamed.txt" } }
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))

        // Delete + dismiss commits the real deletion.
        let idx2 = try XCTUnwrap(pane.shown.firstIndex { $0.name == "renamed.txt" })
        pane.devSelect([idx2])
        pane.actDelete()
        pressModalButton(window, L("删除"))
        settle(view) { !pane.shown.contains { $0.name == "renamed.txt" } }
        let commitToast = try XCTUnwrap(toastWithAction(in: window))
        commitToast.dismiss()
        settle(view) { !FileManager.default.fileExists(atPath: target.path) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        XCTAssertFalse(pane.shown.contains { $0.name == "renamed.txt" })
    }

    func testRealSftpQueueMixedStatesRetryCancelAndConcurrentDock() throws {
        let fixture = try Fixture(); defer { fixture.stop() }
        let remote = fixture.root.appendingPathComponent("remote")
        let local = fixture.root.appendingPathComponent("local")
        try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        let oldConc = Vault.shared.setting("sftp_concurrency")
        Vault.shared.setSetting("sftp_concurrency", "3")
        defer { if let oldConc { Vault.shared.setSetting("sftp_concurrency", oldConc) } else { Vault.shared.setSetting("sftp_concurrency", "3") } }

        let center = NotifyCenter(system: NoopSystemNotifier())
        let view = SftpView(notifications: center)
        let window = mount(view); defer { view.teardown(); window.close() }
        let left = view.panes[0], right = view.panes[1]
        connectRemote(left, fixture: fixture, view: view, directory: remote)
        right.pick(nil)
        settle(view) { right.state == .browse }
        right.browseTo(local.path, nav: true)
        settle(view) { right.cwd == local.path }

        // Ordinary directory failure -> retry writes the actual tree and produces the completion notification.
        let missingName = "missing-dir"
        let missing = FsEntry(name: missingName, path: remote.appendingPathComponent(missingName).path,
                              size: 0, mtime: 0, mode: 0o40755, isDir: true, isLink: false)
        view.xferEnqueue(sp: left, items: [missing], dp: right)
        settle(view) { view.xers.contains { $0.name == missingName && $0.state != .run } }
        let failed = try XCTUnwrap(view.xers.first { $0.name == missingName })
        XCTAssertEqual(failed.state, .fail)
        XCTAssertFalse(failed.err?.isEmpty ?? true)
        let payload = Data("retry payload".utf8)
        try FileManager.default.createDirectory(at: remote.appendingPathComponent(missingName), withIntermediateDirectories: true)
        try payload.write(to: remote.appendingPathComponent(missingName).appendingPathComponent("inside.bin"))
        view.devXfer(failed.id)
        settle(view) { view.xers.contains { $0.name == missingName && $0.state == .done } }
        let done = try XCTUnwrap(view.xers.first { $0.name == missingName && $0.state == .done })
        XCTAssertNotEqual(done.id, failed.id)
        XCTAssertEqual(try Data(contentsOf: local.appendingPathComponent(missingName).appendingPathComponent("inside.bin")), payload)
        XCTAssertEqual(done.pct?.stringValue, L("完成"))
        XCTAssertEqual(done.statusIcon?.iconName, "check")
        XCTAssertEqual(done.progress?.fraction ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(done.progress?.gradientVisible, false)
        settle(view) { center.items.contains { $0.kind == "ok" && $0.title.contains(L("传输完成")) && $0.title.contains(missingName) } }
        XCTAssertTrue(center.items.contains { $0.kind == "ok" && $0.title.contains(L("传输完成")) })

        // Cancel a real in-flight download; it turns terminal grey and clears without a final/partial file.
        let bigName = "big.bin"
        let bigSource = remote.appendingPathComponent(bigName)
        FileManager.default.createFile(atPath: bigSource.path, contents: nil)
        let handle = try FileHandle(forWritingTo: bigSource); try handle.truncate(atOffset: 128 * 1024 * 1024); try handle.close()
        let big = FsEntry(name: bigName, path: bigSource.path, size: 128 * 1024 * 1024, mtime: 0,
                          mode: 0o100600, isDir: false, isLink: false)
        view.xferEnqueue(sp: left, items: [big], dp: right)
        settle(view) { view.xers.contains { $0.name == bigName && ($0.state == .run || $0.state == .done) } }
        let bigJob = try XCTUnwrap(view.xers.first { $0.name == bigName })
        settle(view) { bigJob.req != 0 || bigJob.state != .run }
        XCTAssertEqual(bigJob.state, .run, "128MiB transfer completed before cancellation window")
        view.devXfer(bigJob.id)
        settle(view) { bigJob.state != .run }
        XCTAssertEqual(bigJob.state, .cancel)
        XCTAssertEqual(bigJob.pct?.stringValue, L("已取消"))
        XCTAssertEqual(bigJob.statusIcon?.iconName, "x")
        XCTAssertEqual(bigJob.progress?.gradientVisible, false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.appendingPathComponent(bigName).path))
        settle(view, timeout: 5) {
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: local.path)) ?? []
            return !entries.contains { $0.hasPrefix(".big.bin.harbor-part-") }
        }
        let entriesAfterCancel = (try? FileManager.default.contentsOfDirectory(atPath: local.path)) ?? []
        XCTAssertFalse(entriesAfterCancel.contains { $0.hasPrefix(".big.bin.harbor-part-") }, "\(entriesAfterCancel)")

        // >= 3 concurrent rows plus retained failures: dock caps at 180pt and scrolls without overflow.
        let names = ["c1.bin", "c2.bin", "c3.bin"]
        for name in names {
            let url = remote.appendingPathComponent(name)
            try Data(repeating: 7, count: 24 * 1024 * 1024).write(to: url)
        }
        var items = names.map { name in
            FsEntry(name: name, path: remote.appendingPathComponent(name).path, size: 24 * 1024 * 1024,
                    mtime: 0, mode: 0o100600, isDir: false, isLink: false)
        }
        for i in 0..<2 {
            let name = "absent-dir-\(i)"
            items.append(FsEntry(name: name, path: remote.appendingPathComponent(name).path,
                                 size: 0, mtime: 0, mode: 0o40755, isDir: true, isLink: false))
        }
        var maxActive = 0
        view.xferEnqueue(sp: left, items: items, dp: right)
        let deadline = Date(timeIntervalSinceNow: 20)
        while Date() < deadline {
            let active = view.xers.filter { $0.state == .run && $0.name.hasPrefix("c") && $0.req != 0 }.count
            maxActive = max(maxActive, active)
            if view.xers.count >= 5 && view.xers.allSatisfy({ $0.state != .run }) { break }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            view.layoutSubtreeIfNeeded()
        }
        XCTAssertGreaterThanOrEqual(maxActive, 3)
        XCTAssertEqual(view.xers.filter { $0.state == .fail }.count, 2)
        XCTAssertEqual(view.xers.filter { $0.state == .done && $0.name.hasPrefix("c") }.count, 3)
        for name in names {
            XCTAssertTrue(FileManager.default.fileExists(atPath: local.appendingPathComponent(name).path))
        }
        let dock = try XCTUnwrap(all(view).compactMap { $0 as? TransferQueueDock }.first)
        XCTAssertLessThanOrEqual(dock.frame.height, 180.5)
        XCTAssertGreaterThan(dock.frame.height, 0)
        let rows = view.xers.compactMap(\.row)
        XCTAssertGreaterThanOrEqual(rows.count, 5)
        for row in rows {
            let rect = row.convert(row.bounds, to: dock.scroll.documentView)
            XCTAssertGreaterThanOrEqual(rect.minX, -0.5)
            XCTAssertLessThanOrEqual(rect.maxX, (dock.scroll.documentView?.bounds.maxX ?? 0) + 0.5)
            XCTAssertEqual(rect.maxY - rect.minY, row.frame.height, accuracy: 0.5)
        }
        let docHeight = try XCTUnwrap(dock.scroll.documentView).bounds.height
        XCTAssertEqual(docHeight, dock.headerHeight + dock.rowsHeight, accuracy: 0.5)
        XCTAssertGreaterThan(docHeight, dock.scroll.contentView.bounds.height)
        dock.scroll.contentView.scroll(to: NSPoint(x: 0, y: docHeight - dock.scroll.contentView.bounds.height))
        dock.scroll.reflectScrolledClipView(dock.scroll.contentView)
        XCTAssertGreaterThan(dock.scroll.contentView.bounds.minY, 0)

        // Clear completed/cancelled keeps failures and running rows.
        view.devClearDone()
        XCTAssertTrue(view.xers.allSatisfy { $0.state == .fail || $0.state == .run })
        XCTAssertEqual(view.xers.filter { $0.state == .fail }.count, 2)
        let clearFailed = try XCTUnwrap(all(view).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "xers-clear-failed" })
        clearFailed.performClick(nil)
        settle(view) { view.xers.isEmpty }
        view.layoutSubtreeIfNeeded(); dock.layoutSubtreeIfNeeded()
        XCTAssertEqual(dock.frame.height, 0)
    }

    func testRealSftpResetCancelsConnectionAndRunningDirectoryTransferAndCleansTemps() throws {
        let fixture = try Fixture(); defer { fixture.stop() }
        let sourceDir = fixture.root.appendingPathComponent("source")
        let remoteDir = fixture.root.appendingPathComponent("remote")
        let localCopyRoot = fixture.root.appendingPathComponent("local-copy")
        for url in [sourceDir, remoteDir, localCopyRoot] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        let upload = sourceDir.appendingPathComponent("upload")
        try FileManager.default.createDirectory(at: upload, withIntermediateDirectories: true)
        let big = upload.appendingPathComponent("payload.bin")
        FileManager.default.createFile(atPath: big.path, contents: nil)
        let handle = try FileHandle(forWritingTo: big); try handle.truncate(atOffset: 160 * 1024 * 1024); try handle.close()
        let view = SftpView(notifications: NotifyCenter(system: NoopSystemNotifier()))
        let window = mount(view); defer { view.teardown(); window.close() }
        let left = view.panes[0], right = view.panes[1]
        left.pick(nil); settle(view) { left.state == .browse }
        left.browseTo(sourceDir.path, nav: true); settle(view) { left.cwd == sourceDir.path && left.shown.contains { $0.name == "upload" } }
        connectRemote(right, fixture: fixture, view: view, directory: remoteDir)

        // Real SFTP directory upload (non-resumable) in flight when reset fires.
        let dirEntry = FsEntry(name: "upload", path: upload.path, size: 0, mtime: 0, mode: 0o40755, isDir: true, isLink: false)
        view.xferEnqueue(sp: left, items: [dirEntry], dp: right)
        settle(view) { view.xers.contains { $0.name == "upload" && $0.state == .run } }
        let uploadJob = try XCTUnwrap(view.xers.first { $0.name == "upload" })
        let progressDeadline = Date(timeIntervalSinceNow: 10)
        while uploadJob.state == .run && uploadJob.done == 0 && Date() < progressDeadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        XCTAssertEqual(uploadJob.state, .run, "Expected upload to still be running for reset")
        // Reset must cancel the real SFTP upload and reset both panes.
        let closingController = right.ctl
        view.reset()
        XCTAssertTrue(view.xers.isEmpty, view.devState)
        XCTAssertTrue(view.panes.allSatisfy { $0.state == .select && $0.fs == nil && $0.ctl == nil && $0.sess == nil && $0.cwd == nil && $0.shown.isEmpty })
        if let closingController { XCTAssertNil(closingController.delegate) }
        XCTAssertTrue(all(view).filter { $0 is TransferQueueRow }.isEmpty)
        settle(view, timeout: 5) {
            let remoteEntries = (try? FileManager.default.contentsOfDirectory(atPath: remoteDir.path)) ?? []
            let nested = (try? FileManager.default.contentsOfDirectory(atPath: remoteDir.appendingPathComponent("upload").path)) ?? []
            return !remoteEntries.contains { $0.contains(".harbor-part-") || $0.contains(".harbor-resume-") }
                && !nested.contains { $0.contains(".harbor-part-") || $0.contains(".harbor-resume-") }
        }
        let remoteEntries = try FileManager.default.contentsOfDirectory(atPath: remoteDir.path)
        XCTAssertFalse(remoteEntries.contains { $0.contains(".harbor-part-") || $0.contains(".harbor-resume-") }, "\(remoteEntries)")
        let nested = (try? FileManager.default.contentsOfDirectory(atPath: remoteDir.appendingPathComponent("upload").path)) ?? []
        XCTAssertFalse(nested.contains { $0.contains(".harbor-part-") || $0.contains(".harbor-resume-") }, "\(nested)")
        XCTAssertFalse(nested.contains("payload.bin"))
        let toasts = all(window.contentView!).compactMap { $0 as? SftpToast }
        XCTAssertTrue(toasts.contains { toastText($0).contains("SFTP") })
        // Late progress/completion callbacks must not restore rows or panes.
        let afterReset = Date(timeIntervalSinceNow: 0.6)
        while Date() < afterReset { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        XCTAssertTrue(view.xers.isEmpty, view.devState)
        XCTAssertTrue(all(view).filter { $0 is TransferQueueRow }.isEmpty)
        XCTAssertTrue(view.panes.allSatisfy { $0.state == .select })

        // Reset also cancels an in-progress real connection without an old callback reviving browse.
        left.pick(fixture.hostID)
        XCTAssertEqual(left.state, .conn)
        let inFlight = left.ctl
        view.reset()
        XCTAssertEqual(left.state, .select)
        XCTAssertNil(left.ctl); XCTAssertNil(left.sess); XCTAssertNil(left.fs)
        if let inFlight { XCTAssertNil(inFlight.delegate) }
        let afterCancel = Date(timeIntervalSinceNow: 0.8)
        while Date() < afterCancel { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        XCTAssertEqual(left.state, .select)
        XCTAssertNil(left.ctl)
    }


    func testBreadcrumbAnyLevelAndFilterTypingKeepEditorFocus() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nested = root.appendingPathComponent("a/b/c")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("one".utf8).write(to: root.appendingPathComponent("one.txt"))
        try Data("two".utf8).write(to: root.appendingPathComponent("two.txt"))
        try Data("leaf".utf8).write(to: nested.appendingPathComponent("leaf.txt"))
        let view = SftpView(notifications: NotifyCenter(system: NoopSystemNotifier()))
        let window = mount(view); defer { view.teardown(); window.close() }
        let pane = view.panes[0]
        pane.pick(nil)
        settle(view) { pane.state == .browse }
        pane.browseTo(nested.path, nav: true)
        settle(view) { pane.cwd == nested.path && pane.shown.map(\.name) == ["leaf.txt"] }

        // Walk upward through clickable crumb chips at arbitrary levels.
        for target in [root.appendingPathComponent("a/b").path, root.appendingPathComponent("a").path, root.path] {
            let crumbs = all(view).compactMap { $0 as? CrumbChip }
            let chip = try XCTUnwrap(crumbs.first { $0.identifier?.rawValue == target }, "Missing crumb \(target) in \(crumbs.map { $0.identifier?.rawValue ?? "" })")
            chip.performClick(nil)
            settle(view) { pane.cwd == target }
            XCTAssertEqual(pane.cwd, target)
        }
        settle(view) { pane.shown.map(\.name) == ["a", "one.txt", "two.txt"] }

        // Typing in the filter updates results immediately and never loses the editor focus.
        let filter = try XCTUnwrap(all(view).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "sftp-filter-0" })
        filter.performClick(nil)
        let field = try XCTUnwrap(all(view).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "sftp-filterfield-0" })
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("one", replacementRange: editor.selectedRange())
        settle(view) { pane.shown.map(\.name) == ["one.txt"] }
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(field.stringValue, "one")
        XCTAssertEqual(pane.shown.map(\.name), ["one.txt"])
        editor.selectAll(nil)
        editor.insertText("", replacementRange: editor.selectedRange())
        settle(view) { pane.shown.count == 3 }
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(field.stringValue, "")
    }

    func testResetCleansRunningLocalCopyPartialsBeforeReleasingClaim() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("source"), dest = root.appendingPathComponent("dest")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = source.appendingPathComponent("copy")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileData = Data(repeating: 0x5A, count: 1024)
        for index in 0..<1200 {
            try fileData.write(to: dir.appendingPathComponent("file-\(index).bin"))
        }

        let view = SftpView(notifications: NotifyCenter(system: NoopSystemNotifier()))
        let window = mount(view); defer { view.teardown(); window.close() }
        let left = view.panes[0], right = view.panes[1]
        left.pick(nil); right.pick(nil)
        settle(view) { left.state == .browse && right.state == .browse }
        left.browseTo(source.path, nav: true); right.browseTo(dest.path, nav: true)
        settle(view) { left.cwd == source.path && right.cwd == dest.path && left.shown.contains { $0.name == "copy" } }
        view.xferEnqueue(sp: left, items: [try XCTUnwrap(left.shown.first { $0.name == "copy" })], dp: right)
        settle(view) { view.xers.contains { $0.name == "copy" && $0.state == .run } }
        let job = try XCTUnwrap(view.xers.first { $0.name == "copy" })
        let deadline = Date(timeIntervalSinceNow: 5)
        while (job.lcop?.done ?? 0) == 0 && job.state == .run && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
        }
        XCTAssertEqual(job.state, .run)
        view.reset()
        XCTAssertEqual(job.state, .cancel)
        XCTAssertTrue(view.xers.isEmpty, view.devState)
        settle(view, timeout: 8) {
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: dest.path)) ?? []
            return !entries.contains { $0.hasPrefix(".harbor-transfer-") || $0 == "copy" || $0.hasPrefix("copy ") }
        }
        let entries = try FileManager.default.contentsOfDirectory(atPath: dest.path)
        XCTAssertFalse(entries.contains { $0.hasPrefix(".harbor-transfer-") }, "\(entries)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("copy").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("file-0.bin").path))
        XCTAssertTrue(view.panes.allSatisfy { $0.state == .select })
        // Claim must be released after cleanup so the same path can be copied again.
        settle(view, timeout: 5) { job.claimOwner == nil }
        XCTAssertNil(job.claimOwner)
    }
}
