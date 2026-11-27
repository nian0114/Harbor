import AppKit
import XCTest
@testable import Harbor

final class SnippetWrappingTests: XCTestCase {
    func testCodePreservesWhitespaceAndReflowsLongWordsAtRealWidth() throws {
        let original = "echo    first\n  https://localhost/" + String(repeating: "abcdefgh12345678/", count: 18) + "\n\n  echo last"
        let card = SnippetCard(title: "Fixture", body: original, scope: "Global")
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let field = try XCTUnwrap(descendants(card).compactMap { $0 as? VWrappingLabel }.first)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 1200))
        root.addSubview(card); card.translatesAutoresizingMaskIntoConstraints = false
        let width = card.widthAnchor.constraint(equalToConstant: 620)
        NSLayoutConstraint.activate([width, card.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                                     card.topAnchor.constraint(equalTo: root.topAnchor)])
        func measure(_ value: CGFloat) -> CGFloat {
            width.constant = value
            for _ in 0..<4 { root.layoutSubtreeIfNeeded(); card.layoutSubtreeIfNeeded() }
            let textWidth = field.alignmentRect(forFrame: field.frame).width
            XCTAssertEqual(field.preferredMaxLayoutWidth, textWidth, accuracy: 0.5)
            XCTAssertEqual(field.stringValue, original)
            let required = field.attributedStringValue.boundingRect(
                with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]).height
            XCTAssertGreaterThanOrEqual(field.bounds.height, ceil(required)-1)
            return card.frame.height
        }
        let wide = measure(620), narrow = measure(330), restored = measure(620)
        XCTAssertGreaterThan(narrow, wide)
        XCTAssertEqual(wide, restored, accuracy: 1)
        XCTAssertEqual(field.font?.familyName, "Menlo")
        XCTAssertEqual(field.font?.pointSize, 12)
    }
}
