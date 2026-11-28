import AppKit
import XCTest
@testable import Harbor

final class NativeSelectAllTests: XCTestCase {
    private final class Rows: NSObject, NSTableViewDataSource {
        func numberOfRows(in tableView: NSTableView) -> Int { 5 }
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
