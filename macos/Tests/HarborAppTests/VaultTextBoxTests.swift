import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class VaultTextBoxTests: XCTestCase {
    // Frozen Chrome Range samples advance from y=93 to y=112.1875;
    // the computed CSS string is 19.2px, but its used layout stride is 19.1875.
    private let browserLineStride: CGFloat = 19.1875
    private func label(_ view: NSView) throws -> NSTextField {
        try XCTUnwrap(view.subviews.compactMap { $0 as? NSTextField }.first)
    }
    func testHintHasExplicitLineHeight() throws {
        let previous = Theme.mode; defer { Theme.mode = previous; Theme.reapply() }
        Theme.mode = .light
        let box = vHintBox("first line\nsecond line", style: .amber)
        let text = try label(box)
        let paragraph = try XCTUnwrap(text.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(paragraph.minimumLineHeight, browserLineStride)
        XCTAssertEqual(paragraph.maximumLineHeight, browserLineStride)

    }
    func testCodeWrapsByCharacterWithoutMutatingCopyableText() throws {
        let original = "SHA256:" + String(repeating: "aB7/", count: 30)
        let text = try label(vCodeBox(original))
        XCTAssertEqual(text.lineBreakMode, .byCharWrapping)
        XCTAssertEqual(text.stringValue, original)
        XCTAssertTrue(text.isSelectable)
        XCTAssertEqual(text.font?.pointSize, 12.5)
    }
    func testSharedMonoLabelUsesTwelvePointFiveAndTailTruncation() {
        let text = vLabel("SHA256:fixture", mono: true)
        XCTAssertEqual(text.font?.pointSize, 12.5)
        XCTAssertEqual(text.lineBreakMode, .byTruncatingTail)
    }
    func testLongCodeReflowsAtActualWidthAndReservesTheCopyButton() throws {
        let examples = ["SHA256:" + String(repeating: "abcdefgh/12345678", count: 8),
                        "https://localhost/" + String(repeating: "path_segment_without_spaces/", count: 7)]
        for original in examples {
            let copy = HBtn("Copy", sm: true)
            copy.heightAnchor.constraint(equalToConstant: 24).isActive = true
            copy.widthAnchor.constraint(equalToConstant: 56).isActive = true
            let box = vCodeBox(original, trailing: copy)
            let field = try label(box)
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 900))
            root.addSubview(box); box.translatesAutoresizingMaskIntoConstraints = false
            let width = box.widthAnchor.constraint(equalToConstant: 480)
            NSLayoutConstraint.activate([width, box.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                                         box.topAnchor.constraint(equalTo: root.topAnchor)])
            func measure(_ value: CGFloat) -> CGFloat {
                width.constant = value
                for _ in 0..<3 { root.layoutSubtreeIfNeeded(); box.layoutSubtreeIfNeeded() }
                return box.frame.height
            }
            let wide = measure(480), narrow = measure(220), restored = measure(480)
            XCTAssertGreaterThan(narrow, wide)
            XCTAssertEqual(wide, restored, accuracy: 1)
            XCTAssertEqual(field.stringValue, original)
            XCTAssertEqual(copy.frame.midY, field.frame.midY, accuracy: 1)
            let textRect = field.alignmentRect(forFrame: field.frame)
            let copyRect = copy.alignmentRect(forFrame: copy.frame)
            XCTAssertEqual(copyRect.minX - textRect.maxX, 8, accuracy: 0.1)
            XCTAssertGreaterThanOrEqual(copyRect.minY, 10)
            XCTAssertLessThanOrEqual(copyRect.maxY, box.bounds.height-10)
        }
    }

    func testHintKeepsItsParagraphAndFullHeightAfterThemeRefresh() throws {
        let previous = Theme.mode; defer { Theme.mode = previous; Theme.reapply() }
        let box = vHintBox(String(repeating: "long security message ", count: 10))
        let field = try label(box)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 900))
        root.addSubview(box); box.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([box.widthAnchor.constraint(equalToConstant: 260),
            box.leadingAnchor.constraint(equalTo: root.leadingAnchor), box.topAnchor.constraint(equalTo: root.topAnchor)])
        for _ in 0..<3 { root.layoutSubtreeIfNeeded(); box.layoutSubtreeIfNeeded() }
        let width = field.alignmentRect(forFrame: field.frame).width
        let required = field.attributedStringValue.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        XCTAssertGreaterThan(required, browserLineStride * 3)
        XCTAssertGreaterThanOrEqual(field.frame.height, ceil(required)-1)
        Theme.mode = .dark; Theme.reapply()
        let paragraph = try XCTUnwrap(field.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(paragraph.maximumLineHeight, browserLineStride)
        XCTAssertEqual(field.textColor, Theme.hintBlueFg.color)
    }
}
