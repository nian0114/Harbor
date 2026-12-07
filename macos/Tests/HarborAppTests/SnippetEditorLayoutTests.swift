import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SnippetEditorLayoutTests: XCTestCase {
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    private func openPageEditor() throws -> (NSWindow, NSWindow) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let page = SnippetsPage(frame: window.contentView!.bounds)
        window.contentView = page; page.devOpenEditor()
        return (window, try XCTUnwrap(NSApp.windows.first { $0.sheetParent === window }))
    }
    private func cleanup(_ parent: NSWindow, _ sheet: NSWindow) {
        DialogRegistry.shared.untrack(sheet)
        if sheet.sheetParent != nil { parent.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
        sheet.orderOut(nil); parent.close()
    }
    func testNewEditorUsesVisibleLabelsAndSharedActionsInAShortWindow() throws {
        let (parent, sheet) = try openPageEditor(); defer { cleanup(parent, sheet) }
        let modal = try XCTUnwrap(sheet.contentView as? HModal)
        for _ in 0..<5 { modal.layoutSubtreeIfNeeded() }
        XCTAssertEqual(sheet.frame.width, 540, accuracy: 0.5)
        XCTAssertLessThanOrEqual(sheet.frame.height, 412.8)
        let title = try XCTUnwrap(descendants(modal).compactMap { $0 as? NSTextField }
            .first { $0.accessibilityIdentifier() == "snip-title" })
        XCTAssertTrue(title.superview is ModalFieldBox)
        XCTAssertTrue(descendants(modal).compactMap { $0 as? NSTextField }
            .contains { $0.stringValue == L("命令内容（支持 {{变量}} 占位）") })
        let buttons = modal.foot.arrangedSubviews.compactMap { $0 as? HBtn }
        XCTAssertEqual(buttons.count, 2)
        XCTAssertEqual(buttons.last?.style, .primary)
        XCTAssertTrue(modal.bounds.contains(modal.foot.frame))
    }
    func testCommandInputUsesTheSameFocusSurfaceAsOtherFields() throws {
        let (parent, sheet) = try openPageEditor(); defer { cleanup(parent, sheet) }
        let editor = try XCTUnwrap(descendants(sheet.contentView!).compactMap { $0 as? NSTextView }
            .first { $0.accessibilityIdentifier() == "snip-body" })
        var ancestor = editor.superview
        while let view = ancestor, !(view is ModalFieldBox) { ancestor = view.superview }
        let box = try XCTUnwrap(ancestor as? ModalFieldBox)
        XCTAssertTrue(sheet.makeFirstResponder(editor))
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: sheet)
        XCTAssertTrue(box.isInputFocused)
        XCTAssertEqual(box.layer?.borderColor, Theme.blue.color.cgColor)
        XCTAssertEqual(editor.font?.pointSize, 13)
        XCTAssertEqual(editor.textContainer?.lineFragmentPadding, 0)
    }
}
