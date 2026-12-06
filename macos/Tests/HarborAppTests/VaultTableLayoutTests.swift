import AppKit
import XCTest
@testable import Harbor

private final class VaultTableFixture: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { 1 }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        column?.identifier.rawValue == "host"
            ? KnownHostListCell(host: "example.invalid")
            : NSTextField(labelWithString: "Fixture")
    }
}

final class VaultTableLayoutTests: XCTestCase {
    func testCardCellsOccupyTheirColumnsWithoutExtraOuterRowPadding() throws {
        let fixture = VaultTableFixture()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 300),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let card = VTableCard()
        let titles = ["Host", "Key type", "指纹 (SHA256)", "添加时间", ""]
        for (index, name) in ["host", "type", "fingerprint", "date", "actions"].enumerated() {
            let column = NSTableColumn(identifier: .init(name))
            column.headerCell = TableHeadCell(textCell: titles[index])
            column.minWidth = 0; column.resizingMask = []
            card.table.addTableColumn(column)
        }
        card.table.dataSource = fixture; card.table.delegate = fixture
        card.sizeColumns = { [weak card] width in
            guard let card else { return }
            let widths = [width * 0.28, (width * 0.72 - 92) / 3,
                          (width * 0.72 - 92) / 3, (width * 0.72 - 92) / 3, 92]
            for (column, value) in zip(card.table.tableColumns, widths) { column.width = value }
        }
        window.contentView!.addSubview(card)
        card.table.reloadData()
        card.setRows(1, emptyText: "")
        card.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        for width: CGFloat in [1164, 420, 804, 1164] {
            card.frame = NSRect(x: 18, y: 20, width: width, height: 90)
            card.needsLayout = true; window.contentView!.layoutSubtreeIfNeeded()
            card.table.tile()
            XCTAssertEqual(card.table.selectedRow, 0)
            let header = try XCTUnwrap(card.table.headerView)
            let headerFrame = header.convert(header.bounds, to: card.contentSurface)
            XCTAssertEqual(card.scroll.frame.height, card.contentSurface.bounds.height, accuracy: 0.5)
            XCTAssertLessThanOrEqual(headerFrame.maxY, card.contentSurface.bounds.maxY + 0.5)
            if width == 420 { XCTAssertGreaterThan(header.frame.height, 39.5) }
            else { XCTAssertEqual(header.frame.height, 39.5, accuracy: 0.5) }
            let first = try XCTUnwrap(card.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? KnownHostListCell)
            first.layoutSubtreeIfNeeded()
            let last = try XCTUnwrap(card.table.view(atColumn: 4, row: 0, makeIfNecessary: true))
            let firstFrame = first.convert(first.bounds, to: card.table)
            let lastFrame = last.convert(last.bounds, to: card.table)
            XCTAssertEqual(firstFrame.minX, card.table.rect(ofColumn: 0).minX, accuracy: 0.5)
            XCTAssertEqual(lastFrame.maxX, card.table.rect(ofColumn: 4).maxX, accuracy: 0.5)
            let title = first.convert(first.label.alignmentRect(forFrame: first.label.frame), to: card.table)
            XCTAssertEqual(title.minX - firstFrame.minX, 48, accuracy: 0.5)
        }
        withExtendedLifetime(fixture) {}
    }
}
