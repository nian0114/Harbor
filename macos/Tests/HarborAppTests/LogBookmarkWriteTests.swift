import AppKit
import SQLite3
import HarborKit
import XCTest
@testable import Harbor

final class LogBookmarkWriteTests: XCTestCase {
    private func views(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views)
    }

    func testRejectedBookmarkWritesKeepFilteredRowsAndAllowRetry() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["HARBOR_DATA_DIR"] != nil && env["HARBOR_DEK_FILE"] == "1",
                          "Requires an isolated test Vault")
        let directory = Vault.shared.dataDir
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        func sql(_ statement: String) {
            XCTAssertEqual(sqlite3_exec(db, statement, nil, nil, nil), SQLITE_OK)
        }
        func saved(_ id: Int64) -> Bool {
            var statement: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT saved FROM logs WHERE id=?", -1, &statement, nil), SQLITE_OK)
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, id)
            XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
            return sqlite3_column_int(statement, 0) != 0
        }
        for initiallySaved in [false, true] {
            let name = "bookmark-write-" + UUID().uuidString
            sql("INSERT INTO logs(ts,host,proto,result,saved) VALUES(1,'\(name)','SSH','ok',\(initiallySaved ? 1 : 0))")
            let id = sqlite3_last_insert_rowid(db)
            defer {
                sql("DROP TRIGGER IF EXISTS deny_bookmark_write")
                sql("DELETE FROM logs WHERE id=\(id)")
            }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let page = LogsPage(frame: window.contentView!.bounds)
            window.contentView = page
            defer { window.close() }
            page.layoutSubtreeIfNeeded()
            let search = try XCTUnwrap(views(page).first { $0.accessibilityIdentifier() == "logs-search" } as? NSTextField)
            search.stringValue = name
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: search)
            if initiallySaved {
                let filter = try XCTUnwrap(views(page).first { $0.accessibilityIdentifier() == "logs-saved" } as? HBtn)
                filter.performClick(nil)
            }
            let table = try XCTUnwrap(views(page).compactMap { $0 as? NSTableView }.first)
            let column = try XCTUnwrap(table.tableColumn(withIdentifier: .init("saved")))
            func clickBookmark() throws {
                let cell = try XCTUnwrap(page.tableView(table, viewFor: column, row: 0))
                let button = try XCTUnwrap(views(cell).compactMap { $0 as? VIconBtn }.first)
                XCTAssertEqual(button.bmOn, saved(id))
                button.performClick(nil)
            }
            XCTAssertEqual(page.numberOfRows(in: table), 1)
            sql("CREATE TRIGGER deny_bookmark_write BEFORE UPDATE OF saved ON logs WHEN OLD.id=\(id) BEGIN SELECT RAISE(ABORT,'denied'); END")
            try clickBookmark()
            XCTAssertEqual(saved(id), initiallySaved)
            XCTAssertEqual(page.numberOfRows(in: table), 1)
            XCTAssertEqual(search.stringValue, name)
            let toast = try XCTUnwrap(views(window.contentView!).compactMap { $0 as? SftpToast }.last)
            XCTAssertEqual(toast.kind, .err)
            XCTAssertEqual(toast.devState["body"] as? String, L("更新日志书签失败，请重试"))
            sql("DROP TRIGGER deny_bookmark_write")
            try clickBookmark()
            XCTAssertEqual(saved(id), !initiallySaved)
            XCTAssertEqual(page.numberOfRows(in: table), initiallySaved ? 0 : 1)
            XCTAssertEqual(search.stringValue, name)
        }
    }
}
