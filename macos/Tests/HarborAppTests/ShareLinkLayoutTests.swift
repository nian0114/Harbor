import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class ShareLinkLayoutTests: XCTestCase {
    func testLongLiveLinkWrapsAndShrinksWithoutMovingOrReplacingCopyAction() throws {
        let board = NSPasteboard(name: .init("HarborShareWrap-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        let text = "harbor://share/PUBLIC0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#k=PUBLIC0123456789"
        var current: String? = text
        let field = ShareLinkField(value: { current }, write: { ClipboardCopy.write($0, to: board) })
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 900))
        root.addSubview(field); field.translatesAutoresizingMaskIntoConstraints = false
        let width = field.widthAnchor.constraint(equalToConstant: 476)
        NSLayoutConstraint.activate([width, field.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                                     field.topAnchor.constraint(equalTo: root.topAnchor)])
        let button = field.copyButton
        for size: CGFloat in [476, 280, 476] {
            width.constant = size; field.link = text
            for _ in 0..<8 { root.layoutSubtreeIfNeeded() }
            let label = field.label.alignmentRect(forFrame: field.label.frame)
            XCTAssertEqual(label.minX, 14, accuracy: 0.01)
            XCTAssertEqual(size-button.frame.maxX, 14, accuracy: 0.01)
            XCTAssertEqual(button.frame.minX-label.maxX, 8, accuracy: 0.01)
            XCTAssertEqual(label.width, size-28-button.frame.width-8, accuracy: 0.01)
            // Frozen Chrome: Menlo12.5, available370/174, first line49/23.
            let typesetter = CTTypesetterCreateWithAttributedString(field.label.attributedStringValue)
            XCTAssertEqual(CTTypesetterSuggestClusterBreak(typesetter, 0, Double(label.width)), size == 476 ? 49 : 23)
            XCTAssertEqual(field.bounds.height, size == 476 ? 67 : 97, accuracy: 0.01)
            XCTAssertEqual(field.label.lineBreakMode, .byCharWrapping)
            XCTAssertTrue(field.label.isSelectable); XCTAssertEqual(field.label.stringValue, text)
            button.performClick(nil); XCTAssertEqual(board.string(forType: .string), text)
            XCTAssertTrue(field.copyButton === button)
            field.link = "harbor://share/PUBLIC"
            for _ in 0..<8 { root.layoutSubtreeIfNeeded() }
            XCTAssertEqual(field.bounds.height, 49, accuracy: 0.01)
            XCTAssertEqual(button.titleText, L("复制"))
        }
        current = nil; field.link = nil
        XCTAssertFalse(button.isEnabled)
        XCTAssertTrue(field.label.stringValue.isEmpty)
        XCTAssertEqual(board.string(forType: .string), text)
    }
}
