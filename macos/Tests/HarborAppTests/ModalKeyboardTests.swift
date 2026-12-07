import AppKit
import XCTest
@testable import Harbor

final class ModalKeyboardTests: XCTestCase {
    func testHostFormTabsAcrossProtocolIntoUsernameAndBack() throws {
        _ = NSApplication.shared
        let window = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 740),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let form = HostForm(frame: window.contentView!.bounds)
        window.contentView = form
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let ids = ["hf-address", "hf-port", "hf-proto", "hf-user", "hf-alias", "hf-auth"]
        let controls = try ids.map { id in
            try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == id } as? NSControl)
        }
        window.makeKeyAndOrderFront(nil)
        for (protocolIndex, width) in [(0, CGFloat(540)), (1, 320), (2, 540)] {
            let proto = try XCTUnwrap(controls[2] as? NSPopUpButton)
            proto.selectItem(at: protocolIndex)
            proto.sendAction(proto.action, to: proto.target)
            form.setFrameSize(NSSize(width: width, height: 740))
            form.layoutSubtreeIfNeeded()
            XCTAssertTrue(window.makeFirstResponder(controls[0]))
            for control in controls.dropFirst() {
                window.sendEvent(try key(48, "\t", in: window))
                XCTAssertTrue(window.firstResponder === control || control.currentEditor() === window.firstResponder,
                    "Tab should focus \(control.accessibilityIdentifier()) at width \(width)")
            }
            for control in controls.dropLast().reversed() {
                window.sendEvent(try key(48, "\t", flags: .shift, in: window))
                XCTAssertTrue(window.firstResponder === control || control.currentEditor() === window.firstResponder,
                    "Shift-Tab should focus \(control.accessibilityIdentifier()) at width \(width)")
            }
        }
    }
    private func key(_ code: UInt16, _ text: String, flags: NSEvent.ModifierFlags = [], in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }
    func testTabMovesBetweenNestedInputsAndSkipsHiddenAndDisabledFields() throws {
        _ = NSApplication.shared
        let window = ModalWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let fields = (0..<4).map { NSTextField(string: "draft \($0)") }
        for (index, field) in fields.enumerated() {
            let box = formField(field); box.frame = NSRect(x: 20, y: 330-CGFloat(index)*70, width: 300, height: 36)
            window.contentView!.addSubview(box)
        }
        fields[1].superview?.isHidden = true; fields[2].isEnabled = false
        window.makeKeyAndOrderFront(nil); window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(window.makeFirstResponder(fields[0]))
        window.sendEvent(try key(48, "\t", in: window))
        XCTAssertTrue(fields[3].currentEditor() === window.firstResponder)
        window.sendEvent(try key(48, "\t", flags: .shift, in: window))
        XCTAssertTrue(fields[0].currentEditor() === window.firstResponder)
        XCTAssertEqual(fields.map(\.stringValue), ["draft 0", "draft 1", "draft 2", "draft 3"])
    }
    func testInitialFocusSkipsDisabledAndHiddenFields() throws {
        _ = NSApplication.shared
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: .borderless, backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let modal = HModal(title: "Focus fixture")
        let disabled = NSTextField(string: "disabled"), hidden = NSTextField(string: "hidden"), password = NSSecureTextField()
        disabled.isEnabled = false; hidden.isHidden = true
        for field in [disabled, hidden, password] { modal.addBody(formField(field)) }
        modal.present(kind: "initial-focus-fixture", in: parent) { _ in }
        defer { modal.dismiss(false); parent.close() }
        let sheet = try XCTUnwrap(modal.window)
        XCTAssertTrue((sheet.firstResponder as? NSTextView)?.delegate as? NSView === password)
    }
    private final class Editor: NSTextView {
        var actions: [String] = []
        override func selectAll(_ sender: Any?) { actions.append("selectAll") }
        override func copy(_ sender: Any?) { actions.append("copy") }
        override func cut(_ sender: Any?) { actions.append("cut") }
        override func paste(_ sender: Any?) { actions.append("paste") }
    }
    func testCommandEditingUsesTheSheetEditorWithoutApplicationMenus() throws {
        _ = NSApplication.shared
        let window = ModalWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 180),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let editor = Editor(frame: window.contentView!.bounds)
        editor.string = "retained draft"; window.contentView = editor
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.makeFirstResponder(editor))
        for (code, text) in [(UInt16(0), "a"), (8, "c"), (9, "v"), (7, "x")] {
            window.sendEvent(try key(code, text, flags: .command, in: window))
        }
        XCTAssertEqual(editor.actions, ["selectAll", "copy", "paste", "cut"])
        XCTAssertEqual(editor.string, "retained draft")
    }
}
