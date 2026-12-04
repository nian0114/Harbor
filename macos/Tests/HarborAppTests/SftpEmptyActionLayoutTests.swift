import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class SftpEmptyActionLayoutTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    func testClearFilterUsesItsResolvedFontAndNaturalLocaleLineBox() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        for locale in ["zh", "en"] {
            Lang.apply(locale == "zh" ? "zh_CN" : "en", enTable: ["\u{6e05}\u{9664}\u{8fc7}\u{6ee4}": "Clear filter"])
            let picker = SftpHostPicker(side: 0)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.alphaValue = 0; window.contentView = picker; window.orderBack(nil)
            defer { window.close() }
            var selections = 0; picker.onPick = { _ in selections += 1 }
            picker.search.stringValue = "no-matching-picker-host"
            picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            for _ in 0..<3 { picker.layoutSubtreeIfNeeded() }
            let button = try XCTUnwrap(all(picker).compactMap { $0 as? HBtn }.first { $0.accessibilityIdentifier() == "sftp-picker-empty-clear-0" })
            XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
            XCTAssertEqual(button.contentFont.fontName, "ArialMT")
            XCTAssertEqual(button.contentFont.pointSize, 12)
            XCTAssertEqual(button.frame.width, locale == "zh" ? 68 : 74.6875, accuracy: 1.0 / 64)
            XCTAssertEqual(button.frame.height, locale == "zh" ? 27 : 24)
            XCTAssertEqual(button.frame.midX, button.superview!.bounds.midX)
            let line = CTLineCreateWithAttributedString(button.attributedTitle)
            let faces = (CTLineGetGlyphRuns(line) as! [CTRun]).map {
                CTFontCopyPostScriptName((CTRunGetAttributes($0) as NSDictionary)[kCTFontAttributeName] as! CTFont) as String
            }
            XCTAssertEqual(Set(faces), [locale == "zh" ? "PingFangSC-Medium" : "ArialMT"])
            button.performClick(nil)
            XCTAssertEqual(picker.search.stringValue, ""); XCTAssertFalse(picker.visibleTargets.isEmpty)
            XCTAssertNotNil(picker.search.currentEditor()); XCTAssertEqual(selections, 0)
        }
    }
}
