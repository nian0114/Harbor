import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class TransferProgressTests: XCTestCase {
    func testCompletionFillsTheWholeTrackAndFollowsResize() {
        let view = TransferProgressView(frame: NSRect(x: 0, y: 0, width: 916, height: 5))
        view.update(percent: 50, color: "blue")
        XCTAssertEqual(view.filledWidth, 458, accuracy: 0.1)
        view.update(percent: 100, color: "green")
        XCTAssertEqual(view.filledWidth, 916, accuracy: 0.1)
        view.setFrameSize(NSSize(width: 320, height: 5))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.filledWidth, 320, accuracy: 0.1)
    }
    func testInvalidProgressNeverOverflowsTheTrack() {
        let view = TransferProgressView(frame: NSRect(x: 0, y: 0, width: 300, height: 5))
        view.update(percent: 200, color: "green")
        XCTAssertEqual(view.filledWidth, 300, accuracy: 0.1)
        view.update(percent: -10, color: "blue")
        XCTAssertEqual(view.filledWidth, 0, accuracy: 0.1)
        view.update(percent: .nan, color: "blue")
        XCTAssertEqual(view.fraction, 0)
    }
    func testStatusChangeAtTheSamePercentageRemovesGradientAndThemeRefreshPreservesIt() {
        let previous = Theme.mode
        defer { Theme.mode = previous; Theme.reapply() }
        let view = TransferProgressView(frame: NSRect(x: 0, y: 0, width: 300, height: 5))
        view.update(percent: 100, color: "blue")
        XCTAssertTrue(view.gradientVisible)
        view.update(percent: 100, color: "green")
        XCTAssertFalse(view.gradientVisible)
        Theme.mode = .dark; Theme.reapply()
        XCTAssertFalse(view.gradientVisible)
        view.update(percent: 100, color: "blue")
        XCTAssertTrue(view.gradientVisible)
        view.update(percent: 100, color: "cancelled")
        XCTAssertFalse(view.gradientVisible)
        XCTAssertEqual(view.filledWidth, 300, accuracy: 0.1)
    }
}
