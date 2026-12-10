import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class AccountEditorLayoutTests: XCTestCase {
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    private func open(_ action: String) throws -> (NSWindow, AccountPage, NSWindow) {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let page = AccountPage(frame: parent.contentView!.bounds); parent.contentView = page
        NSApp.sendAction(NSSelectorFromString(action), to: page, from: nil)
        return (parent, page, try XCTUnwrap(parent.attachedSheet))
    }
    private func cleanup(_ parent: NSWindow, _ sheet: NSWindow) {
        DialogRegistry.shared.untrack(sheet)
        if sheet.sheetParent != nil { parent.endSheet(sheet) }
        sheet.orderOut(nil); parent.close()
    }
    func testAllThreeEditorsShareFieldsAndKeepFooterVisibleInShortWindows() throws {
        for action in ["openRegister", "openRecover", "openChangePw"] {
            let (parent, _, sheet) = try open(action); defer { cleanup(parent, sheet) }
            let modal = try XCTUnwrap(sheet.contentView as? HModal)
            for _ in 0..<5 { modal.layoutSubtreeIfNeeded() }
            XCTAssertEqual(sheet.frame.width, 540, accuracy: 0.5)
            XCTAssertLessThanOrEqual(sheet.frame.height, 412.8)
            let inputs = descendants(modal.body).compactMap { $0 as? NSTextField }.filter(\.isEditable)
            XCTAssertEqual(inputs.count, action == "openRecover" ? 4 : 3)
            for input in inputs {
                let box = try XCTUnwrap(input.superview as? ModalFieldBox)
                XCTAssertEqual(box.frame.height, 36, accuracy: 0.5)
                XCTAssertEqual(box.frame.width, 494, accuracy: 0.5)
                XCTAssertEqual(input.font?.pointSize, 13)
            }
            let actions = modal.foot.arrangedSubviews.compactMap { $0 as? HBtn }
            XCTAssertEqual(actions.count, 2)
            XCTAssertEqual(actions.last?.style, .primary)
            XCTAssertEqual(actions.last?.keyEquivalent, "\r")
            XCTAssertTrue(modal.bounds.contains(modal.foot.frame))
        }
    }
    func testRegisterValidationAndTypedDraftSurviveReflow() throws {
        let (parent, _, sheet) = try open("openRegister"); defer { cleanup(parent, sheet) }
        let modal = try XCTUnwrap(sheet.contentView as? HModal)
        func field(_ id: String) throws -> NSTextField {
            try XCTUnwrap(descendants(modal).compactMap { $0 as? NSTextField }
                .first { $0.accessibilityIdentifier() == id })
        }
        let email = try field("register-email"), password = try field("register-password")
        email.stringValue = "draft@example.invalid"; password.stringValue = "short"
        modal.foot.arrangedSubviews.compactMap { $0 as? HBtn }.last?.performClick(nil)
        let error = try field("account-editor-error")
        XCTAssertFalse(error.isHidden); XCTAssertEqual(error.stringValue, L("密码至少 8 位"))
        for height: CGFloat in [700, 480, 700] {
            parent.setContentSize(NSSize(width: 640, height: height))
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
            modal.layoutSubtreeIfNeeded()
            XCTAssertEqual(email.stringValue, "draft@example.invalid")
            XCTAssertEqual(password.stringValue, "short")
            XCTAssertEqual(error.stringValue, L("密码至少 8 位"))
            XCTAssertTrue(modal.bounds.contains(modal.foot.frame))
        }
        XCTAssertFalse(SyncService.shared.isBusy)
    }
    func testEscapeClosesOnlyTheEditorAndTheNormalActionCanReopenIt() throws {
        let (parent, page, sheet) = try open("openRecover"); defer { cleanup(parent, sheet) }
        let modal = try XCTUnwrap(sheet.contentView as? HModal)
        let secret = try XCTUnwrap(descendants(modal).compactMap { $0 as? NSSecureTextField }.first)
        secret.stringValue = "discarded draft"
        modal.cancelOperation(nil)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
        XCTAssertNil(parent.attachedSheet)
        XCTAssertEqual(secret.stringValue, "")
        NSApp.sendAction(NSSelectorFromString("openRecover"), to: page, from: nil)
        let replacement = try XCTUnwrap(parent.attachedSheet); defer { cleanup(parent, replacement) }
        XCTAssertFalse(replacement === sheet)
        XCTAssertTrue(replacement.contentView is HModal)
    }
}
