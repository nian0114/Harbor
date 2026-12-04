import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SftpTargetTypographyTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    func testActualPickerKeepsNaturalLatinAndCJKLineBoxesWithoutCellPadding() throws {
        var ids: [String: String] = [:]
        defer { ids.values.forEach { Vault.shared.delete($0) } }
        for (key, name) in [("latin", "Generic destination"), ("cjk", "中文目标")] {
            let object = try XCTUnwrap(Vault.shared.newObj("host")); defer { hb_obj_free(object) }
            for (field, value) in ["name": name, "address": key + ".invalid", "proto": "ssh", "os": "generic"] {
                hb_obj_set_str(object, field, value)
            }
            XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
            ids[key] = hb_obj_id(object).str
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        var chosen: TransferTargetIntent.Target?
        let picker = SftpTargetPicker(names: ["notes.md"], sourceHostID: nil, window: window,
                                      choose: { chosen = $0 }, cancel: {})
        defer { picker.dismiss() }
        let root = try XCTUnwrap(window.attachedSheet?.contentView)
        for _ in 0..<5 { root.layoutSubtreeIfNeeded() }
        let scroll = try XCTUnwrap(all(root).compactMap { $0 as? SftpTargetScroll }.first)
        let document = try XCTUnwrap(scroll.documentView)
        let rows = document.subviews.compactMap { $0 as? HostItem }
        XCTAssertEqual(rows.count, 3)
        for key in ["latin", "cjk"] {
            let row = try XCTUnwrap(rows.first { $0.accessibilityIdentifier() == "sftp-target-" + ids[key]! })
            let labels = row.subviews.compactMap { $0 as? NSTextField }
            XCTAssertEqual(labels.count, 2)
            let title = try XCTUnwrap(labels.first), subtitle = try XCTUnwrap(labels.last)
            XCTAssertEqual(title.frame.height, key == "latin" ? 17 : 20)
            XCTAssertEqual(subtitle.frame.height, 20)
            XCTAssertEqual(title.frame.minX, 62)
            XCTAssertEqual(subtitle.frame.minX, 62)
            XCTAssertEqual(title.alignmentRectInsets.left, 0)
            XCTAssertEqual(subtitle.alignmentRectInsets.left, 0)
            XCTAssertEqual(title.frame.maxY, subtitle.frame.minY)
            XCTAssertEqual((title.frame.minY + subtitle.frame.maxY)/2, row.bounds.midY)
            XCTAssertEqual(row.frame.height, key == "latin" ? 58 : 60)
            XCTAssertEqual(title.font?.pointSize, 14)
            XCTAssertNotEqual(title.font?.fontName, ".AppleSystemUIFont")
            XCTAssertEqual(title.stringValue, key == "latin" ? "Generic destination" : "中文目标")
            XCTAssertEqual(subtitle.stringValue, L("SSH · SFTP 子系统"))
            if let shaped = subtitle as? WorkspaceChromeLabel {
                XCTAssertEqual(shaped.naturalWidth, 119.25, accuracy: 1/64)
            } else { XCTFail("The real subtitle must use its shaped line metrics") }
        }
        let sorted = rows.sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertEqual(sorted.first?.frame.minY, 10)
        XCTAssertEqual(document.frame.height - sorted.last!.frame.maxY, 10)
        for (previous, next) in zip(sorted, sorted.dropFirst()) {
            XCTAssertEqual(next.frame.minY - previous.frame.maxY, 10)
        }
        let frames = rows.map(\.frame)
        for width: CGFloat in [300, 640, 476] {
            scroll.setFrameSize(NSSize(width: width, height: scroll.frame.height)); scroll.tile()
            scroll.needsLayout = true; scroll.layoutSubtreeIfNeeded()
            for (row, frame) in zip(rows, frames) {
                row.layoutSubtreeIfNeeded()
                XCTAssertEqual(row.frame.height, frame.height)
                XCTAssertEqual(row.frame.minY, frame.minY)
                for label in row.subviews.compactMap({ $0 as? NSTextField }) {
                    XCTAssertEqual(label.frame.minX, 62)
                    XCTAssertEqual(label.frame.maxX, row.bounds.maxX - 12)
                }
            }
        }
        try XCTUnwrap(rows.first { $0.accessibilityIdentifier() == "sftp-target-" + ids["cjk"]! }).performClick(nil)
        let deadline = Date(timeIntervalSinceNow: 3)
        while chosen == nil && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(chosen, .ssh(ids["cjk"]!))
    }
}
