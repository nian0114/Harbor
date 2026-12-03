import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SSHLogColorTests: XCTestCase {
    func testRealFailureStaysInCopiedTextWithoutAddingAnErrorColorOrLosingSelection() throws {
        let old = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply() }
        let log = SSHLogView(frame: NSRect(x: 0, y: 0, width: 376, height: 180))
        log.append("Connecting to example.invalid", error: false, stage: 1)
        let selection = NSRange(location: 0, length: 10)
        log.textView.setSelectedRange(selection)
        log.append("Authentication failed: server refused credentials", error: true, stage: 3)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            let text = log.attributedStringValue
            for index in [0, text.length - 1] {
                let color = try XCTUnwrap(text.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor)
                XCTAssertEqual(color.usingColorSpace(.sRGB), skin.color("text").color.usingColorSpace(.sRGB))
            }
            XCTAssertEqual(log.iconNames, ["plug", "x"])
            XCTAssertEqual(log.stringValue, "Connecting to example.invalid\nAuthentication failed: server refused credentials")
            XCTAssertEqual(log.textView.selectedRange(), selection)
        }
        log.append("Retrying", error: false, stage: 1)
        XCTAssertEqual(log.textView.selectedRange(), selection)
        XCTAssertTrue(log.stringValue.hasSuffix("\nRetrying"))
    }
}
