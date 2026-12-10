import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalFindQueryTests: XCTestCase {
    func testWhitespaceAndUnicodeLimitNeverSearchTruncatedPrefix() throws {
        let vt = try XCTUnwrap(hb_vt_new(3, 600, 0))
        defer { hb_vt_free(vt) }
        let terminal = TerminalView()
        terminal.extVt = vt
        defer { terminal.extVt = nil }
        let boundary = String(repeating: "a", count: 256)
        let output = boundary + "🙂\r\nHarbor     tail"
        output.withCString { hb_vt_feed(vt, $0, output.utf8.count) }
        XCTAssertEqual(terminal.findSet("  Harbor \n"), 1)
        XCTAssertEqual(terminal.findSet(" \t\n"), 0)
        XCTAssertEqual(terminal.findSet(boundary), 1)
        XCTAssertEqual(terminal.findSet(boundary + "b"), 0)
        XCTAssertEqual(terminal.findSet(boundary + "🙂"), 0)
        let bar = FindBar()
        bar.bind(terminal)
        bar.devSet(boundary + "🙂")
        XCTAssertNotEqual(bar.countText, "0/0")
        bar.devSet("Harbor")
        XCTAssertEqual(bar.countText, "1/1")
    }
    func testLongSearchDiscardsSupersededQueriesAndSurvivesRetiredVT() throws {
        let vt = try XCTUnwrap(hb_vt_new(24, 80, 2000))
        let output = String(repeating: "first-target\r\n", count: 1000) + "last-target"
        output.withCString { hb_vt_feed(vt, $0, output.utf8.count) }
        let terminal = TerminalView(); terminal.extVt = vt
        XCTAssertEqual(terminal.findSet("first-target"), 0, "Long history is scanned asynchronously")
        terminal.findSet("last-target")
        let deadline = Date(timeIntervalSinceNow: 3)
        while terminal.findCounts().1 != 1 && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        XCTAssertEqual(terminal.findCounts().1, 1)
        terminal.findSet("first-target")
        terminal.findClear(); terminal.extVt = nil
        hb_vt_free(vt)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(terminal.findCounts().1, 0)
    }

}
