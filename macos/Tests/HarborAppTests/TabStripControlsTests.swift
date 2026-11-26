import AppKit
import XCTest
@testable import Harbor

final class TabStripControlsTests: XCTestCase {
    func testTitleChangesRefreshOverflowAndKeepNewControlInsideTheStrip() throws {
        let strip = TabStrip(frame: NSRect(x: 0, y: 0, width: 600, height: 52))
        let pins = ["Vault", "SFTP"].map { title -> TermTab in
            let tab = TermTab(title: title, view: NSView()); tab.closable = false; return tab
        }
        let sessions = (0..<4).map { _ in TermTab(title: "Tab", view: NSView()) }
        strip.tabs = pins + sessions
        strip.selected = 5
        strip.layoutSubtreeIfNeeded()
        let overflow = try XCTUnwrap(strip.subviews.first { $0.accessibilityIdentifier() == "tab-overflow" })
        XCTAssertTrue(overflow.isHidden)
        sessions[3].onChange = { [weak strip] in strip?.reloadMetadata() }
        sessions[3].title = String(repeating: "long-session-title-", count: 20)
        strip.layoutSubtreeIfNeeded()
        XCTAssertFalse(overflow.isHidden)
        XCTAssertGreaterThanOrEqual(strip.newButton.frame.minX, 0)
        XCTAssertLessThanOrEqual(strip.newButton.frame.maxX, strip.bounds.width)
        let state = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(strip.devState.utf8)) as? [String: Any])
        let tabs = try XCTUnwrap(state["tabs"] as? [[String: Any]])
        XCTAssertEqual(tabs.last?["visible"] as? Bool, true)
        sessions[3].onChange = nil
    }
}
