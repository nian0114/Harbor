import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class PaletteScrimTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func check(_ palette: Palette, file: StaticString = #filePath, line: UInt = #line) throws {
        let color = try XCTUnwrap(palette.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }?.usingColorSpace(.sRGB), file: file, line: line)
        XCTAssertEqual(color.redComponent, 10/255, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(color.greenComponent, 15/255, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(color.blueComponent, 28/255, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(color.alphaComponent, 0.42, accuracy: 0.000001, file: file, line: line)
    }
    func testPublicPaletteKeepsItsFixedScrimAcrossRetainedThemeChangesAndFiltering() throws {
        let skin = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = true
        defer { Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        let window = MainWindow(); window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1400, height: 900)); window.alphaValue = 0; window.orderBack(nil); window.makeKey()
        defer { Palette.close(in: window); window.close() }
        window.showSectionByName("hosts"); Palette.open(in: window)
        let root = try XCTUnwrap(window.contentView)
        let palette = try XCTUnwrap(root.subviews.compactMap { $0 as? Palette }.first)
        let field = try XCTUnwrap(all(palette).first { $0.accessibilityIdentifier() == "pal-field" } as? NSTextField)
        for theme in AppTheme.all {
            Theme.appThemeID = theme.id; Theme.mode = theme.isDark ? .dark : .light; Theme.reapply()
            Palette.devType("__scrim_empty_query__"); root.layoutSubtreeIfNeeded(); try check(palette)
            XCTAssertTrue(root.subviews.contains { $0 === palette }); XCTAssertEqual(palette.frame, root.bounds)
            XCTAssertEqual(field.stringValue, "__scrim_empty_query__"); XCTAssertTrue(window.firstResponder === field.currentEditor())
            Palette.devType(""); root.layoutSubtreeIfNeeded(); try check(palette)
            XCTAssertFalse(Palette.devItems.isEmpty)
        }
    }
    func testClosingAndReopeningUsesTheSameScrimAndRestoresThePreviousFocus() throws {
        let skin = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply() }
        let window = MainWindow(); window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1400, height: 900)); window.alphaValue = 0; window.orderBack(nil); window.makeKey()
        defer { Palette.close(in: window); window.close() }
        let root = try XCTUnwrap(window.contentView), previous = NSTextField(string: "Retain selection")
        root.addSubview(previous); previous.frame = NSRect(x: 10, y: 10, width: 200, height: 24)
        window.makeFirstResponder(previous); previous.selectText(nil)
        for theme in ["harbor-light", "midnight-slate"] {
            Theme.appThemeID = theme; Theme.mode = theme == "harbor-light" ? .light : .dark; Theme.reapply()
            Palette.open(in: window)
            let palette = try XCTUnwrap(root.subviews.compactMap { $0 as? Palette }.first)
            root.layoutSubtreeIfNeeded(); try check(palette)
            Palette.close(in: window); XCTAssertNil(palette.superview)
            XCTAssertTrue(window.firstResponder === previous.currentEditor()); XCTAssertEqual(previous.stringValue, "Retain selection")
        }
    }
}
