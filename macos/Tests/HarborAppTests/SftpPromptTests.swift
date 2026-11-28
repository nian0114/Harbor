import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SftpPromptTests: XCTestCase {
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    private func settle(_ view: NSView, until: () -> Bool = { true }) {
        let end = Date(timeIntervalSinceNow: 4)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            for _ in 0..<4 { view.layoutSubtreeIfNeeded() }
        } while !until() && Date() < end
    }
    private func mount(_ view: NSView, width: CGFloat = 1400, height: CGFloat = 700) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.frame = window.contentView!.bounds; view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(view); settle(view)
        return window
    }
    func testPromptHasRealLabelAndSelectedInputInsideItsOwnFourTwentyPointSheet() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.makeKeyAndOrderFront(nil); defer { window.close() }
        var result: String??
        let prompt = SftpPrompt.present(title: "Fixture", label: "Name", initial: "new-folder", id: "prompt-fixture", in: window) { result = $0 }
        settle(prompt)
        let field = try XCTUnwrap(descendants(prompt).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "prompt-fixture" })
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        XCTAssertEqual(prompt.window?.frame.width, 420)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 10))
        XCTAssertTrue(descendants(prompt).compactMap { $0 as? NSTextField }.contains { !$0.isEditable && $0.stringValue == "Name" })
        editor.insertText("replacement", replacementRange: editor.selectedRange())
        XCTAssertEqual(field.stringValue, "replacement")
        prompt.dismiss(false); settle(prompt)
        XCTAssertNotNil(result as Any?); XCTAssertNil(result!)
    }
}
