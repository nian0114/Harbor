import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class ForwardTableLayoutTests: XCTestCase {
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    func testEmptyVaultShowsNoMatchesUntilSearchIsCleared() throws {
        _ = try XCTUnwrap(Vault.shared.vault)
        let page = ForwardPage(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        let search = try XCTUnwrap(descendants(page).compactMap { $0 as? VField }
            .first { $0.entry.accessibilityIdentifier() == "fwd-search" })
        let initial = L("还没有转发规则。点击「＋ 新建转发」创建第一条。")
        let noMatches = L("无匹配规则")
        func messages() -> [String] {
            descendants(page).compactMap { ($0 as? NSTextField)?.stringValue }
                .filter { $0 == initial || $0 == noMatches }
        }
        XCTAssertEqual(messages(), [initial])
        for (query, expected) in [("???", noMatches), ("   ", initial), ("xyz", noMatches), ("", initial)] {
            search.stringValue = query
            search.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search.entry))
            XCTAssertEqual(messages(), [expected])
        }
    }

    func testHeadersEndpointsAndActionsUseProportionedColumnsThroughRealWindowResizing() throws {
        let vault = try XCTUnwrap(Vault.shared.vault)
        let rule = try XCTUnwrap(hb_obj_new("forward")); defer { hb_obj_free(rule) }
        hb_obj_set_str(rule, "kind", "local"); hb_obj_set_str(rule, "bind_addr", "127.0.0.1")
        hb_obj_set_int(rule, "bind_port", 23456); hb_obj_set_str(rule, "dest_addr", "legacy.internal")
        hb_obj_set_int(rule, "dest_port", 3306)
        XCTAssertEqual(hb_vault_put(vault, rule), HB_OK)
        defer { Vault.shared.delete(String(cString: hb_obj_id(rule))) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let page = ForwardPage(frame: window.contentView!.bounds)
        page.autoresizingMask = [.width, .height]; window.contentView!.addSubview(page)
        for width: CGFloat in [1400, 838, 640, 900, 1400] {
            window.setContentSize(NSSize(width: width, height: 700))
            for _ in 0..<5 { window.contentView!.layoutSubtreeIfNeeded() }
            let fields = descendants(page).compactMap { $0 as? NSTextField }
            let titles = [L("类型"), L("监听"), L("目标"), L("经由 SSH 主机"), L("流量"), L("状态")]
            let headers = try titles.map { text in try XCTUnwrap(fields.first { $0.stringValue == text }) }
            XCTAssertEqual(headers[3].maximumNumberOfLines, 0)
            XCTAssertEqual(headers[3].lineBreakMode, .byWordWrapping)
            XCTAssertFalse(headers[3].cell?.usesSingleLineMode ?? true)
            let widths = headers.map { $0.alignmentRect(forFrame: $0.frame).width }
            let table = try XCTUnwrap(descendants(page).compactMap { $0 as? ForwardTableRow }.first { $0.isHeader })
            let expected = ForwardTableRow.columnWidths(table.bounds.width)
            for (value,column) in zip(widths,expected) { XCTAssertEqual(value,max(0,column-28),accuracy:0.5) }
            let heights = zip(titles, widths).map { title, width in
                TableHeaderTypography.layout(title, width: width).size.height
            }
            let tallest = try XCTUnwrap(heights.max())
            XCTAssertEqual(table.bounds.height, tallest + 22.5, accuracy: 0.5)
            XCTAssertEqual(headers[3].frame.height, heights[3], accuracy: 0.5)
            let singleLine = TableHeaderTypography.size(titles[3]).height
            if width == 838 { XCTAssertGreaterThan(heights[3], singleLine) }
            if width == 1400 { XCTAssertEqual(heights[3], singleLine) }
            XCTAssertGreaterThan(widths[2],widths[0])
            let dataRow = try XCTUnwrap(descendants(page).compactMap { $0 as? ForwardTableRow }.first { !$0.isHeader && $0.contents.count == 7 })
            XCTAssertEqual(dataRow.bounds.height, 48, accuracy: 0.5)
            XCTAssertEqual(dataRow.frame.minY, table.frame.maxY, accuracy: 0.5)
            XCTAssertFalse(dataRow.cells[6].layer?.masksToBounds ?? true)
            let actions = descendants(dataRow.cells[6]).compactMap { $0 as? NSControl }
            XCTAssertEqual(actions.count,3)
            for action in actions {
                let rect = action.convert(action.bounds,to:dataRow.cells[6])
                XCTAssertTrue(dataRow.cells[6].bounds.contains(rect))
            }
            let bind = try XCTUnwrap(fields.first { $0.stringValue == "127.0.0.1:23456" })
            XCTAssertEqual(bind.font?.pointSize, 12.5)
            XCTAssertEqual(bind.alignmentRect(forFrame: bind.frame).width, widths[1], accuracy: 0.5)
            let frame = bind.convert(bind.bounds, to: page)
            XCTAssertLessThanOrEqual(frame.maxX, width-18)
            XCTAssertEqual(window.contentView!.bounds.width, width, accuracy: 0.5)
        }
    }
}
