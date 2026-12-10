import AppKit
import XCTest
@testable import Harbor

final class FocusRefreshTraversalTests: XCTestCase {
    private final class Probe: NSView, KeyboardFocusAppearance {
        var refreshes = 0
        func refreshKeyboardFocusAppearance() { refreshes += 1 }
    }
    func testFocusModeRefreshSkipsRetainedHiddenSubtrees() {
        let root = NSView(), visible = Probe(), hidden = Probe(), descendant = Probe()
        root.addSubview(visible); root.addSubview(hidden); hidden.addSubview(descendant)
        hidden.isHidden = true
        KeyboardFocusVisibility.refreshVisible(in: root)
        XCTAssertEqual(visible.refreshes, 1)
        XCTAssertEqual(hidden.refreshes, 0); XCTAssertEqual(descendant.refreshes, 0)
        hidden.isHidden = false
        KeyboardFocusVisibility.refreshVisible(in: hidden)
        XCTAssertEqual(hidden.refreshes, 1); XCTAssertEqual(descendant.refreshes, 1)
    }
}
