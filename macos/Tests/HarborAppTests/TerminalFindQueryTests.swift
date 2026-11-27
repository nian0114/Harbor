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
}
