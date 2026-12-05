import AppKit
import CHarbor
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class TabModeFieldTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func picker(_ page: AppearancePanel) throws -> NSPopUpButton {
        try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "appearance-tab-mode" } as? NSPopUpButton)
    }
    private func hint(_ page: AppearancePanel) throws -> NSTextField {
        try XCTUnwrap(all(page).compactMap { $0 as? NSTextField }.first {
            $0.stringValue == L("Vault / SFTP 在多标签时始终缩为图标，其余标签按此策略显示。") })
    }
    private func rect(_ view: NSView, in page: AppearancePanel) -> NSRect {
        if let field = view as? NSTextField { return page.convert(field.alignmentRect(forFrame: field.frame), from: field.superview) }
        return page.convert(view.bounds, from: view)
    }
    func testActualFieldKeepsFiveAndSixPointGapsAndTheInheritedBodyTextRole() throws {
        let language = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        defer { Lang.apply(language.0.rawValue, preferredLanguages: [language.1], enTable: language.2) }
        let root = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let bundle = try XCTUnwrap(Bundle(url: root.appendingPathComponent("Harbor.app")))
        for code in ["zh_CN", "en"] {
            Lang.apply(code, bundle: bundle)
            let page = AppearancePanel(), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = page; defer { window.close() }
            let input = try picker(page), detail = try hint(page)
            let caption = try XCTUnwrap(all(page).compactMap { $0 as? FormFieldLabel }.first { $0.stringValue == L("标签栏显示") })
            for width: CGFloat in [1400, 640, 900, 1400] {
                window.setContentSize(NSSize(width: width, height: 900))
                for _ in 0..<8 { page.layoutSubtreeIfNeeded() }
                let a = rect(caption, in: page), b = rect(try XCTUnwrap(input.superview), in: page), c = rect(detail, in: page)
                XCTAssertEqual(b.minY-a.maxY, 5, accuracy: 0.01)
                XCTAssertEqual(c.minY-b.maxY, 6, accuracy: 0.01)
                XCTAssertEqual(a.minX, b.minX, accuracy: 0.01); XCTAssertEqual(c.minX, b.minX, accuracy: 0.01)
                XCTAssertEqual(c.width, b.width, accuracy: 0.01)
                XCTAssertEqual(b.height, 38, accuracy: 0.01)
                XCTAssertEqual(detail.font?.pointSize, 14)
                XCTAssertEqual(detail.textColor?.usingColorSpace(.sRGB), Theme.color("text").usingColorSpace(.sRGB))
                XCTAssertGreaterThan(c.height, 0)
                let runs = CTLineGetGlyphRuns(CTLineCreateWithAttributedString(detail.attributedStringValue)) as! [CTRun]
                for run in runs {
                    let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                    XCTAssertFalse((CTFontCopyPostScriptName(font) as String).contains("PingFangUIText"))
                }
            }
        }
    }
    func testAllThreeModesStillPersistOnceAndKeepTheSamePickerAcrossResize() throws {
        var settings: OpaquePointer?; XCTAssertEqual(hb_vault_settings(Vault.shared.vault, &settings), HB_OK)
        defer { if let settings { _ = hb_vault_put(Vault.shared.vault, settings); hb_obj_free(settings) } }
        let page = AppearancePanel(), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = page; defer { window.close() }
        let input = try picker(page), detail = try hint(page), text = detail.stringValue
        var changes = 0; page.onChange = { changes += 1 }
        XCTAssertEqual(input.numberOfItems, 3)
        for (index, mode) in TabDisplayMode.allCases.enumerated() {
            input.selectItem(at: index); input.sendAction(input.action, to: input.target)
            XCTAssertEqual(Vault.shared.setting("tab_mode"), mode.rawValue)
            window.setContentSize(NSSize(width: 640, height: 900)); page.layoutSubtreeIfNeeded()
            window.setContentSize(NSSize(width: 1400, height: 900)); page.layoutSubtreeIfNeeded()
            XCTAssertTrue(try picker(page) === input); XCTAssertEqual(input.indexOfSelectedItem, index)
            XCTAssertEqual(detail.stringValue, text); XCTAssertEqual(detail.accessibilityValue() as? String, text)
        }
        XCTAssertEqual(changes, 3)
        let reopened = AppearancePanel()
        XCTAssertEqual(try picker(reopened).indexOfSelectedItem, 2)
    }
}
