import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class AppearanceThemeCardSkinTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func render(_ view: NSView) throws -> NSBitmapImageRep {
        let canvas = try XCTUnwrap(UICaptureBitmap(width: Int(ceil(view.bounds.width)), height: Int(ceil(view.bounds.height))))
        canvas.paint(view, in: view.bounds)
        return try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.png)))
    }
    private func ink(_ image: NSBitmapImageRep, color: Theme.RGBA, over: Theme.RGBA, rect: NSRect) -> Int {
        var count = 0
        for y in max(0, Int(rect.minY))..<min(image.pixelsHigh, Int(ceil(rect.maxY))) {
            for x in max(0, Int(rect.minX))..<min(image.pixelsWide, Int(ceil(rect.maxX))) {
                var pixel = [Int](repeating: 0, count: 4); image.getPixel(&pixel, atX: x, y: y)
                // Fractional 10.5pt glyphs need not contain a fully opaque
                // pixel at 1x. Verify their actual sRGB coverage against the
                // expected foreground/background pair instead of counting only
                // exact RGB interiors that disappear with antialiasing.
                let fg = [color.r,color.g,color.b], bg = [over.r,over.g,over.b]
                let vector = zip(fg,bg).map(-), sample = zip(pixel.prefix(3),bg).map { Double($0)/255-$1 }
                let length = vector.reduce(0) { $0+$1*$1 }
                guard length > 0.001 else { continue }
                let alpha = zip(vector,sample).reduce(0) { $0+$1.0*$1.1 }/length
                let error = zip(vector,sample).map { abs($1-$0*alpha) }.max() ?? 1
                if alpha > 0.35 && alpha <= 1.01 && error <= 2.1/255 { count += 1 }
            }
        }
        return count
    }
    func testAllEightCardsPaintThreeSemanticLinesAndTheActualDescription() throws {
        for theme in TermTheme.all {
            let button = AppearanceThemeButton(theme: theme)
            button.frame = NSRect(x: 0, y: 0, width: 270, height: AppearanceThemeButton.height)
            button.layoutSubtreeIfNeeded()
            let image = try render(button), sample = button.previewRect
            let first = NSRect(x: sample.minX+11, y: sample.minY+10, width: sample.width-22, height: 15.225)
            let second = first.offsetBy(dx: 0, dy: 18.225), third = first.offsetBy(dx: 0, dy: 36.45)
            XCTAssertGreaterThan(ink(image, color: theme.cursor, over: theme.bg, rect: first), 10, theme.id)
            XCTAssertGreaterThan(ink(image, color: theme.ansi[15], over: theme.bg, rect: first), 10, theme.id)
            XCTAssertGreaterThan(ink(image, color: theme.fg, over: theme.bg, rect: second), 10, theme.id)
            XCTAssertGreaterThan(ink(image, color: theme.cursor, over: theme.bg, rect: third), 10, theme.id)
            XCTAssertFalse(button.themeTag.isEmpty)
            XCTAssertTrue(button.accessibilityLabel()?.contains(button.themeTag) == true)
            XCTAssertTrue(button.toolTip?.contains("Reading 42 files · src/vt.c") == true)
            let tag = NSRect(x: sample.midX, y: sample.maxY+7, width: sample.width/2, height: 17)
            XCTAssertGreaterThan(ink(image, color: Theme.text3, over: Theme.card, rect: tag), 8, theme.id)
        }
    }
    func testRetainedCardResolvesHoverAndSelectionFromEveryApplicationSkin() throws {
        let previous = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = previous; Theme.mode = mode; ViewEntrance.devReduceMotion = reduced; Theme.reapply() }
        ViewEntrance.devReduceMotion = true
        let button = AppearanceThemeButton(theme: TermTheme.for("harbor"))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            button.state = .off
            button.mouseExited(with: event)
            XCTAssertEqual(button.displayedColors[0], skin.color("line").color)
            button.mouseEntered(with: event)
            XCTAssertEqual(button.displayedColors[0], skin.color("line-strong").color)
            button.state = .on
            XCTAssertEqual(button.displayedColors[0], skin.color("blue").color)
            let halo = try XCTUnwrap(button.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
            XCTAssertEqual(halo.strokeColor, skin.color("accent-ring").color.cgColor)
            XCTAssertEqual(halo.lineWidth, 3)
            button.mouseExited(with: event)
            XCTAssertEqual(button.displayedColors[0], skin.color("blue").color)
        }
    }
    func testNativeFontSelectionRefreshesAllRetainedCardSamplesWithoutChangingTheirTheme() throws {
        var saved: OpaquePointer?
        XCTAssertEqual(hb_vault_settings(Vault.shared.vault, &saved), HB_OK)
        defer { if let saved { _ = hb_vault_put(Vault.shared.vault, saved); hb_obj_free(saved) } }
        let panel = AppearancePanel()
        let buttons = descendants(panel).compactMap { $0 as? AppearanceThemeButton }
        let popup = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier() == "appearance-font-family" } as? NSPopUpButton)
        let selected = Vault.shared.setting("theme")
        for name in ["Menlo", TerminalPreferences.defaultFont] {
            let index = try XCTUnwrap(popup.itemArray.firstIndex { $0.representedObject as? String == name })
            popup.selectItem(at: index)
            XCTAssertTrue(popup.sendAction(popup.action, to: popup.target))
            XCTAssertTrue(buttons.allSatisfy { $0.previewFontName == name })
            XCTAssertEqual(buttons.first?.previewFont.fontName, TerminalPreferences.resolvedFont(name, size: 10.5).fontName)
            XCTAssertEqual(Vault.shared.setting("theme"), selected)
        }
    }
    func testNarrowRowKeepsBothCardBordersAlignedWhileMetadataWraps() {
        let selected = AppearanceThemeButton(theme: TermTheme.for("harbor"))
        let other = AppearanceThemeButton(theme: TermTheme.for("nord"))
        selected.state = .on
        let row = AppearanceThemeRow(buttons: [selected, other])
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 700))
        row.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(row)
        let width = row.widthAnchor.constraint(equalToConstant: 282)
        NSLayoutConstraint.activate([width, row.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            row.topAnchor.constraint(equalTo: root.topAnchor)])
        func settle() {
            for _ in 0..<6 { root.layoutSubtreeIfNeeded(); selected.needsLayout = true; other.needsLayout = true; row.layoutSubtreeIfNeeded() }
        }
        settle()
        XCTAssertEqual(selected.frame.height, other.frame.height, accuracy: 1)
        XCTAssertEqual(selected.frame.minY, other.frame.minY, accuracy: 1)
        XCTAssertEqual(selected.frame.width, other.frame.width, accuracy: 1)
        XCTAssertGreaterThan(other.previewRect.minY, selected.previewRect.minY)
        let narrow = row.frame.height
        width.constant = 550; settle()
        XCTAssertLessThan(row.frame.height, narrow)
        XCTAssertEqual(selected.frame.height, other.frame.height, accuracy: 1)
        XCTAssertEqual(selected.previewRect.minY, 9.5, accuracy: 1)
        XCTAssertEqual(other.previewRect.minY, 9.5, accuracy: 1)
    }
}
