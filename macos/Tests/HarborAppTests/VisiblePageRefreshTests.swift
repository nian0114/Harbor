import Foundation
import XCTest
@testable import Harbor

final class VisiblePageRefreshTests: XCTestCase {
    private func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025)) }
    func testHiddenBurstIsMergedUntilThePageReturns() {
        var visible = false, reloads = 0
        let refresh = VisiblePageRefresh(isVisible: { visible }) { reloads += 1 }
        for _ in 0..<500 { refresh.invalidate() }
        settle(); XCTAssertEqual(reloads, 0)
        visible = true; refresh.resume(); refresh.resume()
        settle(); XCTAssertEqual(reloads, 1)
        refresh.resume(); settle(); XCTAssertEqual(reloads, 1)
        for _ in 0..<500 { refresh.invalidate() }
        settle(); XCTAssertEqual(reloads, 2)
    }
    func testHidingBeforeDeliveryKeepsTheInvalidationAndDeinitCancelsWork() {
        var visible = true, reloads = 0
        var refresh: VisiblePageRefresh? = VisiblePageRefresh(isVisible: { visible }) { reloads += 1 }
        refresh?.invalidate(); visible = false; refresh?.suspend()
        settle(); XCTAssertEqual(reloads, 0)
        visible = true; refresh?.resume(); settle(); XCTAssertEqual(reloads, 1)
        refresh?.invalidate(); refresh = nil; settle(); XCTAssertEqual(reloads, 1)
    }
    func testExplicitFlushConsumesPendingWorkOnceEvenBeforeMounting() {
        var reloads = 0
        let refresh = VisiblePageRefresh(isVisible: { false }) { reloads += 1 }
        refresh.invalidate(); refresh.flush(); refresh.flush()
        settle(); XCTAssertEqual(reloads, 1)
        refresh.resume(); settle(); XCTAssertEqual(reloads, 1)
    }

}
