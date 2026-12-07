import AppKit
import CoreText
import XCTest
@testable import Harbor

final class FormMultilineTypographyTests: XCTestCase {
    private func editors() -> [NSTextView] {
        let snippet = SnippetBodyEditor().editor
        let rules = NSTextView(), sample = NSTextView()
        // Retain the scroll/document during construction; each returned editor
        // retains its own text system after the wrapper leaves this scope.
        _ = WatchTextEditor.scroll(editor: rules, width: 470, height: 74)
        _ = WatchTextEditor.scroll(editor: sample, width: 430, height: 138)
        return [snippet, rules, sample]
    }

    func testEditableTextUsesProportionalSystemLatinAndPublicChineseFallback() throws {
        for editor in editors().dropFirst() {
            let font = try XCTUnwrap(editor.font)
            XCTAssertEqual(font.pointSize, 13)
            XCTAssertEqual(font.familyName, NSFont.systemFont(ofSize: 13).familyName)
            let narrow = ("iiii" as NSString).size(withAttributes: [.font: font]).width
            let wide = ("WWWW" as NSString).size(withAttributes: [.font: font]).width
            XCTAssertGreaterThan(wide, narrow * 2)
            let chinese = "\u{4e2d}\u{6587}\u{ff0c}" as CFString
            let resolved = CTFontCreateForString(font, chinese, CFRange(location: 0, length: 3))
            XCTAssertEqual(CTFontCopyPostScriptName(resolved) as String, "PingFangSC-Regular")
        }
    }

    func testCommandEditorUsesMonospaceWithPublicChineseFallback() throws {
        let font = try XCTUnwrap(SnippetBodyEditor().editor.font)
        let narrow = ("iiii" as NSString).size(withAttributes: [.font: font]).width
        let wide = ("WWWW" as NSString).size(withAttributes: [.font: font]).width
        XCTAssertEqual(narrow, wide, accuracy: 0.01)
        XCTAssertEqual(font.pointSize, 13)
        let chinese = "\u{4e2d}\u{6587}" as CFString
        let resolved = CTFontCreateForString(font, chinese, CFRange(location: 0, length: 2))
        XCTAssertEqual(CTFontCopyPostScriptName(resolved) as String, "PingFangSC-Regular")
    }

    func testPlainEditingAndUndoKeepWhitespaceUnicodeAndSelection() throws {
        let draft = "  printf '\t\u{4e2d}\u{6587} {{service}}'\n\n  echo done  \n"
        for editor in editors() {
            XCTAssertTrue(editor.allowsUndo, "The production editor must enable native undo")
            let selected = NSRange(location: 2, length: 6)
            XCTAssertFalse(editor.isRichText)
            XCTAssertFalse(editor.isAutomaticQuoteSubstitutionEnabled)
            XCTAssertFalse(editor.isAutomaticDashSubstitutionEnabled)
            XCTAssertFalse(editor.isAutomaticTextReplacementEnabled)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 200),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = editor
            defer { window.close() }
            editor.string = draft; editor.undoManager?.removeAllActions()
            editor.setSelectedRange(selected)
            editor.insertText("echo", replacementRange: selected)
            XCTAssertEqual(editor.string, (draft as NSString).replacingCharacters(in: selected, with: "echo"))
            XCTAssertEqual(editor.selectedRange(), NSRange(location: selected.location + 4, length: 0))
            let manager = try XCTUnwrap(editor.undoManager)
            XCTAssertTrue(manager.canUndo)
            manager.undo()
            XCTAssertEqual(editor.string, draft)
            XCTAssertTrue(manager.canRedo)
            manager.redo()
            XCTAssertEqual(editor.string, (draft as NSString).replacingCharacters(in: selected, with: "echo"))
            manager.undo()
            XCTAssertEqual(editor.string, draft)
            // AppKit may restore the selection or collapse it depending on
            // text-view ownership; either must remain inside the exact draft.
            XCTAssertLessThanOrEqual(NSMaxRange(editor.selectedRange()), (draft as NSString).length)
            XCTAssertEqual((editor.typingAttributes[.font] as? NSFont)?.pointSize, 13)
        }
    }
}
