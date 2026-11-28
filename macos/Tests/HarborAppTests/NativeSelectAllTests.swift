import AppKit
import XCTest
@testable import Harbor

final class NativeSelectAllTests: XCTestCase {
    private final class Rows: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        func numberOfRows(in tableView: NSTableView) -> Int { 5 }
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let cell = SftpFileCell(); cell.l.stringValue = "row \(row)"; return cell
        }
    }
    func testMenuSelectionReachesActualFileTableInsteadOfTerminalFallback() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 250), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let table = SftpTable(frame: window.contentView!.bounds)
        let rows = Rows(); table.dataSource = rows
        table.addTableColumn(NSTableColumn(identifier: .init("name")))
        table.allowsMultipleSelection = true
        window.contentView!.addSubview(table); table.reloadData()
        table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        XCTAssertTrue(window.makeFirstResponder(table))
        XCTAssertTrue(selectAllInNativeEditor(window))
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(0..<5))
        withExtendedLifetime(rows) {}
    }
    func testOrdinaryFileRowClickClaimsKeyboardFocus() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 250), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let table = SftpTable(frame: window.contentView!.bounds), rows = Rows()
        table.dataSource = rows; table.delegate = rows; table.headerView = nil
        table.addTableColumn(NSTableColumn(identifier: .init("name"))); table.rowHeight = 33
        table.selectionHighlightStyle = .none; table.allowsMultipleSelection = true
        window.contentView!.addSubview(table); table.reloadData(); window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil); window.contentView!.layoutSubtreeIfNeeded()
        let point = table.convert(NSPoint(x: 60, y: 49), to: nil)
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0.001,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0)!
        NSApp.postEvent(up, atStart: true); window.sendEvent(down)
        if let release = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) { window.sendEvent(release) }
        XCTAssertTrue(window.firstResponder === table)
        XCTAssertTrue(selectAllInNativeEditor(window)); XCTAssertEqual(table.numberOfSelectedRows, 5)
        withExtendedLifetime(rows) {}
    }
    func testMenuSelectionUsesSheetFieldEditorAndLeavesOtherRespondersForFallback() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 250), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let field = NSTextField(string: "new-folder"); field.frame = NSRect(x: 20, y: 20, width: 200, height: 24)
        window.contentView!.addSubview(field); window.makeFirstResponder(field)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 2, length: 1))
        XCTAssertTrue(selectAllInNativeEditor(window))
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 10))
        window.makeFirstResponder(window.contentView)
        XCTAssertFalse(selectAllInNativeEditor(window)); XCTAssertFalse(selectAllInNativeEditor(nil))
    }
}
