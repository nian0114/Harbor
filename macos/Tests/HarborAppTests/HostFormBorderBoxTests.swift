import AppKit
import HarborKit
import XCTest
@testable import Harbor
final class HostFormBorderBoxTests: XCTestCase {
    private func all(_ v: NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
    func testIndependentHostFormInsetsItsChromeAndKeepsDraftFocusAndActionsOnResize() throws {
        let window = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let form = HostForm(frame: window.contentView!.bounds); window.contentView = form
        let address = try XCTUnwrap(all(form).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hf-address" })
        address.stringValue = "border-fixture.invalid"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: address))
        form.initialField.stringValue = "keep-this-draft"
        XCTAssertTrue(window.makeFirstResponder(form.initialField))
        let editor = try XCTUnwrap(form.initialField.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 2, length: 4))
        var saved: [String] = [], cancelled = 0
        form.onSave = { record, _ in saved.append(record.address) }; form.onCancel = { cancelled += 1 }
        for width: CGFloat in [520, 320, 520] {
            window.setContentSize(NSSize(width: width, height: 640))
            for _ in 0..<8 { form.layoutSubtreeIfNeeded() }
            let views = all(form)
            let close = try XCTUnwrap(views.compactMap { $0 as? ModalCloseButton }.first)
            let scroll = try XCTUnwrap(views.compactMap { $0 as? NSScrollView }.first)
            let save = try XCTUnwrap(views.first { $0.accessibilityIdentifier() == "hf-save" } as? HBtn)
            let first = try XCTUnwrap(views.first { $0.accessibilityIdentifier() == "hf-proto" }?.superview)
            func rect(_ v: NSView) -> NSRect { form.convert(v.bounds, from: v) }
            XCTAssertEqual(form.layer?.borderWidth, 1)
            XCTAssertEqual(form.layer?.cornerRadius, 14)
            XCTAssertEqual(form.layer?.borderColor, Theme.c("overlayBorder").color.cgColor)
            XCTAssertEqual(width-rect(close).maxX, 23, accuracy: 0.01)
            XCTAssertEqual(form.bounds.maxY-rect(close).maxY, 19, accuracy: 0.01)
            XCTAssertEqual(scroll.frame.minX, 1, accuracy: 0.01)
            XCTAssertEqual(scroll.frame.width, width-2, accuracy: 0.01)
            XCTAssertEqual(scroll.documentView?.bounds.width, width-2)
            XCTAssertEqual(rect(first).minX, 23, accuracy: 0.01)
            XCTAssertEqual(width-rect(save).maxX, 23, accuracy: 0.01)
            XCTAssertEqual(rect(save).minY, 21, accuracy: 0.01)
            XCTAssertTrue(form.bounds.contains(rect(save)))
            XCTAssertEqual(form.initialField.stringValue, "keep-this-draft")
            XCTAssertTrue((window.firstResponder as? NSTextView)?.delegate === form.initialField)
            XCTAssertEqual((window.firstResponder as? NSTextView)?.selectedRange(), NSRange(location: 2, length: 4))
            save.performClick(nil)
        }
        XCTAssertEqual(saved, Array(repeating: "border-fixture.invalid", count: 3))
        try XCTUnwrap(all(form).compactMap { $0 as? ModalCloseButton }.first).performClick(nil)
        XCTAssertEqual(cancelled, 1)
    }
}
