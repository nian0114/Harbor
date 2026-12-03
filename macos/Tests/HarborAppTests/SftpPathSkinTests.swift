import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SftpPathSkinTests: AppControllerTestCase {
    private func color(_ actual: NSColor?, _ expected: NSColor,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let a = try XCTUnwrap(actual?.usingColorSpace(.sRGB), file: file, line: line)
        let b = try XCTUnwrap(expected.usingColorSpace(.sRGB), file: file, line: line)
        for (x, y) in zip([a.redComponent, a.greenComponent, a.blueComponent, a.alphaComponent],
                          [b.redComponent, b.greenComponent, b.blueComponent, b.alphaComponent]) {
            XCTAssertEqual(x, y, accuracy: 1 / 255, file: file, line: line)
        }
    }
    private func hover() throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0))
    }
    func testCrumbNormalHoverAndLiveSkinChangeUseSemanticColors() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let chip = CrumbChip("projects"), event = try hover()
        let originalSize = chip.intrinsicContentSize
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light
            chip.mouseExited(with: event)
            try color(chip.layer?.backgroundColor.map(NSColor.init(cgColor:)) ?? nil, Theme.btn.color)
            try color(chip.attributedTitle.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor, Theme.text2.color)
            chip.mouseEntered(with: event)
            try color(chip.layer?.backgroundColor.map(NSColor.init(cgColor:)) ?? nil, Theme.btnHover.color)
            try color(chip.attributedTitle.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor, Theme.text.color)
            XCTAssertEqual(chip.intrinsicContentSize, originalSize, "Hover must preserve the path scroll geometry")
        }
        // A hovered chip survives a skin switch without being reconstructed.
        Theme.appThemeID = "warm-sand"; Theme.mode = .light
        Theme.reapply()
        try color(chip.attributedTitle.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor, Theme.text.color)
        chip.mouseExited(with: event)
        try color(chip.attributedTitle.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor, Theme.text2.color)
    }
    func testNavigationHoverChangesGlyphColorWithoutChangingActionOrSize() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let button = NavGlyph("‹"), event = try hover(), target = SftpPathActionTarget()
        button.target = target; button.action = #selector(SftpPathActionTarget.fire)
        let size = button.intrinsicContentSize
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light
            button.mouseEntered(with: event)
            try color(button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.text.color)
            try color(button.layer?.backgroundColor.map(NSColor.init(cgColor:)) ?? nil, Theme.btn.color)
            button.mouseExited(with: event)
            try color(button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.text2.color)
            XCTAssertEqual(button.intrinsicContentSize, size)
        }
        button.performClick(nil); XCTAssertEqual(target.count, 1)
        button.isEnabled = false; button.performClick(nil)
        XCTAssertEqual(target.count, 1); XCTAssertEqual(button.alphaValue, 0.45)
        button.isEnabled = true; button.performClick(nil); XCTAssertEqual(target.count, 2)
    }
}

private final class SftpPathActionTarget: NSObject {
    var count = 0
    @objc func fire() { count += 1 }
}
