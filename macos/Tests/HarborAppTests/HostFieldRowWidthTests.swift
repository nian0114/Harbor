import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostFieldRowWidthTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func box(_ id: String, in form: HostForm) throws -> NSView {
        try XCTUnwrap(all(form).first { $0.accessibilityIdentifier() == id }?.superview)
    }
    private func check(_ form: HostForm, width: CGFloat, file: StaticString = #filePath, line: UInt = #line) throws {
        for (left, right, weight) in [("hf-address", "hf-port", CGFloat(2.1/0.8)), ("hf-port", "hf-proto", CGFloat(0.8/1.1)), ("hf-user", "hf-alias", CGFloat(1))] {
            let a = try box(left, in: form), b = try box(right, in: form)
            let ar = form.convert(a.bounds, from: a), br = form.convert(b.bounds, from: b)
            XCTAssertEqual(ar.width, br.width * weight, accuracy: 0.03, file: file, line: line)
            XCTAssertEqual(br.minX - ar.maxX, 11, accuracy: 0.01, file: file, line: line)
            XCTAssertGreaterThanOrEqual(ar.minX, 23, file: file, line: line)
            XCTAssertLessThanOrEqual(br.maxX, width-23+0.01, file: file, line: line)
        }
        let start = try box("hf-address", in: form), end = try box("hf-proto", in: form)
        XCTAssertEqual(form.convert(end.bounds, from: end).maxX-form.convert(start.bounds, from: start).minX, width-46, accuracy: 0.01, file: file, line: line)
    }
    func testEqualAndWeightedColumnsKeepTheirRatiosAtOddAndFractionalWidths() throws {
        for width: CGFloat in [520, 321, 320, 280, 519.5] {
            let form = HostForm(frame: NSRect(x: 0, y: 0, width: width, height: 640))
            for _ in 0..<5 { form.layoutSubtreeIfNeeded() }
            try check(form, width: width)
        }
    }
    func testValidationAndResizeKeepTheSameControlsDraftSelectionAndColumnRatios() throws {
        let window = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                                      styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let form = HostForm(frame: window.contentView!.bounds); window.contentView = form
        let address = try XCTUnwrap(all(form).first { $0.accessibilityIdentifier() == "hf-address" } as? NSTextField)
        let port = try XCTUnwrap(all(form).first { $0.accessibilityIdentifier() == "hf-port" } as? NSTextField)
        address.stringValue = "field-row.example"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: address))
        XCTAssertTrue(window.makeFirstResponder(address))
        let editor = try XCTUnwrap(address.currentEditor() as? NSTextView), selection = NSRange(location: 2, length: 4)
        editor.setSelectedRange(selection)
        port.stringValue = "0"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: port))
        for width: CGFloat in [321, 320, 280, 520] {
            window.setContentSize(NSSize(width: width, height: 640))
            for _ in 0..<5 { form.layoutSubtreeIfNeeded() }
            try check(form, width: width)
            XCTAssertTrue(all(form).contains { $0 === address }); XCTAssertTrue(all(form).contains { $0 === port })
            XCTAssertTrue(window.firstResponder === editor); XCTAssertEqual(editor.selectedRange(), selection)
            XCTAssertEqual(address.stringValue, "field-row.example"); XCTAssertEqual(port.stringValue, "0")
            XCTAssertFalse(try XCTUnwrap(all(form).first { $0.accessibilityIdentifier() == "hf-save" } as? NSButton).isEnabled)
        }
    }
}
