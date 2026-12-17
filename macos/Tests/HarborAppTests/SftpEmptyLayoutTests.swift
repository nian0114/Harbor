import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SftpEmptyLayoutTests: XCTestCase {
    private final class DelayedFs: Fs {
        var reply: ((FsRes) -> Void)?
        override func list(_ dir: String, _ cb: @escaping (FsRes) -> Void) { reply = cb }
    }

    func testEmptyMessageWaitsForSuccessfulListing() throws {
        let view = SftpView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))
        let pane = view.panes[0]
        let fs = DelayedFs()
        pane.fs = fs
        pane.browseTo("/remote", nav: false)
        let label = try XCTUnwrap(descendants(view).compactMap { $0 as? NSTextField }.first {
            $0.accessibilityIdentifier() == "sftp-file-empty-0"
        })
        XCTAssertFalse(label.isHidden)
        XCTAssertEqual(label.stringValue, L("正在读取目录…"))
        fs.reply?(FsRes(message: "timeout"))
        XCTAssertEqual(label.stringValue, L("读取目录失败"))
        pane.refresh()
        fs.reply?(FsRes(ok: true))
        pane.applyShown()
        let deadline = Date().addingTimeInterval(2)
        while label.stringValue != L("空目录 / 无匹配文件") && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(label.stringValue, L("空目录 / 无匹配文件"))
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    func testHiddenConnectionCardsDoNotPreventARealWindowFromShrinking() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let view = SftpView(frame: window.contentView!.bounds)
        view.autoresizingMask = [.width, .height]; window.contentView!.addSubview(view)
        for width: CGFloat in [1400, 640, 900, 1400] {
            window.setContentSize(NSSize(width: width, height: 480))
            for _ in 0..<5 { window.contentView!.layoutSubtreeIfNeeded() }
            XCTAssertEqual(window.contentView!.bounds.width, width, accuracy: 0.5)
            XCTAssertEqual(view.bounds.width, width, accuracy: 0.5)
        }
    }
    func testSelectionHintRemainsBelowTheScrollableTargetList() throws {
        let view = SftpView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))
        for size in [NSSize(width: 1400, height: 900), NSSize(width: 640, height: 300), NSSize(width: 1400, height: 900)] {
            view.setFrameSize(size)
            for _ in 0..<6 { view.needsLayout = true; view.layoutSubtreeIfNeeded() }
            for side in 0..<2 {
                let hint = try XCTUnwrap(descendants(view).compactMap { $0 as? NSTextField }.first {
                    $0.accessibilityIdentifier() == "sftp-selection-hint-\(side)" })
                let list = try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == "sftp-hostlist-\(side)" })
                let scroll = try XCTUnwrap(list.enclosingScrollView)
                let picker = try XCTUnwrap(descendants(view).compactMap { $0 as? SftpHostPicker }.first { $0.search.accessibilityIdentifier() == "sftp-selfilter-\(side)" })
                let text = picker.convert(hint.bounds, from: hint)
                let viewport = picker.convert(scroll.bounds, from: scroll)
                XCTAssertGreaterThanOrEqual(text.minY, viewport.maxY)
                XCTAssertLessThanOrEqual(text.maxX, picker.bounds.maxX)
                XCTAssertEqual(hint.font?.pointSize, 11.5)
                // The footer has 8pt above and 12pt below its 16pt line.
                XCTAssertEqual(text.midY, picker.bounds.height-20, accuracy: 1)
                let icon = try XCTUnwrap(hint.superview?.subviews.compactMap { $0 as? NSImageView }.first)
                let iconRect = picker.convert(icon.bounds,from:icon)
                let textRect = picker.convert(hint.alignmentRect(forFrame:hint.frame),from:hint.superview)
                XCTAssertEqual(iconRect.size,NSSize(width:13,height:13))
                XCTAssertEqual(iconRect.minX,16)
                XCTAssertEqual(textRect.minX-iconRect.maxX,6)
                XCTAssertEqual(iconRect.midY,textRect.midY,accuracy:0.01)
                let local = try XCTUnwrap(descendants(view).compactMap { $0 as? NSButton }.first {
                    $0.accessibilityIdentifier() == "sftp-local-\(side)" })
                XCTAssertNotNil(local.target); XCTAssertNotNil(local.action)
            }
        }
    }
    func testFileEmptyTextBelongsBelowTheTableHeader() throws {
        let view = SftpView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))
        for _ in 0..<5 { view.layoutSubtreeIfNeeded() }
        let label = try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == "sftp-file-empty-0" })
        let table = try XCTUnwrap(descendants(view).compactMap { $0 as? NSTableView }.first)
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        let parent = try XCTUnwrap(label.superview)
        let content = parent.convert(scroll.bounds, from: scroll)
        let text = parent.convert(label.alignmentRect(forFrame: label.frame), from: label.superview)
        XCTAssertEqual(content.maxY-text.maxY, 32+22, accuracy: 0.5)
        XCTAssertEqual(table.headerView?.frame.height, 32)
        XCTAssertFalse(label.superview === scroll)
    }
    func testHostSelectionTracksVaultChangesWithoutResettingItsFilter() throws {
        let view = SftpView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))
        let host = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(host) }
        let id = String(cString: hb_obj_id(host))
        defer { _ = hb_vault_delete(Vault.shared.vault, id) }
        for (key, value) in ["name": "live empty fixture", "address": "fixture.invalid", "user": "tester", "proto": "ssh"] {
            hb_obj_set_str(host, key, value)
        }
        func settleChanges(_ expected: Int) {
            let deadline = Date(timeIntervalSinceNow: 2)
            repeat {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
                for _ in 0..<5 { view.layoutSubtreeIfNeeded() }
            } while buttons().count != expected && Date() < deadline
        }
        func buttons() -> [NSButton] {
            descendants(view).compactMap { $0 as? NSButton }.filter { $0.identifier?.rawValue == id }
        }
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, host), HB_OK); settleChanges(2)
        XCTAssertEqual(buttons().count, 2)
        let filter = try XCTUnwrap(descendants(view).compactMap { $0 as? NSTextField }.first {
            $0.accessibilityIdentifier() == "sftp-selfilter-1" })
        filter.stringValue = "hidden"
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(filter.action), to: filter.target, from: filter))
        settleChanges(1); XCTAssertEqual(buttons().count, 1)
        hb_obj_set_str(host, "name", "hidden renamed fixture")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, host), HB_OK); settleChanges(2)
        XCTAssertEqual(buttons().count, 2)
        XCTAssertEqual(filter.stringValue, "hidden")
        for button in buttons() {
            let list = try XCTUnwrap(button.superview)
            XCTAssertEqual(button.frame.minX, 6, accuracy: 0.5)
            XCTAssertEqual(list.bounds.width-button.frame.maxX, 6, accuracy: 0.5)
            XCTAssertNotNil(button.target); XCTAssertNotNil(button.action)
        }
        hb_obj_set_str(host, "proto", "vnc")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, host), HB_OK); settleChanges(0)
        XCTAssertTrue(buttons().isEmpty)
        hb_obj_set_str(host, "proto", "ssh")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, host), HB_OK); settleChanges(2)
        XCTAssertEqual(buttons().count, 2)
        XCTAssertEqual(hb_vault_delete(Vault.shared.vault, id), HB_OK); settleChanges(0)
        XCTAssertTrue(buttons().isEmpty)
    }
}
