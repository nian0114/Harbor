import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TerminalPublicFontTests: XCTestCase {
    func testDefaultFontUsesBrowserPublicAdvanceInBothGridAndThemeCards() throws {
        // Independent frozen Chrome measurements on a Mac without optional
        // SF Mono/JetBrains files. Keep the golden conditional on that setup.
        guard NSFont(name: "SFMono-Regular", size: 13) == nil,
              NSFont(name: "SF Mono", size: 13) == nil,
              NSFont(name: "JetBrainsMono-Regular", size: 13) == nil,
              NSFont(name: "JetBrains Mono", size: 13) == nil,
              NSFont(name: "Menlo", size: 13) != nil else {
            throw XCTSkip("Browser Menlo fallback golden requires no optional named monospace fonts")
        }
        let terminal = TerminalView()
        let card = AppearanceThemeButton(theme: TermTheme.for("harbor"))
        XCTAssertEqual(terminal.appearanceInfo["resolvedFont"] as? String, "Menlo-Regular")
        XCTAssertEqual(card.previewFont.fontName, "Menlo-Regular")
        XCTAssertEqual(terminal.cellSizePx().width*10, 78.28125, accuracy: 1.0/64)
        XCTAssertEqual(("MMMMMMMMMM" as NSString).size(withAttributes: [.font: card.previewFont]).width,
                       63.21875, accuracy: 1.0/64)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 500))
        root.addSubview(card); card.translatesAutoresizingMaskIntoConstraints = false
        let width = card.widthAnchor.constraint(equalToConstant: 213)
        NSLayoutConstraint.activate([width, card.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                                     card.topAnchor.constraint(equalTo: root.topAnchor)])
        for value: CGFloat in [213, 139, 213] {
            width.constant = value
            for _ in 0..<8 { root.layoutSubtreeIfNeeded(); card.needsLayout = true; card.layoutSubtreeIfNeeded() }
            // At213 the27-character Reading line fits172px with Menlo;
            // the wider private UI face introduces an entire extra line.
            if value == 213 { XCTAssertEqual(card.previewRect.height, 71.675, accuracy: 0.001) }
            else { XCTAssertGreaterThan(card.previewRect.height, 71.675) }
        }
    }
}
