import AppKit
import XCTest
@testable import Harbor

final class HostGroupChipsTests: XCTestCase {
    func testWrapMovesLaterChipsBelowWithoutHorizontalOverflow() {
        let frames = HostGroupChips.frames(width: 200, widths: [80, 80, 80, 500])
        XCTAssertEqual(frames.map(\.minY), [0, 0, 33, 66])
        XCTAssertTrue(frames.allSatisfy { $0.minX >= 0 && $0.maxX <= 200 })
        for i in frames.indices {
            for j in frames.indices where i != j { XCTAssertFalse(frames[i].intersects(frames[j])) }
        }
    }
    func testWideningRestoresOneRowAndZeroWidthIsSafe() {
        XCTAssertTrue(HostGroupChips.frames(width: 1000, widths: [80, 80, 80])
            .allSatisfy { $0.minY == 0 })
        XCTAssertTrue(HostGroupChips.frames(width: 0, widths: [80, 80])
            .allSatisfy { $0.width == 0 })
    }
    func testNativeChipCornersDoNotOverlapAtShortTextHeight() throws {
        let page=HostsPage(frame: NSRect(x: 0,y: 0,width: 1000,height: 800))
        for _ in 0..<4 { page.needsLayout=true;page.layoutSubtreeIfNeeded() }
        func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
        let chips=all(page).compactMap { $0 as? HostGroupChip }
        XCTAssertFalse(chips.isEmpty)
        for chip in chips { XCTAssertLessThanOrEqual(chip.layer?.cornerRadius ?? 0,chip.bounds.height/2) }
    }

}
