import XCTest
@testable import HarborKit

final class ProcessMemorySampleTests: XCTestCase {
    func testSamplesCurrentTaskWithSeparateFootprintAndRSS() {
        let sample = ProcessMemorySample.read()
        XCTAssertGreaterThan(sample["rssBytes"] ?? 0,0)
        XCTAssertGreaterThan(sample["physicalFootprintBytes"] ?? 0,0)
    }
}
