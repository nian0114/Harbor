import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class FindBarKeyboardTests:XCTestCase {
    func testAlternateNewlineSelectorsNavigateButMarkedTextKeepsNativeHandling() throws {
        let vt = try XCTUnwrap(hb_vt_new(5,80,10));defer { hb_vt_free(vt) }
        let terminal = TerminalView();terminal.extVt = vt;defer { terminal.extVt = nil }
        let output = "Harbor first\r\nHarbor second\r\nHarbor third"
        output.withCString { hb_vt_feed(vt,$0,output.utf8.count) }
        let bar = FindBar(), editor = NSTextView(), control = NSTextField()
        bar.bind(terminal);bar.devSet("harbor")
        XCTAssertTrue(bar.control(control,textView:editor,doCommandBy:#selector(NSResponder.insertLineBreak(_:))))
        XCTAssertEqual(bar.countText,"3/3")
        XCTAssertTrue(bar.control(control,textView:editor,doCommandBy:#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))))
        XCTAssertEqual(bar.countText,"1/3")
        editor.setMarkedText("composition",selectedRange:NSRange(location:0,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertFalse(bar.control(control,textView:editor,doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(bar.countText,"1/3")
    }
}
