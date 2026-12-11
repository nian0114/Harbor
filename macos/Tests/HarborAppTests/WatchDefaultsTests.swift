import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class WatchDefaultsTests: XCTestCase {
    func testOrdinaryTerminalHidesRuleSummaryWithoutChangingMonitorSignals() throws {
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let leaf = TermTab(title: "fixture", view: NSView()); leaf.watchOn = true
        let tab = WsTab(leaf: leaf, metadataVisibility: { true })
        let label = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "terminal-status-watch" })
        for (signals, expected): (UInt32, String) in [(8, L("空闲兜底")), (3, "EOF + OSC133"), (16, L("终端通知")), (32, L("等待人工处理")), (0, L("无启用信号"))] {
            leaf.watchSignals = signals; leaf.onChange?()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
            XCTAssertEqual(WatchCtl.signalDescription(on:leaf.watchOn,signals:leaf.watchSignals),expected)
            XCTAssertTrue(label.isHidden); XCTAssertEqual(label.stringValue,"")
        }
        leaf.watchOn = false; leaf.onChange?()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        XCTAssertTrue(label.isHidden); XCTAssertEqual(label.stringValue,"")
    }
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
