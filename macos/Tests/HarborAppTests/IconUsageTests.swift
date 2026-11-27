import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class IconUsageTests: XCTestCase {
    func testButtonAttachmentUsesTheActualCSSIconBox() throws {
        for small in [false, true] {
            let button = HBtn("Fixture", sm: small, icon: "folder")
            let attachment = try XCTUnwrap(button.attributedTitle.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
            let side: CGFloat = small ? 13 : 16
            XCTAssertEqual(attachment.image?.size, NSSize(width: side, height: side))
            XCTAssertEqual(attachment.bounds.size, NSSize(width: side, height: side))
            XCTAssertEqual(button.attributedTitle.attribute(.baselineOffset, at: 0, effectiveRange: nil) as? Int, small ? -2 : -3)
        }
    }
    func testOSGlyphsAndMonospaceWeightAreSharedWithoutReplacingTerminal() throws {
        XCTAssertEqual(osTile("local").icon, "local")
        XCTAssertEqual(osTile("rdp").icon, "win")
        XCTAssertEqual(osTile("vnc").icon, "monitor")
        let attributes = hbMonoIconAttributes(tint: .white)
        let font = try XCTUnwrap(attributes[.font] as? NSFont)
        XCTAssertEqual(font.pointSize, 12)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.monoSpace))
        XCTAssertEqual(attributes[.kern] as? Double, -0.5)
        XCTAssertEqual(IconMetrics.strokeWidth, 1.7)
        XCTAssertNotNil(Icons.table["terminal"])
    }
}
