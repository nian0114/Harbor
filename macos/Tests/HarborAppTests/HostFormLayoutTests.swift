import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostFormLayoutTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func settle(_ view: NSView) { for _ in 0..<5 { view.layoutSubtreeIfNeeded() } }
    func testValidationReflowPreservesTheActiveSelection() throws {
        let window = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let form = HostForm(frame: window.contentView!.bounds); window.contentView = form
        let address = try XCTUnwrap(descendants(form).compactMap { $0 as? NSTextField }.first {
            $0.accessibilityIdentifier() == "hf-address" })
        XCTAssertTrue(window.makeFirstResponder(address))
        address.stringValue = "fixture.example"
        let editor = try XCTUnwrap(address.currentEditor() as? NSTextView)
        editor.string = address.stringValue
        editor.setSelectedRange(NSRange(location: 2, length: 4))
        // Clearing the initial required-address error rebuilds its row.
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: address))
        XCTAssertTrue(address.currentEditor() === window.firstResponder)
        XCTAssertEqual((address.currentEditor() as? NSTextView)?.selectedRange(), NSRange(location: 2, length: 4))
        XCTAssertEqual(address.stringValue, "fixture.example")
    }
    func testSyncDisclosureStaysVisibleWithSaveAtBothScrollEdges() throws {
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 412))
        settle(form)
        let hint = try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == "hf-sync-hint" })
        let save = try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == "hf-save" })
        let scroll = try XCTUnwrap(descendants(form).compactMap { $0 as? NSScrollView }.first)
        XCTAssertNil(hint.enclosingScrollView)
        let expected = form.convert(hint.bounds, from: hint)
        XCTAssertTrue(form.bounds.contains(expected))
        let saveRect = form.convert(save.bounds, from: save)
        XCTAssertEqual(expected.minY-saveRect.maxY, 20, accuracy: 0.5)
        XCTAssertEqual(saveRect.minY, 20, accuracy: 0.5)
        XCTAssertEqual(scroll.frame.minY, expected.maxY, accuracy: 0.5)
        for offset: CGFloat in [0, scroll.documentView!.bounds.height, 0] {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: offset)); settle(form)
            XCTAssertEqual(form.convert(hint.bounds, from: hint), expected)
            XCTAssertTrue(form.bounds.contains(form.convert(save.bounds, from: save)))
        }
    }
    func testNarrowSyncDisclosureWrapsWithoutClippingAndRestoresItsHeight() throws {
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 412))
        settle(form)
        let hint = try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == "hf-sync-hint" })
        let label = try XCTUnwrap(descendants(hint).compactMap { $0 as? NSTextField }.first)
        let original = label.stringValue, wide = hint.frame.height
        form.setFrameSize(NSSize(width: 320, height: 412)); settle(form)
        XCTAssertGreaterThan(hint.frame.height, wide)
        let paragraph = try XCTUnwrap(label.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(paragraph.maximumLineHeight, 19.2)
        let required = label.attributedStringValue.boundingRect(with: NSSize(width: label.alignmentRect(forFrame: label.frame).width,
            height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        XCTAssertGreaterThanOrEqual(label.frame.height, ceil(required)-1)
        XCTAssertEqual(label.stringValue, original)
        XCTAssertTrue(form.bounds.contains(form.convert(hint.bounds, from: hint)))
        form.setFrameSize(NSSize(width: 520, height: 412)); settle(form)
        XCTAssertEqual(hint.frame.height, wide, accuracy: 1)
    }
}
