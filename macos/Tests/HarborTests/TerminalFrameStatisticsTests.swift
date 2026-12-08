import XCTest
@testable import HarborKit

final class TerminalFrameStatisticsTests: XCTestCase {
    func testCannotCountAnOlderInFlightFrameAsTheRequestedContent() {
        let stats = TerminalFrameStatistics()
        stats.presented(at:20,serial:1)
        XCTAssertNil(stats.firstPresentation(atOrAfter:2))
        stats.presented(at:20.02,serial:3); stats.presented(at:20.01,serial:2)
        XCTAssertEqual(stats.firstPresentation(atOrAfter:2),20.01)
        XCTAssertEqual(stats.firstPresentation(atOrAfter:3),20.02)
        stats.reset(); XCTAssertNil(stats.firstPresentation(atOrAfter:1))
    }
    func testCountsActualPresentationsAndMissingRefreshes() {
        let stats = TerminalFrameStatistics()
        XCTAssertEqual(stats.snapshot(targetHz:120)["fps"],0)
        for n in 0...120 where n != 60 { stats.presented(at:10+Double(n)/120) }
        let result = stats.snapshot(targetHz:120)
        XCTAssertEqual(result["fps"]!,119,accuracy:0.001)
        XCTAssertEqual(result["droppedRatio"]!,1.0/120,accuracy:0.0001)
        stats.reset(); XCTAssertEqual(stats.snapshot(targetHz:120)["presentations"],0)
    }
}
