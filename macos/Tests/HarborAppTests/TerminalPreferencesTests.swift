import AppKit
import XCTest
@testable import Harbor

final class TerminalPreferencesTests: XCTestCase {
    func testDefaultsAndInvalidValuesUseThirteenAndOnePointFive() {
        for stored in [[:], ["font_size":"nan", "line_height":"-1"]] {
            let preferences = TerminalPreferences { stored[$0] }
            XCTAssertEqual(preferences.fontSize, 13)
            XCTAssertEqual(preferences.lineHeight, 1.5)
            XCTAssertEqual(preferences.fontName, "SF Mono")
        }
        let terminal = TerminalView()
        XCTAssertEqual(TerminalPreferences { $0 == "font_family" ? "Monospace" : nil }.fontName, "SF Mono")
        XCTAssertEqual(terminal.fontSize, 13)
        XCTAssertEqual(terminal.lineHeight, 1.5)
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        XCTAssertEqual(terminal.cellSizePx().height, ceil((font.ascender-font.descender+font.leading)*1.5))
        XCTAssertGreaterThan(terminal.cellSizePx().width, 0)
    }
    func testSavedPreferencesIncludingLegacyLineHeightAreNotClampedOrRewritten() {
        let stored = ["font_family":"Menlo", "font_size":"17", "line_height":"1.15"]
        let preferences = TerminalPreferences { stored[$0] }
        XCTAssertEqual(preferences.fontName, "Menlo")
        XCTAssertEqual(preferences.fontSize, 17)
        XCTAssertEqual(preferences.lineHeight, 1.15)
    }
    func testFontChangesRecomputeAndNotifyRealGridSize() {
        let terminal = TerminalView()
        terminal.frame = NSRect(x: 0, y: 0, width: 800, height: 400)
        var last: (Int, Int)?
        terminal.onSizeChange = { last = ($0, $1) }
        terminal.fontName = "Courier New"
        XCTAssertEqual(last?.0, terminal.rows())
        XCTAssertEqual(last?.1, terminal.cols())
    }
}
