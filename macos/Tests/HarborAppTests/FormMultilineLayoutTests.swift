import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class FormMultilineLayoutTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func assertTextareaGap(_ editor: NSTextView, height: CGFloat, file: StaticString = #filePath, line: UInt = #line) throws {
        var ancestor = editor.superview
        while let view = ancestor, !(view is ModalFieldBox) { ancestor = view.superview }
        let box = try XCTUnwrap(ancestor as? ModalFieldBox)
        let group = try XCTUnwrap(box.superview as? VFlippedStack)
        let rect = group.convert(box.bounds, from: box)
        XCTAssertEqual(box.bounds.height, height, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(group.bounds.height - rect.maxY, 3, accuracy: 0.01, file: file, line: line)
        let label = try XCTUnwrap(group.arrangedSubviews.first as? NSTextField)
        let caption = group.convert(label.alignmentRect(forFrame: label.frame), from: label.superview!)
        XCTAssertEqual(rect.minY - caption.maxY, 5, accuracy: 0.01, file: file, line: line)
    }

    func testSnippetTextareaKeepsBaselineSpaceAndNextFieldPositionAcrossResize() throws {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let draft = "  printf '\tretained {{service}}'\n\n"
        let body = SnippetEditor(draft: .init(id: nil, title: "retained", body: draft, scope: "global", run: true),
                                 hosts: [], save: { _ in false }, didSave: {})
        let modal = HModal(title: "Textarea fixture")
        body.install(in: modal); modal.present(kind: "textarea-fixture", in: parent) { _ in }
        defer { modal.dismiss(false); parent.close() }
        let editor = try XCTUnwrap(all(body).compactMap { $0 as? SnippetCommandTextView }.first)
        let scope = try XCTUnwrap(all(body).first { $0.accessibilityIdentifier() == "snip-run" })
        XCTAssertTrue(modal.window!.makeFirstResponder(editor))
        let selection = NSRange(location: 2, length: 6); editor.setSelectedRange(selection)
        for width: CGFloat in [1400, 340, 1400] {
            parent.setContentSize(NSSize(width: width, height: 900)); modal.refitToContent()
            for _ in 0..<6 { modal.layoutSubtreeIfNeeded() }
            try assertTextareaGap(editor, height: 68)
            let box = try XCTUnwrap(all(body).first { $0.accessibilityIdentifier() == "snip-body-box" })
            let group = try XCTUnwrap(box.superview)
            let next = try XCTUnwrap(scope.superview)
            let a = body.convert(group.bounds, from: group), b = body.convert(next.bounds, from: next)
            XCTAssertEqual(a.minY - b.maxY, 13, accuracy: 0.01)
            XCTAssertTrue(modal.window?.firstResponder === editor)
            XCTAssertEqual(editor.selectedRange(), selection); XCTAssertEqual(editor.string, draft)
            XCTAssertEqual(box.bounds.height, 68, accuracy: 0.01)
        }
    }

    func testWatchRulesAndTesterReserveSpaceWithoutChangingDocumentOrInputHeight() throws {
        _ = NSApplication.shared
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: .borderless, backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let leaf = TermTab(title: "Baseline fixture", view: parent.contentView!)
        WatchDialog.present(leaf: leaf)
        let watch = try XCTUnwrap(NSApp.windows.first { $0.sheetParent === parent }?.contentView as? HModal)
        defer { watch.dismiss(false); parent.close(); withExtendedLifetime(leaf) {} }
        try XCTUnwrap(all(watch).compactMap { $0 as? ModalAdvancedSection }.first).setExpanded(true)
        let rules = try XCTUnwrap(all(watch).compactMap { $0 as? NSTextView }.first)
        rules.string = "  draft [\n\tretained"; rules.setSelectedRange(NSRange(location: 2, length: 4))
        for _ in 0..<6 { watch.layoutSubtreeIfNeeded() }
        try assertTextareaGap(rules, height: 52)
        WatchTester.present(leaf: leaf, signals: leaf.watchSignals, in: watch.window)
        let tester = try XCTUnwrap(NSApp.windows.first { $0.sheetParent === watch.window }?.contentView as? HModal)
        let sample = try XCTUnwrap(all(tester).compactMap { $0 as? NSTextView }.first)
        for _ in 0..<6 { tester.layoutSubtreeIfNeeded() }
        try assertTextareaGap(sample, height: 140)
        tester.dismiss(false)
        XCTAssertEqual(rules.string, "  draft [\n\tretained")
        XCTAssertEqual(rules.selectedRange(), NSRange(location: 2, length: 4))
    }
}
