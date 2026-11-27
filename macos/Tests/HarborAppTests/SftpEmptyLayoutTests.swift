import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class SftpEmptyLayoutTests: XCTestCase {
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
    func testSelectionHintFollowsTheHostListAndWrapsInsideTheScrollDocument() throws {
        let view = SftpView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))
        for size in [NSSize(width: 1400, height: 900), NSSize(width: 640, height: 300), NSSize(width: 1400, height: 900)] {
            view.setFrameSize(size)
            for _ in 0..<6 { view.needsLayout = true; view.layoutSubtreeIfNeeded() }
            for side in 0..<2 {
                let hint = try XCTUnwrap(descendants(view).compactMap { $0 as? NSTextField }.first {
                    $0.accessibilityIdentifier() == "sftp-selection-hint-\(side)" })
                let list = try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == "sftp-hostlist-\(side)" })
                let scroll = try XCTUnwrap(hint.enclosingScrollView)
                let doc = try XCTUnwrap(scroll.documentView)
                XCTAssertTrue(list.enclosingScrollView === scroll)
                let text = doc.convert(hint.alignmentRect(forFrame: hint.frame), from: hint.superview)
                let hosts = doc.convert(list.bounds, from: list)
                XCTAssertEqual(text.minY-hosts.maxY, 20, accuracy: 0.5)
                XCTAssertEqual(doc.bounds.height-text.maxY, 20, accuracy: 0.5)
                XCTAssertEqual(text.width, doc.bounds.width-40, accuracy: 0.5)
                XCTAssertEqual(hint.font?.pointSize, 14)
                let required = hint.attributedStringValue.boundingRect(with: NSSize(width: text.width,
                    height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
                XCTAssertGreaterThanOrEqual(hint.frame.height, ceil(required)-1)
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
            XCTAssertEqual(button.frame.minX, 14, accuracy: 0.5)
            XCTAssertEqual(list.bounds.width-button.frame.maxX, 14, accuracy: 0.5)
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
