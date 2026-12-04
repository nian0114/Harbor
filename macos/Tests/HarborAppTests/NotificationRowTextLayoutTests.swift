import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class NotificationRowTextLayoutTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func rect(_ view: NSView, in parent: NSView) -> NSRect {
        let r = parent.convert(view.alignmentRect(forFrame: view.frame), from: view.superview)
        return NSRect(x: r.minX, y: parent.isFlipped ? r.minY : parent.bounds.maxY-r.maxY, width: r.width, height: r.height)
    }
    private func fixture(_ messages: [(String, String)], _ body: (NotifyPanel, [NotifRow]) throws -> Void) throws {
        let center = NotifyCenter(system: NoopSystemNotifier())
        for (title, text) in messages { center.post(kind: "info", title: title, body: text, targetID: nil) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let panel = NotifyPanel(center: center); window.contentView!.addSubview(panel)
        panel.frame.size = panel.fittedSize(width: 380, maximumHeight: 480)
        for _ in 0..<3 { panel.layoutSubtreeIfNeeded() }
        try body(panel, all(panel).compactMap { $0 as? NotifRow })
    }
    private func field(_ id: String, in row: NotifRow) throws -> NSTextField {
        try XCTUnwrap(all(row).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == id })
    }
    func testLongTitleWrapsAndBodyKeepsFractionalLineBoxesThroughTheTimeLabel() throws {
        try fixture([(String(repeating: "Long notification title ", count: 4), String(repeating: "Notification wrapping words ", count: 12))]) { panel, rows in
            let row = try XCTUnwrap(rows.first)
            let title = try field("notif-row-title", in: row), body = try field("notif-row-body", in: row), time = try field("notif-row-time", in: row)
            XCTAssertEqual(title.lineBreakMode, .byWordWrapping)
            XCTAssertEqual(title.maximumNumberOfLines, 0)
            XCTAssertEqual(rect(title, in: row), NSRect(x: 50, y: 10, width: 302, height: 30))
            XCTAssertEqual(rect(body, in: row), NSRect(x: 50, y: 42, width: 302, height: 139.125))
            XCTAssertEqual(rect(time, in: row), NSRect(x: 50, y: 184.125, width: 302, height: 13))
            XCTAssertEqual(row.bounds.height, 207.125)
            // Native clip viewports align to physical pixels: only the outer
            // popup rounds up; all text/row geometry remains fractional.
            XCTAssertEqual(panel.bounds.height, 269)
            let font = try XCTUnwrap(title.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            XCTAssertEqual((CTFontCopyVariation(font) as? [NSNumber: NSNumber])?[NSNumber(value: 0x77676874)]?.doubleValue, 600)
        }
    }
    func testShortRowsUseTheirNaturalTextColumnAndAccumulateSubpixelHeights() throws {
        try fixture((0..<3).map { ("Notice \($0)", "Retained notification body") }) { panel, rows in
            XCTAssertEqual(rows.count, 3)
            for (index, row) in rows.enumerated() {
                XCTAssertEqual(rect(row, in: panel).minY, 52+CGFloat(index)*70.390625)
                XCTAssertEqual(row.bounds.height, 70.390625)
                let body = try field("notif-row-body", in: row), time = try field("notif-row-time", in: row)
                XCTAssertEqual(rect(body, in: row).width, 148.265625, accuracy: 1.0/64)
                XCTAssertEqual(rect(body, in: row).height, 17.390625)
                XCTAssertEqual(rect(time, in: row).minY, 47.390625)
                XCTAssertEqual(rect(time, in: row).height, 13)
            }
            XCTAssertEqual(panel.bounds.height, 273)
        }
    }
    func testWhitespaceLayoutKeepsTheOriginalAccessibleTextAndEmptyMessagesFitTheIcon() throws {
        let title = "Notice   with\nspaces", body = "First   line\nsecond\tpart\u{a0}joined"
        try fixture([(title, body)]) { _, rows in
            let row = try XCTUnwrap(rows.first)
            XCTAssertEqual(try field("notif-row-title", in: row).stringValue, title)
            XCTAssertEqual(try field("notif-row-body", in: row).stringValue, body)
            XCTAssertEqual(row.bounds.height, 70.390625)
        }
        try fixture([("", "")]) { _, rows in
            let row = try XCTUnwrap(rows.first)
            XCTAssertEqual(row.bounds.height, 50)
            XCTAssertEqual(rect(try field("notif-row-title", in: row), in: row).height, 0)
            XCTAssertEqual(rect(try field("notif-row-body", in: row), in: row).height, 0)
            XCTAssertEqual(rect(try field("notif-row-time", in: row), in: row).minY, 13)
        }
    }
    func testCJKAndEmojiRetainTheirActualFallbackFonts() throws {
        let title = "\u{4f1a}\u{8bdd}\u{4efb}\u{52a1}\u{5b8c}\u{6210}"
        let body = "\u{90e8}\u{7f72} Deploy \u{2705} \u{1f680}"
        try fixture([(title, body)]) { _, rows in
            let row = try XCTUnwrap(rows.first)
            XCTAssertEqual(rect(try field("notif-row-title", in: row), in: row).height, 17)
            let label = try field("notif-row-body", in: row)
            let line = CTLineCreateWithAttributedString(label.attributedStringValue)
            let names = (CTLineGetGlyphRuns(line) as NSArray).map { value -> String in
                let attrs = CTRunGetAttributes(value as! CTRun) as NSDictionary
                return CTFontCopyPostScriptName(attrs[kCTFontAttributeName] as! CTFont) as String
            }
            XCTAssertTrue(names.contains("PingFangSC-Regular"))
            XCTAssertTrue(names.contains("AppleColorEmoji"))
            XCTAssertEqual(label.textColor, Theme.text2.color)
        }
    }
    func testLongCJKTitleAndPunctuationKeepTheReferenceWrap() throws {
        // Fixtures are source text, not translated UI catalog entries.
        let title = Array(repeating: "\u{4f1a}\u{8bdd}\u{4efb}\u{52a1}\u{5b8c}\u{6210} \u{b7} \u{751f}\u{4ea7}\u{6570}\u{636e}\u{5e93}", count: 4).joined(separator: " ")
        let body = String(repeating: "\u{8fdc}\u{7a0b}\u{4efb}\u{52a1}\u{5df2}\u{5b8c}\u{6210}\u{ff0c}\u{53ef}\u{4ee5}\u{8fdb}\u{884c}\u{4e0b}\u{4e00}\u{6b65}\u{4e86}\u{3002}", count: 8)
        try fixture([(title, body)]) { _, rows in
            let row = try XCTUnwrap(rows.first)
            XCTAssertEqual(row.bounds.height, 176.34375)
            let title = try field("notif-row-title", in: row), body = try field("notif-row-body", in: row)
            XCTAssertEqual(rect(title, in: row).height, 34)
            XCTAssertEqual(rect(body, in: row).height, 104.34375)
            XCTAssertEqual(rect(body, in: row).width, 302)
        }
    }
    func testMixedScriptsKeepTheirNaturalColumnWithoutWideSymbolFallback() throws {
        try fixture([("\u{4efb}\u{52a1}\u{5b8c}\u{6210} \u{b7} prod-db-01", "\u{90e8}\u{7f72}\u{5b8c}\u{6210} Deploy succeeded \u{b7} \u{72b6}\u{6001} 0 \u{b7} \u{2705} Ready \u{1f680}")]) { _, rows in
            let row = try XCTUnwrap(rows.first)
            XCTAssertEqual(row.bounds.height, 72.390625)
            let title = try field("notif-row-title", in: row), body = try field("notif-row-body", in: row)
            XCTAssertEqual(rect(title, in: row).height, 17)
            XCTAssertEqual(rect(body, in: row).height, 17.390625)
            XCTAssertEqual(rect(body, in: row).width, 283.421875)
        }
    }
}
