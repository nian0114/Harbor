import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class HostMetadataTests:XCTestCase {
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testHostCardsRenderLabelsAndColorAndListHasSeparateActions() throws {
        var host = HostRec(id:""); host.name = UUID().uuidString; host.proto = "local"; host.os = "local"
        host.tags = ["production"]; host.color = "purple"
        let page = HostsPage(frame:NSRect(x:0,y:0,width:1000,height:700))
        host.id = hb_obj_id(try XCTUnwrap(page.store.apply(host))).str
        defer { Vault.shared.delete(host.id) }
        let card = HostCard(frame:NSRect(x:0,y:0,width:500,height:66)); card.host = host
        XCTAssertTrue(all(card).compactMap { $0 as? HostTagLabel }.contains { $0.stringValue == "production" && !$0.isHidden })
        XCTAssertEqual(all(card).compactMap { $0 as? HostColorDot }.first?.isHidden,false)
        page.reload(); page.devSearch(host.name); page.devMode(list:true)
        let table = try XCTUnwrap(all(page).compactMap { $0 as? NSTableView }.first)
        let action = try XCTUnwrap(page.tableView(table,viewFor:table.tableColumns.last,row:0))
        XCTAssertNotNil(all(action).first { $0.accessibilityIdentifier() == "host-edit-"+host.id })
        XCTAssertNotNil(all(action).first { $0.accessibilityIdentifier() == "host-trash-"+host.id })
        let labels = try XCTUnwrap(page.tableView(table,viewFor:table.tableColumns[4],row:0) as? HostListCell)
        XCTAssertTrue(labels.label.stringValue.contains("production"))
    }

    func testGroupTagFitsTheColumnAndResetsWhenReused() throws {
        let cell = HostListCell(column: NSUserInterfaceItemIdentifier("group"))
        cell.frame = NSRect(x: 0, y: 0, width: 150, height: 48)
        cell.configure("prod")
        cell.layoutSubtreeIfNeeded()
        let tag = try XCTUnwrap(cell.label as? HostTagLabel)
        XCTAssertTrue(tag.isInline)
        XCTAssertEqual(tag.frame.size, tag.intrinsicContentSize)
        XCTAssertEqual(tag.frame.midY, cell.bounds.midY)

        cell.frame.size.width = 72
        cell.configure("production · staging")
        cell.layoutSubtreeIfNeeded()
        XCTAssertEqual(tag.frame.width, 44)
        XCTAssertEqual(tag.toolTip, "production · staging")
        XCTAssertEqual(tag.accessibilityIdentifier(), "host-cell-text")
        cell.configure("—", dim: true)
        XCTAssertNil(tag.superview)
        XCTAssertFalse(cell.label is HostTagLabel)
        XCTAssertEqual(cell.label.stringValue, "—")
        cell.configure("prod")
        XCTAssertTrue(cell.label is HostTagLabel)
        XCTAssertEqual(cell.subviews.count, 1)
    }

}
