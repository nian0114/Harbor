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
        for name in ["host", "type", "fingerprint", "date", "actions"] {
            let column = NSTableColumn(identifier: .init(name))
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
        card.setRows(1, emptyText: "")
        for width: CGFloat in [1164, 804] {
            card.frame = NSRect(x: 18, y: 20, width: width, height: 90)
            card.needsLayout = true; window.contentView!.layoutSubtreeIfNeeded()
            card.table.reloadData(); card.table.tile()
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
