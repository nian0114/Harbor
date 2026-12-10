import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class CredentialFieldSpacingTests: XCTestCase {
    private func all(_ v: NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
    private func control<T: NSView>(_ id: String, in root: NSView, as type: T.Type) throws -> T {
        try XCTUnwrap(all(root).first { $0.accessibilityIdentifier() == id } as? T)
    }
    private func label(_ value: String, in root: NSView) throws -> NSTextField {
        try XCTUnwrap(all(root).compactMap { $0 as? FormFieldLabel }.first { $0.stringValue == value })
    }
    private func rect(_ view: NSView, in modal: HModal) -> NSRect {
        if let field = view as? NSTextField {
            return modal.convert(field.alignmentRect(forFrame: field.frame), from: field.superview)
        }
        return modal.convert(view.bounds, from: view)
    }
    private func assertGap(_ label: NSTextField, _ box: NSView, in modal: HModal, file: StaticString = #filePath, line: UInt = #line) {
        let a = rect(label, in: modal), b = rect(box, in: modal)
        XCTAssertEqual(a.minY-b.maxY, 5, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(a.minX, b.minX, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: 0.01, file: file, line: line)
    }
    func testKeyGenerationKeepsFivePointFieldGroupsAndTopAlignedMixedScriptColumnsOnResize() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        Lang.apply("zh_CN"); defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let page = KeychainPage(frame: parent.contentView!.bounds); parent.contentView = page
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("genKey"), to: page, from: nil))
        let modal = try XCTUnwrap(parent.attachedSheet?.contentView as? HModal)
        defer { modal.dismiss(false); parent.close() }
        let name = try control("kgen-name", in: modal, as: NSTextField.self), pass = try control("kgen-pass", in: modal, as: NSSecureTextField.self)
        let algorithm = try control("kgen-type", in: modal, as: NSPopUpButton.self)
        name.stringValue = "field-group-draft"; pass.stringValue = "isolated-secret"
        XCTAssertTrue(modal.window!.makeFirstResponder(name))
        let editor = try XCTUnwrap(name.currentEditor() as? NSTextView); editor.setSelectedRange(NSRange(location: 2, length: 4))
        let count = Vault.shared.list("key"); defer { count.forEach { hb_obj_free($0) } }
        for width: CGFloat in [1400, 305, 1400] {
            parent.setContentSize(NSSize(width: width, height: 900)); modal.refitToContent()
            for _ in 0..<6 { modal.layoutSubtreeIfNeeded() }
            let nl = try label(L("密钥名称"), in: modal), al = try label(L("算法"), in: modal), pl = try label(L("Passphrase（可选）"), in: modal)
            assertGap(nl, try XCTUnwrap(name.superview), in: modal)
            assertGap(al, try XCTUnwrap(algorithm.superview), in: modal)
            assertGap(pl, try XCTUnwrap(pass.superview), in: modal)
            let nameBox = rect(try XCTUnwrap(name.superview), in: modal)
            let algorithmBox = rect(try XCTUnwrap(algorithm.superview), in: modal)
            // The native popup surface is 38pt; the text input is 36pt.
            // Stack allocation can put the two extra points on either edge.
            XCTAssertEqual(nameBox.midY, algorithmBox.midY, accuracy: 1)
            XCTAssertGreaterThan(nameBox.minY, rect(pl, in: modal).maxY)
            XCTAssertTrue(modal.window?.firstResponder === editor); XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 4))
            XCTAssertEqual(name.stringValue, "field-group-draft"); XCTAssertEqual(pass.stringValue, "isolated-secret")
            XCTAssertTrue(try XCTUnwrap(algorithm.item(at: 4)).isEnabled)
        }
        modal.dismiss(false); XCTAssertEqual(pass.stringValue, "")
        let after = Vault.shared.list("key"); defer { after.forEach { hb_obj_free($0) } }
        XCTAssertEqual(after.count, count.count)
    }

    func testFallbackSecretEventKeepsNativeEditingAndFivePointCaptionGapForBothPromptKinds() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        Lang.apply("zh_CN"); defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        for kind: Int32 in [0, 1] {
            let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
            parent.isReleasedWhenClosed = false
            // Drive the real prompt event without starting a transport or
            // manufacturing a session. This verifies layout, not authentication.
            let connection = ConnCtl(mode: .sftp, window: parent)
            var event = hb_sess_event(); event.type = HB_SESS_EV_PROMPT; event.code = kind
            XCTAssertTrue(connection.handleEvent(&event))
            let modal = try XCTUnwrap(parent.attachedSheet?.contentView as? HModal)
            defer { modal.dismiss(false); parent.close(); withExtendedLifetime(connection) {} }
            let field = try control("prompt-secret", in: modal, as: NSSecureTextField.self)
            field.stringValue = "isolated-secret"
            XCTAssertTrue(modal.window!.makeFirstResponder(field))
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView); editor.setSelectedRange(NSRange(location: 1, length: 3))
            for width: CGFloat in [1400, 305, 1400] {
                parent.setContentSize(NSSize(width: width, height: 900)); modal.refitToContent()
                for _ in 0..<6 { modal.layoutSubtreeIfNeeded() }
                assertGap(try label(kind == 1 ? L("私钥口令") : L("密码"), in: modal), try XCTUnwrap(field.superview), in: modal)
                XCTAssertTrue(modal.window?.firstResponder === editor); XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 3))
                XCTAssertEqual(field.stringValue, "isolated-secret")
                XCTAssertEqual(modal.foot.arrangedSubviews.compactMap { $0 as? HBtn }.last?.keyEquivalent, "\r")
            }
            field.stringValue = "" // No live session/reply callback in this layout fixture.
        }
    }
}
