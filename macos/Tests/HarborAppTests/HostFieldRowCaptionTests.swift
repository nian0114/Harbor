import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostFieldRowCaptionTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func label(_ text: String, in form: HostForm) throws -> FormFieldLabel {
        try XCTUnwrap(all(form).compactMap { $0 as? FormFieldLabel }.first { $0.stringValue == text })
    }
    private func control<T: NSView>(_ id: String, in form: HostForm, as type: T.Type) throws -> T {
        try XCTUnwrap(all(form).first { $0.accessibilityIdentifier() == id } as? T)
    }
    private func rect(_ view: NSView, in form: HostForm) -> NSRect {
        if let label = view as? FormFieldLabel {
            return form.convert(label.alignmentRect(forFrame: label.frame), from: label.superview)
        }
        return form.convert(view.bounds, from: view)
    }
    private func check(_ form: HostForm) throws {
        let user = try control("hf-user", in: form, as: NSTextField.self)
        let alias = try control("hf-alias", in: form, as: NSTextField.self)
        let a = try label(L("用户名（可选）"), in: form), b = try label(L("别名（可选）"), in: form)
        let ar = rect(a, in: form), br = rect(b, in: form)
        let ab = rect(try XCTUnwrap(user.superview), in: form), bb = rect(try XCTUnwrap(alias.superview), in: form)
        XCTAssertEqual(ab.minY, bb.minY, accuracy: 0.01)
        XCTAssertEqual(ar.minY - ab.maxY, 5, accuracy: 0.01)
        XCTAssertEqual(br.minY - bb.maxY, 5, accuracy: 0.01)
        XCTAssertEqual(ab.height, bb.height, accuracy: 0.01)
        let group = rect(try label(L("分组"), in: form), in: form)
        XCTAssertLessThan(group.maxY, min(ab.minY, bb.minY))
    }
    private func english() throws -> (Lang.Choice, String, [String: String]?) {
        let saved = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        let buildRoot = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let bundle = try XCTUnwrap(Bundle(url: buildRoot.appendingPathComponent("Harbor.app")))
        Lang.apply("en", bundle: bundle)
        XCTAssertEqual(L("分组"), "Group")
        return saved
    }
    func testShortCaptionKeepsFivePointGapBesideWrappedEnglishUsername() throws {
        let saved = try english()
        defer { Lang.apply(saved.0.rawValue, preferredLanguages: [saved.1], enTable: saved.2) }
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 280, height: 640))
        for _ in 0..<5 { form.layoutSubtreeIfNeeded() }
        let user = try label(L("用户名（可选）"), in: form), group = try label(L("别名（可选）"), in: form)
        XCTAssertGreaterThanOrEqual(user.alignmentRect(forFrame: user.frame).height, group.alignmentRect(forFrame: group.frame).height)
        try check(form)
    }
    func testEnglishOptionalUsernamePlaceholderFitsWithoutTruncation() throws {
        let saved = try english()
        defer { Lang.apply(saved.0.rawValue, preferredLanguages: [saved.1], enTable: saved.2) }
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 540, height: 640))
        for _ in 0..<3 { form.layoutSubtreeIfNeeded() }
        let user = try control("hf-user", in: form, as: NSTextField.self)
        let placeholder = user.placeholderAttributedString?.string ?? user.placeholderString ?? ""
        XCTAssertFalse(placeholder.isEmpty)
        let width = (placeholder as NSString).size(withAttributes: [.font: user.font ?? .systemFont(ofSize: 13)]).width
        XCTAssertLessThanOrEqual(width, user.bounds.width,
            "The English placeholder must fit the actual input width without an ellipsis")
    }
    func testNarrowAndWideReflowKeepUserEditorAndGroupSelectionWithNaturalRowBottom() throws {
        let saved = try english()
        defer { Lang.apply(saved.0.rawValue, preferredLanguages: [saved.1], enTable: saved.2) }
        let window = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                                      styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let form = HostForm(frame: window.contentView!.bounds); window.contentView = form
        let user = try control("hf-user", in: form, as: NSTextField.self)
        let group = try control("hf-group", in: form, as: NSPopUpButton.self)
        let address = try control("hf-address", in: form, as: NSTextField.self)
        address.stringValue = "caption.fixture"; user.stringValue = "alice"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: address))
        group.selectItem(at: min(1, group.numberOfItems - 1)); let selected = group.selectedItem?.title
        XCTAssertTrue(window.makeFirstResponder(user))
        let editor = try XCTUnwrap(user.currentEditor() as? NSTextView), range = NSRange(location: 1, length: 3)
        editor.setSelectedRange(range)
        for width: CGFloat in [280, 320, 520] {
            window.setContentSize(NSSize(width: width, height: 640))
            for _ in 0..<5 { form.layoutSubtreeIfNeeded() }
            try check(form)
            XCTAssertTrue(window.firstResponder === editor); XCTAssertEqual(editor.selectedRange(), range)
            XCTAssertEqual(user.stringValue, "alice"); XCTAssertEqual(group.selectedItem?.title, selected)
            XCTAssertTrue(all(form).contains { $0 === user }); XCTAssertTrue(all(form).contains { $0 === group })
        }
    }
}
