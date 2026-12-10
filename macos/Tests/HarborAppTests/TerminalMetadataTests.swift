import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TerminalMetadataTests: XCTestCase {
    func testEqualValuesAndAutomaticTitlesBehindCustomNameDoNotNotify() {
        let tab = TermTab(title: "Shell", view: NSView())
        var changes = 0; tab.onChange = { changes += 1 }
        for _ in 0..<1000 {
            tab.title = "Shell"; tab.statusDot = Theme.dotPend; tab.shareOn = false; tab.iconName = nil
        }
        XCTAssertEqual(changes, 0)
        tab.title = "Running"; tab.statusDot = Theme.dotOk; tab.shareOn = true; tab.iconName = "terminal"
        XCTAssertEqual(changes, 4)
        XCTAssertTrue(tab.rename("My shell"))
        changes = 0
        for index in 0..<500 { tab.title = "OSC title \(index)" }
        XCTAssertEqual(tab.title, "My shell"); XCTAssertEqual(changes, 0)
    }
    func testSameBadgeKeepsTimeoutRevisionWithoutPublishingTheSameGlyph() {
        let tab = TermTab(title: "Shell", view: NSView())
        var changes = 0; tab.onChange = { changes += 1 }
        tab.watchBadge = "ok"; let first = tab.watchBadgeRevision
        tab.watchBadge = "ok"; let latest = tab.watchBadgeRevision
        XCTAssertGreaterThan(latest, first); XCTAssertEqual(changes, 1)
        tab.clearWatchBadge(ifRevision: first)
        XCTAssertEqual(tab.watchBadge, "ok"); XCTAssertEqual(changes, 1)
        tab.clearWatchBadge(ifRevision: latest)
        XCTAssertNil(tab.watchBadge); XCTAssertEqual(changes, 2)
    }
    private final class ServiceProbe: TermTab {
        var shareRefreshes = 0, recordingRefreshes = 0
        override func refreshShare() { shareRefreshes += 1 }
        override func refreshRecordingIndicator() { recordingRefreshes += 1 }
    }
    func testSameSessionDoesNotRefreshServicesOrPublishAnotherIdentity() {
        let session = Session(shell: "/bin/cat", rows: 24, cols: 80, scrollback: 100)
        defer { session.free_() }
        let tab = ServiceProbe(title: "Shell", view: NSView())
        var changes = 0; tab.onChange = { changes += 1 }
        tab.session = session
        let revision = tab.sessionRevision
        for _ in 0..<500 { tab.session = session }
        XCTAssertEqual(tab.sessionRevision, revision); XCTAssertEqual(changes, 1)
        XCTAssertEqual(tab.shareRefreshes, 1); XCTAssertEqual(tab.recordingRefreshes, 1)
        tab.session = nil
        XCTAssertEqual(changes, 2); XCTAssertGreaterThan(tab.sessionRevision, revision)
    }
}
