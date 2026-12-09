import XCTest
@testable import HarborKit

final class TabStripLayoutTests: XCTestCase {
    func testWindowDropInsertsBeforeAndAfterTabsButNeverOnPinnedPagesOrControls() {
        let value = TabStripLayout(width:1000,height:52,idealWidths:[76,79,170,170],pinnedCount:2,offset:0)
        XCTAssertNil(value.insertionIndex(at:CGPoint(x:30,y:26)))
        XCTAssertNil(value.insertionIndex(at:CGPoint(x:value.plus.midX,y:26)))
        XCTAssertNil(value.insertionIndex(at:CGPoint(x:400,y:70)))
        let first = value.rects[2], last = value.rects[3]
        XCTAssertEqual(value.insertionIndex(at:CGPoint(x:first.minX+4,y:26)),2)
        XCTAssertEqual(value.insertionIndex(at:CGPoint(x:first.maxX-4,y:26)),3)
        XCTAssertEqual(value.insertionIndex(at:CGPoint(x:last.maxX-4,y:26)),4)
        XCTAssertEqual(value.insertionIndex(at:CGPoint(x:950,y:26)),4)
    }
    func testWindowDropInAnEmptySessionStripStillAppendsAfterThePinnedPages() {
        let value = TabStripLayout(width:1000,height:52,idealWidths:[76,79],pinnedCount:2,offset:0)
        XCTAssertEqual(value.insertionIndex(at:CGPoint(x:600,y:26)),2)
        XCTAssertEqual(value.insertionX(at:2),value.viewport.minX)
    }
    func testWindowDropInAScrolledStripUsesVisibleSlotsAndClipsItsMarker() {
        let value = layout(width:470,offset:300)
        let visible = value.rects.indices.filter { $0 >= 2 && value.rects[$0].intersects(value.viewport) }
        let first = visible.first!, last = visible.last!
        XCTAssertEqual(value.insertionIndex(at:CGPoint(x:value.viewport.minX+1,y:26)),first)
        XCTAssertEqual(value.insertionIndex(at:CGPoint(x:value.viewport.maxX-1,y:26)),last+1)
        XCTAssertNil(value.insertionIndex(at:CGPoint(x:value.overflow!.midX,y:26)))
        for index in 2...value.rects.count {
            XCTAssertGreaterThanOrEqual(value.insertionX(at:index),value.viewport.minX)
            XCTAssertLessThanOrEqual(value.insertionX(at:index),value.viewport.maxX)
        }
    }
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
