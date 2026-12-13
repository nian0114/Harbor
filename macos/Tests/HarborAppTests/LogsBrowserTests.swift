import AppKit
import SQLite3
import HarborKit
import XCTest
@testable import Harbor

final class LogsBrowserTests: XCTestCase {
    private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

    func testResultAndReasonUseActiveLanguage() throws {
        let saved = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        defer { Lang.apply(saved.0.rawValue, preferredLanguages:[saved.1], enTable:saved.2) }
        let root = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let app = try XCTUnwrap(Bundle(url:root.appendingPathComponent("Harbor.app")))
        var labels = Set<String>()
        for locale in ["zh_CN","en","zh_CN"] {
            Lang.apply(locale,bundle:app)
            let label = L("认证失败")
            labels.insert(label)
            XCTAssertEqual(LogFormat.reason("auth_failed",result:"error"),label)
            XCTAssertEqual(LogFormat.displayResult("error",reason:"auth_failed",durationS:1).0,label)
            XCTAssertTrue(LogFormat.matches(query:"server user SSH "+label,user:"user",host:"server",
                                            proto:"SSH",result:"error",reason:"auth_failed",durationS:1))
            XCTAssertEqual(LogFormat.reason("custom detail",result:"error"),"custom detail")
        }
        XCTAssertEqual(labels.count,2)
    }

    func testSixColumnsKeepAllLegacyRecordsAndFilterWithoutBookmarks() throws {
        try checkLogBrowser(prefixForCapture:"logs-")
    }

    func testEnglishLogBrowser() throws {
        let saved = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        defer { Lang.apply(saved.0.rawValue, preferredLanguages:[saved.1], enTable:saved.2) }
        let root = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        Lang.apply("en",bundle:try XCTUnwrap(Bundle(url:root.appendingPathComponent("Harbor.app"))))
        try checkLogBrowser(prefixForCapture:"logs-en-")
    }

    private func checkLogBrowser(prefixForCapture:String) throws {
        _ = NSApplication.shared
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["HARBOR_DATA_DIR"] != nil && env["HARBOR_DEK_FILE"] == "1",
                          "Requires an isolated test Vault")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(Vault.shared.dataDir.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        func sql(_ statement: String) {
            XCTAssertEqual(sqlite3_exec(db, statement, nil, nil, nil), SQLITE_OK)
        }
        let prefix = "logs-six-columns-" + UUID().uuidString
        sql("INSERT INTO logs(ts,host,user,proto,result,saved) VALUES(1,'\(prefix)-old','fixture','SSH','ok',1),(2,'\(prefix)-new','fixture','RDP','auth_failed',0)")
        defer { sql("DELETE FROM logs WHERE host LIKE '\(prefix)%'") }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 848),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let page = LogsPage(frame: window.contentView!.bounds); window.contentView = page
        let table = try XCTUnwrap(views(page).compactMap { $0 as? NSTableView }.first)
        let search = try XCTUnwrap(views(page).first { $0.accessibilityIdentifier() == "logs-search" } as? NSTextField)
        func filter(_ text: String) {
            search.stringValue = text
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: search)
        }
        func hosts() throws -> [String] {
            let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(page.devState.utf8)) as? [[String: Any]])
            XCTAssertTrue(rows.allSatisfy { $0["saved"] == nil })
            return rows.compactMap { $0["host"] as? String }
        }
        filter(prefix)
        XCTAssertEqual(table.tableColumns.map { $0.identifier.rawValue }, ["date", "user", "host", "proto", "result", "dur"])
        XCTAssertEqual(try hosts(), [prefix+"-new", prefix+"-old"])
        XCTAssertFalse(views(page).contains { ["logs-saved", "log-saved"].contains($0.accessibilityIdentifier() ?? "") })
        window.orderFront(nil)
        let header = try XCTUnwrap(table.headerView)
        try ThemeCapture.run(in:window,widths:[1200,600]) { name in
            XCTAssertEqual(table.tableColumns.count,6)
            XCTAssertEqual(page.numberOfRows(in:table),2)
            XCTAssertTrue(table.tableColumns.allSatisfy { $0.width > 0 })
            XCTAssertGreaterThanOrEqual(table.tableColumns[0].width,164)
            XCTAssertEqual(page.tableView(table,viewFor:table.tableColumns[2],row:0)?.toolTip,prefix+"-new")
            try ThemeCapture.snapshot(page,name:prefixForCapture+name)
            XCTAssertTrue(header.accessibilityPerformPress())
            XCTAssertEqual(try hosts(), [prefix+"-old", prefix+"-new"])
            XCTAssertTrue(header.accessibilityPerformPress())
            XCTAssertEqual(try hosts(), [prefix+"-new", prefix+"-old"])
            let result = try XCTUnwrap(page.tableView(table,viewFor:table.tableColumns[4],row:0))
            let pill = try XCTUnwrap(views(result).compactMap { $0 as? VPill }.first)
            result.frame = NSRect(x:0,y:0,width:table.tableColumns[4].width,height:table.rowHeight)
            result.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(pill.frame.maxX,result.bounds.maxX,name)
            let failure = LogFormat.reason("",result:"auth_failed")
            XCTAssertEqual(pill.toolTip,failure)
            let label = try XCTUnwrap(views(pill).compactMap { $0 as? NSTextField }.first)
            let expected = Lang.activeCode == "en" ? LogFormat.result("error",durationS:0).0 : failure
            XCTAssertEqual(label.stringValue,expected)
            XCTAssertGreaterThanOrEqual(pill.bounds.width,pill.intrinsicContentSize.width)
            result.setFrameSize(.init(width:240,height:table.rowHeight))
            result.layoutSubtreeIfNeeded()
            XCTAssertEqual(label.stringValue,failure)
            XCTAssertEqual(pill.toolTip,failure)
            filter("  "+prefix.uppercased()+"-NEW FIXTURE rdp "+failure+"  ")
            XCTAssertEqual(try hosts(), [prefix+"-new"])
            filter(prefix+"-old fixture SSH "+LogFormat.result("ok",durationS:0).0)
            XCTAssertEqual(try hosts(), [prefix+"-old"])
            filter(prefix)
        }
        for width: CGFloat in [1200, 600, 1200] {
            window.setContentSize(NSSize(width: width, height: 848))
            for _ in 0..<5 { page.needsLayout = true; page.layoutSubtreeIfNeeded() }
            XCTAssertEqual(page.numberOfRows(in: table), 2)
            XCTAssertTrue(table.tableColumns.allSatisfy { $0.width >= 0 })
            XCTAssertEqual(search.stringValue, prefix)
        }
        filter(prefix+"-old"); XCTAssertEqual(try hosts(), [prefix+"-old"])
        filter(prefix+"-new"); XCTAssertEqual(try hosts(), [prefix+"-new"])
        filter(prefix+"-missing"); XCTAssertEqual(page.numberOfRows(in: table), 0)
    }
}
