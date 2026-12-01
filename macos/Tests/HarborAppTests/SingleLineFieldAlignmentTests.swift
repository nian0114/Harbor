import AppKit
import XCTest
@testable import Harbor

final class SingleLineFieldAlignmentTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func settle(_ view: NSView) {
        for _ in 0..<3 { view.layoutSubtreeIfNeeded() }
    }
    private func check(_ field: NSTextField, in window: NSWindow,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let box = try XCTUnwrap(field.superview, file: file, line: line)
        window.makeFirstResponder(nil)
        let alignment = field.alignmentRect(forFrame: field.frame)
        XCTAssertEqual(alignment.height, field.intrinsicContentSize.height, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(alignment.midY, box.bounds.midY, accuracy: 0.5, file: file, line: line)
        if let placeholder = field.placeholderAttributedString, placeholder.length > 0 {
            XCTAssertEqual((placeholder.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize,
                           field.font?.pointSize, file: file, line: line)
        }
        XCTAssertTrue(window.makeFirstResponder(field), file: file, line: line)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView, file: file, line: line)
        editor.selectAll(nil)
        editor.insertText("主机 Search 123", replacementRange: editor.selectedRange())
        settle(window.contentView!)
        let container = try XCTUnwrap(editor.textContainer, file: file, line: line)
        let manager = try XCTUnwrap(editor.layoutManager, file: file, line: line)
        manager.ensureLayout(for: container)
        let text = manager.usedRect(for: container).offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y)
        let renderedLine = editor.convert(text, to: box)
        XCTAssertEqual(renderedLine.midY, box.bounds.midY, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(renderedLine.height, field.intrinsicContentSize.height, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(editor.string, "主机 Search 123", file: file, line: line)
        // Resize while editing must preserve the editor, its selection and line.
        editor.setSelectedRange(NSRange(location: 3, length: 6))
        window.setContentSize(NSSize(width: 640, height: 600)); settle(window.contentView!)
        XCTAssertTrue(field.currentEditor() === editor, file: file, line: line)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 3, length: 6), file: file, line: line)
        let resized = editor.convert(manager.usedRect(for: container).offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y), to: box)
        XCTAssertEqual(resized.midY, box.bounds.midY, accuracy: 0.5, file: file, line: line)
    }

    func testNewTabAndHostsKeepPlaceholderAndNativeEditorCentered() throws {
        for page in [NewTabPage() as NSView, HostsPage(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = page
            defer { window.close() }
            settle(page)
            let field = try XCTUnwrap(descendants(page).compactMap { $0 as? NSTextField }.first {
                ["new-tab-search", "hosts-search"].contains($0.accessibilityIdentifier())
            })
            try check(field, in: window)
            if page is NewTabPage {
                let hint = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "new-tab-escape" })
                let text = try XCTUnwrap(hint.subviews.first as? NSTextField)
                XCTAssertFalse(text.isEditable)
                XCTAssertEqual(text.font?.pointSize, 10)
                XCTAssertEqual(text.frame.height, text.intrinsicContentSize.height, accuracy: 0.5)
                XCTAssertEqual(text.frame.midY, hint.bounds.midY, accuracy: 0.5)
                XCTAssertEqual(hint.frame.midY, hint.superview!.bounds.midY, accuracy: 0.5)
            }
        }
    }

    func testSharedVaultSearchKeepsItsNativeLineCenteredAtDifferentHeights() throws {
        for height: CGFloat in [34, 36, 40] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; defer { window.close() }
            let field = VField(placeholder: "搜索 Search", width: 300)
            field.frame = NSRect(x: 20, y: 20, width: 300, height: height)
            window.contentView!.addSubview(field); settle(field)
            let alignment = field.entry.alignmentRect(forFrame: field.entry.frame)
            XCTAssertEqual(alignment.minX, 12, accuracy: 0.5)
            XCTAssertEqual(alignment.maxX, field.bounds.maxX - 12, accuracy: 0.5)
            try check(field.entry, in: window)
        }
    }
}
