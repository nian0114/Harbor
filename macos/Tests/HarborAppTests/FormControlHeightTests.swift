import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class FormControlHeightTests: XCTestCase {
    private func all(_ v: NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
    func testSharedFactoryUsesTheBrowserTextAndSelectHeightsAndPreservesExplicitCompactSizes() throws {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        for (index, control) in ([NSTextField(string: "server"), NSSecureTextField(string: "secret"), NSPopUpButton()] as [NSControl]).enumerated() {
            if let popup = control as? NSPopUpButton { popup.addItems(withTitles: ["One", "Two"]) }
            let expected: CGFloat = control is NSPopUpButton ? 38 : 36
            let box = formField(control)
            box.frame.origin = NSPoint(x: 20, y: 40+CGFloat(index)*90); box.frame.size.width = 260
            root.addSubview(box); root.layoutSubtreeIfNeeded()
            XCTAssertEqual(box.bounds.height, expected, accuracy: 0.01)
            XCTAssertEqual(box.fittingSize.height, expected, accuracy: 0.01)
            XCTAssertEqual(control.frame.midY, box.bounds.midY, accuracy: 0.01)
        }
        let compact = NSPopUpButton(); compact.addItem(withTitle: "Compact")
        let box = formField(compact, height: 34)
        XCTAssertEqual(box.fittingSize.height, 34, accuracy: 0.01)
    }

    func testHandLaidHostRowsUseEachControlHeightAndAdvanceBelowTheTallestSurface() throws {
        let window = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let form = HostForm(frame: window.contentView!.bounds); window.contentView = form
        let proto = try XCTUnwrap(all(form).first { $0.accessibilityIdentifier() == "hf-proto" } as? NSPopUpButton)
        let alias = form.initialField, address = try XCTUnwrap(all(form).first { $0.accessibilityIdentifier() == "hf-address" })
        alias.stringValue = "height-draft"; XCTAssertTrue(window.makeFirstResponder(alias))
        let editor = try XCTUnwrap(alias.currentEditor() as? NSTextView); editor.setSelectedRange(NSRange(location: 2, length: 4))
        for width: CGFloat in [520, 320, 520] {
            window.setContentSize(NSSize(width: width, height: 640)); form.layoutSubtreeIfNeeded()
            let pb = try XCTUnwrap(proto.superview), ab = try XCTUnwrap(alias.superview)
            XCTAssertEqual(pb.bounds.height, 38, accuracy: 0.01); XCTAssertEqual(ab.bounds.height, 36, accuracy: 0.01)
            XCTAssertEqual(pb.frame.minY, ab.frame.minY, accuracy: 0.01)
            let label = try XCTUnwrap(all(form).compactMap { $0 as? FormFieldLabel }.first { $0.stringValue == address.accessibilityLabel() || $0.stringValue == L("地址") })
            // Host content is flipped: the following label starts13pt below
            // the row's tallest surface, rather than the shorter text field.
            let r = label.alignmentRect(forFrame: label.frame)
            XCTAssertEqual(r.minY-pb.frame.maxY, 13, accuracy: 0.01)
            XCTAssertEqual(alias.stringValue, "height-draft"); XCTAssertTrue(window.firstResponder === editor)
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 4))
        }
    }

    func testRemoteSettingsUsesTallSelectsWithoutOverwritingTextHeightDuringManualLayout() {
        for session in [false, true] {
            let editor = RemoteSettingsEditor(session: session)
            for width: CGFloat in [474, 234, 474] {
                editor.frame = NSRect(x: 0, y: 0, width: width, height: editor.requiredHeight); editor.layoutSubtreeIfNeeded()
                XCTAssertEqual(editor.resolution.superview?.bounds.height ?? 0, 38, accuracy: 0.01)
                XCTAssertEqual(editor.depth.superview?.bounds.height ?? 0, 38, accuracy: 0.01)
                XCTAssertEqual(editor.widthField.superview?.bounds.height ?? 0, 36, accuracy: 0.01)
            }
        }
    }
}
