import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class WatchDefaultsTests: XCTestCase {
    func testChangingNewSessionDefaultsDoesNotRewriteAnExistingSession() {
        let ssh = WatchSettings.bool_("watch_default_ssh", true)
        let local = WatchSettings.bool_("watch_default_local", false)
        let idle = WatchSettings.bool_("watch_idle", false)
        defer {
            WatchSettings.save("watch_default_ssh", bool: ssh)
            WatchSettings.save("watch_default_local", bool: local)
            WatchSettings.save("watch_idle", bool: idle)
        }
        WatchSettings.save("watch_default_ssh", bool: true)
        WatchSettings.save("watch_default_local", bool: false)
        WatchSettings.save("watch_idle", bool: false)
        let existing = TermTab(title: "existing", view: NSView())
        XCTAssertFalse(existing.watchOn); XCTAssertEqual(existing.watchSignals & WatchCtl.SIG_IDLE, 0)
        XCTAssertTrue(WatchCtl.defaultOn(isSSH: true))
        let originalExplanation = WatchCtl.defaultPolicyDescription
        WatchSettings.save("watch_default_local", bool: true); WatchSettings.save("watch_idle", bool: true)
        let next = TermTab(title: "new", view: NSView())
        XCTAssertTrue(next.watchOn); XCTAssertNotEqual(next.watchSignals & WatchCtl.SIG_IDLE, 0)
        XCTAssertFalse(existing.watchOn); XCTAssertEqual(existing.watchSignals & WatchCtl.SIG_IDLE, 0)
        XCTAssertNotEqual(WatchCtl.defaultPolicyDescription, originalExplanation)
    }
}
