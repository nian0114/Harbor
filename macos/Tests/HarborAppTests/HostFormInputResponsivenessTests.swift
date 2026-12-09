import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostFormInputResponsivenessTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    func testModalFocusHandoffUpdatesBothOutlinesSynchronously() throws {
        let window = HostEditorWindow(contentRect:NSRect(x:0,y:0,width:540,height:640),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let fields = [NSTextField(string:"first"),NSTextField(string:"second")]
        let boxes = fields.enumerated().map { index,field -> ModalFieldBox in
            let box = formField(field); box.frame = NSRect(x:20,y:40+CGFloat(index)*60,width:240,height:36)
            window.contentView!.addSubview(box); return box
        }
        window.contentView!.layoutSubtreeIfNeeded()
        for turn in 0..<40 {
            let index = turn % 2
            XCTAssertTrue(window.makeFirstResponder(fields[index]))
            XCTAssertTrue(boxes[index].isInputFocused,"The new owner must update before another window-update notification")
            XCTAssertFalse(boxes[1-index].isInputFocused)
            XCTAssertTrue((window.firstResponder as? NSTextView)?.delegate === fields[index])
        }
    }
    func testValidDesktopTypingKeepsItsEditorAndFieldSurfacesMounted() throws {
        for proto in ["rdp","vnc"] {
            let window = HostEditorWindow(contentRect:NSRect(x:0,y:0,width:540,height:640),styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false; defer { window.close() }
            let form = HostForm(frame:window.contentView!.bounds); window.contentView = form
            var host = HostRec(id:""); host.proto = proto; host.address = "192.0.2.9"
            host.port = proto == "rdp" ? 3389 : 5900; host.auth = "ask"
            form.fill(host); form.layoutSubtreeIfNeeded()
            let field = try XCTUnwrap(all(form).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hf-alias" })
            let surface = try XCTUnwrap(field.superview)
            XCTAssertTrue(window.makeFirstResponder(field))
            let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
            var rebuilds = 0; form.onContentResize = { rebuilds += 1 }
            for _ in 0..<60 { editor.insertText("x",replacementRange:NSRange(location:NSNotFound,length:0)) }
            XCTAssertEqual(field.stringValue,String(repeating:"x",count:60))
            XCTAssertTrue(field.superview === surface,"Valid typing must not replace every form wrapper")
            XCTAssertTrue(window.firstResponder === editor)
            XCTAssertEqual(editor.selectedRange(),NSRange(location:60,length:0))
            XCTAssertEqual(rebuilds,0,"Valid keystrokes must not rebuild the form")
        }
    }
}
