import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SSHSplitMenuLayoutTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    func testMenuAccountsForBorderPaddingAndLocalizedLineBoxesWithoutMovingItsAnchor() throws {
        let page = SSHOnboardingPage(target: try XCTUnwrap(SSHQuickTarget("example.invalid")), persistence: QuickSSHHostStore(vault: nil))
        page.frame = NSRect(x: 0, y: 0, width: 1400, height: 900)
        defer { page.invalidate() }
        func control(_ id: String) throws -> NSView {
            try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "ssh-onboarding-" + id })
        }
        let item = try XCTUnwrap(control("continue") as? SSHFlowButton)
        let menu = try control("menu"), more = try XCTUnwrap(control("more") as? NSButton)
        more.performClick(nil)
        // Fixed CJK glyphs are data, not a translated product label.
        let chinese = "\u{4ec5}\u{672c}\u{6b21}\u{7ee7}\u{7eed}"
        for (text, rowHeight, width) in [("Continue", CGFloat(31), CGFloat(112)), (chinese, 34, 112), ("Continue & Save", 31, 136)] {
            item.text = text; page.needsLayout = true; page.layoutSubtreeIfNeeded()
            XCTAssertFalse(menu.isHidden)
            XCTAssertEqual(item.frame.minX, 7); XCTAssertEqual(item.frame.minY, 7)
            XCTAssertEqual(menu.bounds.width - item.frame.maxX, 7)
            XCTAssertEqual(menu.bounds.height - item.frame.maxY, 7)
            XCTAssertEqual(item.frame.height, rowHeight)
            XCTAssertEqual(menu.frame.height, rowHeight + 14)
            XCTAssertEqual(menu.frame.width, width)
            XCTAssertEqual(item.contentFont.familyName, "Arial")
            XCTAssertEqual(item.contentFont.pointSize, 13)
            let content = try XCTUnwrap(page.documentView)
            let anchor = content.convert(more.bounds, from: more)
            XCTAssertEqual(menu.frame.maxX, anchor.maxX)
            XCTAssertEqual(menu.frame.minY - anchor.maxY, 6)
        }
        // Resizing and relayout retain the same controls and menu routing.
        page.frame.size.width = 700; page.layoutSubtreeIfNeeded()
        XCTAssertTrue(try control("continue") === item)
        let content = try XCTUnwrap(page.documentView)
        XCTAssertEqual(menu.frame.maxX, content.convert(more.bounds, from: more).maxX)
    }
}
