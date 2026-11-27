import AppKit
import XCTest
@testable import Harbor

final class TerminalScrollThumbTests: XCTestCase {
    func testThumbStaysInThePaddedViewportAndTracksHistoryDirection() throws {
        let bounds = NSRect(x: 0, y: 0, width: 800, height: 400)
        let bottom = try XCTUnwrap(TerminalView.scrollThumbRect(in: bounds, padding: 14, visibleRows: 20, scrollback: 100, offset: 0))
        let top = try XCTUnwrap(TerminalView.scrollThumbRect(in: bounds, padding: 14, visibleRows: 20, scrollback: 100, offset: 100))
        let middle = try XCTUnwrap(TerminalView.scrollThumbRect(in: bounds, padding: 14, visibleRows: 20, scrollback: 100, offset: 50))
        XCTAssertEqual(bottom.width, 9)
        XCTAssertEqual(bottom.maxX, 800)
        XCTAssertEqual(bottom.maxY, 386, accuracy: 0.001)
        XCTAssertEqual(top.minY, 14, accuracy: 0.001)
        XCTAssertEqual(middle.midY, 200, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(top.height, 9)
        XCTAssertNil(TerminalView.scrollThumbRect(in: bounds, padding: 14, visibleRows: 20, scrollback: 0, offset: 0))
    }
}
