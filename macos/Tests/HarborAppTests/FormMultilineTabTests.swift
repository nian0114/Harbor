import AppKit
import XCTest
@testable import Harbor

final class FormMultilineTabTests: XCTestCase {
    private func editors() -> [NSTextView] {
        let rules = NSTextView(), sample = NSTextView()
        _ = WatchTextEditor.scroll(editor: rules, width: 560, height: 74)
        _ = WatchTextEditor.scroll(editor: sample, width: 560, height: 138)
        return [rules, sample]
    }
    private func positions(_ editor: NSTextView, text: String) throws -> [CGFloat] {
        editor.string = text
        editor.setFrameSize(NSSize(width: 1000, height: 200))
        let container = try XCTUnwrap(editor.textContainer), manager = try XCTUnwrap(editor.layoutManager)
        container.containerSize = NSSize(width: 1000, height: CGFloat.greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        let source = text as NSString
        return (0..<source.length).filter { source.character(at: $0) == 88 }.map {
            let glyph = manager.glyphIndexForCharacter(at: $0)
            return manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minX
                + manager.location(forGlyphAt: glyph).x
        }
    }
    func testActualGlyphPositionsMatchBrowserEightSpaceTabStops() throws {
        // Frozen CSS,13px inherited SF font: browser tab-size8 gives29.25px.
        // Measure real text layout, including wide/narrow Latin and CJK runs.
        let cases: [(String, [CGFloat])] = [
            ("\tX\tend", [29.25]), ("iiii\tX\tend", [29.25]),
            ("WWWW\tX\tend", [58.5]), ("\t\tX", [58.5]),
            ("\u{4e2d}\u{6587}\tX", [29.25]),
            ("long enough text\tX\n\tX", [117, 29.25]),
        ]
        for editor in editors() {
            for (source, expected) in cases {
                let measured = try positions(editor, text: source)
                XCTAssertEqual(measured.count, expected.count)
                for (actual, target) in zip(measured, expected) {
                    XCTAssertEqual(actual, target, accuracy: 0.02)
                }
                XCTAssertEqual(editor.string, source)
            }
        }
    }
    func testTabStopsRepeatPastTwelveAndPlainInsertionKeepsTheSameLayout() throws {
        for editor in editors() {
            let draft = String(repeating: "\t", count: 14) + "X\n  retained\tX"
            let positions = try positions(editor, text: draft)
            XCTAssertEqual(try XCTUnwrap(positions.first), 409.5, accuracy: 0.02)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 200),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = editor
            defer { window.close() }
            XCTAssertTrue(editor.allowsUndo, "The production editor must enable native undo")
            editor.undoManager?.removeAllActions()
            editor.setSelectedRange(NSRange(location: 0, length: (draft as NSString).length))
            editor.insertText("\tX", replacementRange: editor.selectedRange())
            XCTAssertEqual(editor.string, "\tX")
            let manager = try XCTUnwrap(editor.layoutManager), container = try XCTUnwrap(editor.textContainer)
            manager.ensureLayout(for: container)
            XCTAssertEqual(manager.location(forGlyphAt: manager.glyphIndexForCharacter(at: 1)).x, 29.25, accuracy: 0.02)
            let undo = try XCTUnwrap(editor.undoManager); XCTAssertTrue(undo.canUndo); undo.undo()
            XCTAssertEqual(editor.string, draft)
            manager.ensureLayout(for: container)
            XCTAssertEqual(manager.location(forGlyphAt: manager.glyphIndexForCharacter(at: 14)).x, 409.5, accuracy: 0.02)
            XCTAssertTrue(undo.canRedo); undo.redo()
            XCTAssertEqual(editor.string, "\tX")
            manager.ensureLayout(for: container)
            XCTAssertEqual(manager.location(forGlyphAt: manager.glyphIndexForCharacter(at: 1)).x, 29.25, accuracy: 0.02)
        }
    }
    func testMonospaceCommandTabStopsAndUndoKeepTheDraft() throws {
        let scroll = SnippetBodyEditor(), editor = scroll.editor
        let space = (" " as NSString).size(withAttributes: [.font: try XCTUnwrap(editor.font)]).width
        for count in [1, 2, 14] {
            let text = String(repeating: "\t", count: count)+"X"
            XCTAssertEqual(try XCTUnwrap(positions(editor, text: text).first), space*8*CGFloat(count), accuracy: 0.05)
            XCTAssertEqual(editor.string, text)
        }
        withExtendedLifetime(scroll) {}
    }

    func testPreloadedWatchDraftKeepsItsTextSelectionAndBrowserTabLayout() throws {
        // WatchDialog loads saved rules before asking the factory to style
        // them; testing only initially empty documents would miss this path.
        let draft = "\tX\n\t\tX", selection = NSRange(location: 1, length: 1)
        let editor = NSTextView(); editor.string = draft; editor.setSelectedRange(selection)
        let scroll = WatchTextEditor.scroll(editor: editor, width: 560, height: 74)
        let manager = try XCTUnwrap(editor.layoutManager), container = try XCTUnwrap(editor.textContainer)
        manager.ensureLayout(for: container)
        XCTAssertEqual(manager.location(forGlyphAt: manager.glyphIndexForCharacter(at: 1)).x, 29.25, accuracy: 0.02)
        XCTAssertEqual(manager.location(forGlyphAt: manager.glyphIndexForCharacter(at: 5)).x, 58.5, accuracy: 0.02)
        XCTAssertEqual(editor.string, draft); XCTAssertEqual(editor.selectedRange(), selection)
        withExtendedLifetime(scroll) {}
    }
}
