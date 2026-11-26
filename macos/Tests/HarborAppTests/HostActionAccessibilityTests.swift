import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostActionAccessibilityTests: XCTestCase {
    func testNativeConnectButtonAnnouncesAndUsesTheCurrentReusedCardTargetOnce() throws {
        _ = NSApplication.shared
        let card = HostCard(frame: NSRect(x: 0, y: 0, width: 320, height: 64))
        var host = HostRec(id: "first")
        host.name = "Readable fixture"
        card.host = host
        let button = try XCTUnwrap(card.subviews.compactMap { $0 as? NSButton }.first)
        XCTAssertEqual(button.accessibilityRole(), .button)
        XCTAssertTrue(button.accessibilityLabel()!.contains(host.name))
        XCTAssertFalse(button.toolTip!.isEmpty)
        var targets: [String] = []
        card.onGo = { targets.append($0.id) }
        button.performClick(nil)
        host.id = "second"; host.name = "Reused fixture"
        card.host = host
        XCTAssertTrue(button.accessibilityLabel()!.contains(host.name))
        button.performClick(nil)
        card.host = nil
        XCTAssertFalse(button.isEnabled)
        button.performClick(nil)
        XCTAssertEqual(targets, ["first", "second"])
    }
}
