import AppKit
import CHarbor
import QuartzCore
import HarborKit
import XCTest
@testable import Harbor

final class SftpPageGeometryTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    func testActualWindowPagesAndPickerDocumentsKeepTheFractionalPaneWidth() throws {
        let reduced = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        defer { ViewEntrance.devReduceMotion = reduced }
        let window = MainWindow(); window.isReleasedWhenClosed = false; window.alphaValue = 0; window.orderBack(nil)
        defer { window.close() }
        let tab = window.sftpTab; window.selectTab(tab)
        let root = try XCTUnwrap(window.contentView)
        let states: [(SftpPane.State, SftpPane.State)] = [(.select, .select), (.conn, .select), (.select, .conn), (.browse, .browse)]
        for (left, right) in states {
            tab.sftp.panes[0].setState(left); tab.sftp.panes[1].setState(right)
            for width: CGFloat in [1400, 640, 901, 1400] {
                window.setContentSize(NSSize(width: width, height: 900))
                for _ in 0..<4 { root.layoutSubtreeIfNeeded() }
                // NSClipView settles its backing-aligned bounds at commit.
                // Assert the displayed geometry, not its pre-commit offset.
                root.displayIfNeeded(); CATransaction.flush()
                let expected = (width - 1) / 2
                for pane in tab.sftp.panes {
                    XCTAssertEqual(pane.container.bounds.width, expected, accuracy: 0.0001)
                    for page in pane.container.subviews {
                        XCTAssertEqual(page.frame.minX, 0)
                        XCTAssertEqual(page.frame.minY, 0)
                        XCTAssertEqual(page.frame.width, expected, accuracy: 0.0001, "\(width)/\(pane.side)/\(type(of: page))")
                        XCTAssertEqual(page.frame.height, pane.container.bounds.height, accuracy: 0.0001)
                    }
                    if pane.state == .select {
                        let picker = try XCTUnwrap(all(pane.container).compactMap { $0 as? SftpHostPicker }.first)
                        let document = try XCTUnwrap(picker.scroll.documentView)
                        XCTAssertEqual(document.bounds.width, expected, accuracy: 0.0001, "Native clip pixel alignment must not change logical row width")
                        XCTAssertEqual(picker.convert(document.bounds, from: document).minX, 0, accuracy: 0.0001)
                    }
                }
            }
        }
    }
    func testRelayoutKeepsTheRealPickerScrollPositionFocusAndTargets() throws {
        var ids: [String] = []
        defer { for id in ids { _ = hb_vault_delete(Vault.shared.vault, id) } }
        for index in 0..<30 {
            let host = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(host) }
            for (key, value) in ["name": "geometry-fixture-\(index)", "address": "fixture.invalid", "proto": "ssh", "user": "tester"] { hb_obj_set_str(host, key, value) }
            XCTAssertEqual(hb_vault_put(Vault.shared.vault, host), HB_OK)
            ids.append(String(cString: hb_obj_id(host)))
        }
        let window = MainWindow(); window.isReleasedWhenClosed = false; window.alphaValue = 0; window.orderBack(nil)
        defer { window.close() }
        window.setContentSize(NSSize(width: 1400, height: 900)); window.selectTab(window.sftpTab)
        let root = try XCTUnwrap(window.contentView)
        // Let the real Vault change notifications finish before exercising a
        // resize. Record refresh itself has a separate scroll-reset contract.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2)); root.layoutSubtreeIfNeeded()
        let picker = try XCTUnwrap(all(window.sftpTab.sftp.panes[1].container).compactMap { $0 as? SftpHostPicker }.first)
        XCTAssertEqual(picker.visibleTargets.count, 31)
        let document = try XCTUnwrap(picker.scroll.documentView)
        let row = try XCTUnwrap(document.subviews.compactMap { $0 as? SftpHostRow }.dropFirst(8).first)
        var selections = 0; picker.onPick = { _ in selections += 1 }
        XCTAssertTrue(window.makeFirstResponder(row))
        picker.scroll.contentView.scroll(to: NSPoint(x: picker.scroll.contentView.frame.minX, y: 128))
        picker.scroll.reflectScrolledClipView(picker.scroll.contentView)
        let offset = picker.scroll.contentView.bounds.minY
        XCTAssertGreaterThan(offset, 0)
        for width: CGFloat in [901, 1400, 640, 1400] {
            window.setContentSize(NSSize(width: width, height: 900))
            for _ in 0..<4 { root.layoutSubtreeIfNeeded() }
            root.displayIfNeeded(); CATransaction.flush()
            XCTAssertEqual(picker.scroll.contentView.bounds.minY, offset, accuracy: 0.001)
            XCTAssertEqual(picker.convert(document.bounds, from: document).minX, 0, accuracy: 0.0001)
            XCTAssertTrue(window.firstResponder === row)
            XCTAssertTrue(row.superview === document)
            XCTAssertEqual(picker.visibleTargets.count, 31); XCTAssertEqual(selections, 0)
        }
    }
}
