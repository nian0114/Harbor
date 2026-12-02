import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class TransferProgressTests: XCTestCase {
    func testAllSkinsRefreshRunningAndCancelledColorsWithoutChangingActualProgress() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let view = TransferProgressView(frame: NSRect(x: 0, y: 0, width: 300, height: 5))
        let fill = try XCTUnwrap(view.subviews.first?.layer as? CAGradientLayer)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            view.update(percent: 37, color: "blue")
            for next in AppTheme.all {
                Theme.appThemeID = next.id; Theme.mode = next.isDark ? .dark : .light; Theme.reapply()
                XCTAssertEqual(view.layer?.backgroundColor, next.color("track-bg").color.cgColor)
                XCTAssertEqual(fill.colors as? [CGColor], [next.color("blue").color.cgColor, next.color("accent-2").color.cgColor])
                XCTAssertEqual(view.fraction, 0.37, accuracy: 0.0001)
                XCTAssertEqual(view.filledWidth, 111, accuracy: 0.1)
            }
            view.update(percent: 37, color: "cancelled")
            for next in AppTheme.all {
                Theme.appThemeID = next.id; Theme.mode = next.isDark ? .dark : .light; Theme.reapply()
                XCTAssertNil(fill.colors)
                XCTAssertEqual(fill.backgroundColor, next.color("stepper-pending").color.cgColor)
                XCTAssertEqual(view.fraction, 0.37, accuracy: 0.0001)
                XCTAssertEqual(view.filledWidth, 111, accuracy: 0.1)
            }
        }
    }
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
