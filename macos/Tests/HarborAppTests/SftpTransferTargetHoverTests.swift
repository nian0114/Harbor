import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SftpTransferTargetHoverTests: AppControllerTestCase {
    func testHoveredTargetResolvesEverySkinAndLeavingRestoresTransparencyWithoutActivating() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let button = HostItem(), event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        button.frame = NSRect(x: 14, y: 10, width: 448, height: 58)
        var picks = 0; button.onTap = { picks += 1 }
        button.mouseEntered(with: event)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            let actual = try XCTUnwrap(button.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB))
            let expected = try XCTUnwrap(skin.color("hover-bg").color.usingColorSpace(.sRGB))
            for (x,y) in zip([actual.redComponent,actual.greenComponent,actual.blueComponent,actual.alphaComponent],
                             [expected.redComponent,expected.greenComponent,expected.blueComponent,expected.alphaComponent]) {
                XCTAssertEqual(x,y,accuracy:1/255,"Skin \(skin.id)")
            }
            XCTAssertEqual(button.frame, NSRect(x: 14, y: 10, width: 448, height: 58))
            XCTAssertEqual(picks, 0)
        }
        button.mouseExited(with: event)
        XCTAssertEqual(button.layer?.backgroundColor?.alpha, 0)
        button.performClick(nil); XCTAssertEqual(picks, 1)
    }
}
