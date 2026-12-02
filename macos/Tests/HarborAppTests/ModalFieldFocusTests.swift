import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ModalFieldFocusTests: XCTestCase {
    private final class Delegate: NSObject, NSTextFieldDelegate {}
    func testRepeatedFieldWrappingDoesNotAccumulateHeightConstraints() {
        let field = NSTextField(string: "retained control")
        var box = formField(field)
        let initial = field.constraints.filter { $0.firstAttribute == .height && $0.secondItem == nil }.count
        XCTAssertGreaterThan(initial, 0)
        for _ in 0..<8 { box = formField(field) }
        XCTAssertEqual(field.constraints.filter { $0.firstAttribute == .height && $0.secondItem == nil }.count, initial)
        XCTAssertTrue(field.superview === box)
        XCTAssertEqual(field.stringValue, "retained control")
    }
    func testTextSecureAndPopupControlsKeepNativeFocusInsideTheSharedSurface() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let text = NSTextField(string: "keep text"), secure = NSSecureTextField(string: "keep secret")
        let popup = NSPopUpButton(); popup.addItems(withTitles: ["One", "Two"])
        let delegate = Delegate(); text.delegate = delegate
        let controls: [NSControl] = [text, secure, popup]
        let boxes = controls.enumerated().map { index, control in
            let box = formField(control)
            box.frame = NSRect(x: 20, y: 20+CGFloat(index)*60, width: 260, height: 36)
            window.contentView!.addSubview(box); return box
        }
        for _ in 0..<4 { window.contentView!.layoutSubtreeIfNeeded() }
        for (index, control) in controls.enumerated() {
            XCTAssertTrue(window.makeFirstResponder(control))
            NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
            XCTAssertTrue(boxes[index].isInputFocused)
            XCTAssertEqual(boxes.filter(\.isInputFocused).count, 1)
            XCTAssertEqual(control.font?.pointSize, 13)
            if let field = control as? NSTextField {
                let alignment = field.alignmentRect(forFrame: field.frame)
                XCTAssertEqual(alignment.minX, 13, accuracy: 0.5)
                XCTAssertEqual(boxes[index].bounds.width-alignment.maxX, 13, accuracy: 0.5)
                XCTAssertEqual(alignment.height, 16, accuracy: 0.5)
            }
        }
        XCTAssertTrue(text.delegate === delegate)
        XCTAssertEqual(text.stringValue, "keep text"); XCTAssertEqual(secure.stringValue, "keep secret")
        XCTAssertEqual(popup.itemTitles, ["One", "Two"])
    }
    func testSharedSearchFieldUsesASpreadHaloWithoutABlurShadow() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let field = VField(placeholder: "Search", width: 240)
        field.frame.origin = NSPoint(x: 20, y: 30); window.contentView!.addSubview(field)
        window.makeFirstResponder(field.entry)
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        field.layoutSubtreeIfNeeded()
        let halo = try XCTUnwrap(field.layer?.sublayers?.first { $0.borderWidth == 3 })
        XCTAssertFalse(halo.isHidden)
        XCTAssertEqual(halo.frame, field.bounds.insetBy(dx: -3, dy: -3))
        XCTAssertEqual(halo.borderColor?.alpha ?? 0, Theme.c("accent-ring").a, accuracy: 0.001)
        XCTAssertEqual(field.layer?.borderColor, Theme.blue.color.cgColor)
        XCTAssertEqual(field.layer?.shadowOpacity ?? 0, 0)
        window.makeFirstResponder(nil)
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        XCTAssertTrue(halo.isHidden)
        XCTAssertEqual(field.layer?.borderColor, Theme.line.color.cgColor)
    }
    func testDisabledControlCannotKeepItsContainersFocusHalo() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let box = ModalFieldBox(frame: NSRect(x: 10, y: 30, width: 200, height: 36))
        let popup = NSPopUpButton(frame: box.bounds); popup.addItems(withTitles: ["One", "Two"])
        box.addSubview(popup); window.contentView!.addSubview(box)
        XCTAssertTrue(window.makeFirstResponder(popup))
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        XCTAssertTrue(box.isInputFocused)
        popup.isEnabled = false
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        XCTAssertFalse(box.isInputFocused)
    }
    func testFocusTracksTheControlBehindTheSharedFieldEditorWithoutReplacingDelegates() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let first = ModalFieldBox(frame: NSRect(x: 10, y: 20, width: 200, height: 36))
        let second = ModalFieldBox(frame: NSRect(x: 10, y: 80, width: 200, height: 36))
        let a = NSTextField(string: "keep first value"), b = NSSecureTextField(string: "keep second value")
        a.frame = NSRect(x: 12, y: 9, width: 176, height: 18)
        b.frame = a.frame
        let delegate = Delegate()
        a.delegate = delegate
        first.addSubview(a); second.addSubview(b)
        window.contentView!.addSubview(first); window.contentView!.addSubview(second)
        window.makeFirstResponder(a)
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        XCTAssertTrue(first.isInputFocused); XCTAssertFalse(second.isInputFocused)
        window.makeFirstResponder(b)
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        XCTAssertFalse(first.isInputFocused); XCTAssertTrue(second.isInputFocused)
        // A late end-editing notification must not extinguish the actual
        // owner's outline. Its shared editor can already belong to this field.
        NotificationCenter.default.post(name: NSControl.textDidEndEditingNotification, object: b)
        XCTAssertTrue(second.isInputFocused)
        window.makeFirstResponder(a)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertTrue(first.isInputFocused); XCTAssertFalse(second.isInputFocused)
        XCTAssertEqual(a.stringValue, "keep first value")
        XCTAssertEqual(b.stringValue, "keep second value")
        XCTAssertTrue(a.delegate === delegate)
        second.removeFromSuperview()
        XCTAssertFalse(second.isInputFocused)
    }
    func testNativeWindowUpdateMovesFocusBetweenSuccessivePopups() throws {
        let window=NSWindow(contentRect: NSRect(x: 0,y: 0,width: 400,height: 240),styleMask: [.borderless],backing: .buffered,defer: false)
        window.isReleasedWhenClosed=false
        let controls=(0..<2).map { index -> NSPopUpButton in
            let popup=NSPopUpButton();popup.addItem(withTitle: "Choice "+String(index));return popup
        }
        let boxes=controls.enumerated().map { index,control -> ModalFieldBox in
            let box=formField(control);box.frame=NSRect(x: 20,y: 20+CGFloat(index)*60,width: 260,height: 36)
            window.contentView!.addSubview(box);return box
        }
        window.contentView!.layoutSubtreeIfNeeded()
        for (index,control) in controls.enumerated() {
            XCTAssertTrue(window.makeFirstResponder(control));window.update()
            XCTAssertTrue(boxes[index].isInputFocused)
            XCTAssertEqual(boxes.filter(\.isInputFocused).count,1)
        }
        withExtendedLifetime(window) {}
    }

}
