import AppKit
import XCTest
@testable import Harbor

final class WatchBadgeTests: XCTestCase {
    func testOlderSameColorTimeoutCannotClearANewerOrBackgroundHit() {
        let leaf = TermTab(title: "fixture", view: NSView())
        leaf.watchBadge = "ok"; let first = leaf.watchBadgeRevision
        leaf.watchBadge = "ok"; let second = leaf.watchBadgeRevision
        leaf.clearWatchBadge(ifRevision: first)
        XCTAssertEqual(leaf.watchBadge, "ok")
        leaf.clearWatchBadge(ifRevision: second)
        XCTAssertNil(leaf.watchBadge)
        leaf.watchBadge = "ok"; let third = leaf.watchBadgeRevision
        leaf.watchBadge = nil // Viewing the tab acknowledges the previous hit.
        leaf.watchBadge = "err"
        leaf.clearWatchBadge(ifRevision: third)
        XCTAssertEqual(leaf.watchBadge, "err")
    }
}
