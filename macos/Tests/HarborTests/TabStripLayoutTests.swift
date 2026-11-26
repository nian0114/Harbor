import XCTest
@testable import HarborKit

final class TabStripLayoutTests: XCTestCase {
    private let widths: [CGFloat] = [76, 79] + Array(repeating: 170, count: 30)
    private func layout(width: CGFloat = 1100, offset: CGFloat = 0) -> TabStripLayout {
        TabStripLayout(width: width, height: 52, idealWidths: widths, pinnedCount: 2, offset: offset)
    }
    func testEverySessionCanBeRevealedWithPinnedTabsAndControlsFixed() {
        for width: CGFloat in [470, 800, 1200] {
            let initial = layout(width: width)
            XCTAssertNotNil(initial.overflow)
            XCTAssertEqual(initial.plus.maxX, width, accuracy: 0.1)
            for index in 2..<widths.count {
                let next = layout(width: width, offset: initial.offsetRevealing(index))
                XCTAssertTrue(next.isFullyVisible(index), "Tab \(index) at width \(width)")
                XCTAssertEqual(next.rects[0], initial.rects[0])
                XCTAssertEqual(next.rects[1], initial.rects[1])
                XCTAssertEqual(next.plus, initial.plus)
                XCTAssertEqual(next.overflow, initial.overflow)
            }
        }
    }
    func testClippedSessionsCannotStealPinnedOrControlClicks() {
        let initial = layout()
        let scrolled = layout(offset: initial.maximumOffset)
        XCTAssertEqual(scrolled.hit(CGPoint(x: 30, y: 26)), 0)
        XCTAssertEqual(scrolled.hit(CGPoint(x: 110, y: 26)), 1)
        XCTAssertNil(scrolled.hit(CGPoint(x: scrolled.plus.midX, y: 26)))
        if let overflow = scrolled.overflow {
            XCTAssertNil(scrolled.hit(CGPoint(x: overflow.midX, y: 26)))
        }
    }
    func testReturningToFirstSessionAndResizingClampTheOffset() {
        let last = layout(offset: .greatestFiniteMagnitude)
        XCTAssertEqual(last.offset, last.maximumOffset)
        XCTAssertEqual(last.offsetRevealing(2), 0, accuracy: 0.1)
        let wide = layout(width: 9000, offset: last.offset)
        XCTAssertNil(wide.overflow)
        XCTAssertEqual(wide.offset, 0)
        XCTAssertTrue(wide.isFullyVisible(31))
    }
    func testShortStripKeepsNaturalTitlesAndHasNoOverflow() {
        let short = TabStripLayout(width: 1000, height: 52, idealWidths: [76, 79, 175], pinnedCount: 2, offset: 50)
        XCTAssertNil(short.overflow)
        XCTAssertEqual(short.rects[2].width, 175)
        XCTAssertEqual(short.offset, 0)
        XCTAssertLessThan(short.plus.maxX, 1000)
    }
}
