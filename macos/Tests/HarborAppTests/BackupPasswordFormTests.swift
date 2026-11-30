import AppKit
import XCTest
@testable import Harbor

final class BackupPasswordFormTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func mount(confirm: Bool, complete: @escaping ([CChar]?) -> Void) throws -> (NSWindow, AppearancePanel, HModal) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let page = AppearancePanel(); window.contentView = page
        page.askBackupPassword(confirm: confirm, cb: complete)
        return (window, page, try XCTUnwrap(window.attachedSheet?.contentView as? HModal))
    }
    private func field(_ id: String, in root: NSView) throws -> NSSecureTextField {
        try XCTUnwrap(descendants(root).first { $0.accessibilityIdentifier() == id } as? NSSecureTextField)
    }
    func testExportMismatchKeepsTheSameDraftAndRetryReturnsUTF8OnlyOnce() throws {
        var result: [CChar]?, replies = 0
        let (window, page, modal) = try mount(confirm: true) { result = $0; replies += 1 }
        defer { withExtendedLifetime(page) {}; modal.dismiss(false); window.close() }
        let first = try field("bk-pw", in: modal), second = try field("bk-pw2", in: modal)
        XCTAssertTrue(first.superview is ModalFieldBox); XCTAssertTrue(second.superview is ModalFieldBox)
        let accept = try XCTUnwrap(descendants(modal).first { $0.accessibilityIdentifier() == "bk-pw-submit" } as? HBtn)
        accept.performClick(nil); XCTAssertEqual(replies, 0)
        first.stringValue = "secret🔑"; second.stringValue = "different"; accept.performClick(nil)
        XCTAssertEqual(replies, 0); XCTAssertTrue(window.attachedSheet === modal.window)
        XCTAssertEqual(first.stringValue, "secret🔑"); XCTAssertEqual(second.stringValue, "different")
        second.stringValue = first.stringValue; accept.performClick(nil); accept.performClick(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12))
        XCTAssertEqual(replies, 1); XCTAssertEqual(result, Array("secret🔑".utf8CString))
        XCTAssertEqual(first.stringValue, ""); XCTAssertEqual(second.stringValue, "")
    }
    func testImportCancelClearsItsOnlyPasswordAndCompletesWithoutASecret() throws {
        var replies = 0
        let (window, page, modal) = try mount(confirm: false) { XCTAssertNil($0); replies += 1 }
        defer { withExtendedLifetime(page) {}; modal.dismiss(false); window.close() }
        let input = try field("bk-pw", in: modal); input.stringValue = "discard secret"
        XCTAssertEqual(descendants(modal).compactMap { $0 as? NSSecureTextField }.count, 1)
        modal.cancelOperation(nil)
        XCTAssertEqual(replies, 1); XCTAssertEqual(input.stringValue, "")
    }
    func testImportConfirmationDefaultsToCancelAndClearsItsOwnedPassword() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let page = AppearancePanel(); window.contentView = page
        let secret = AppearancePanel.PWBox(Array("discarded".utf8CString))
        page.confirmImport(data: Data(), pw: secret, total: 7)
        let modal = try XCTUnwrap(window.attachedSheet?.contentView as? HModal)
        defer { modal.dismiss(false) }
        let cancel = try XCTUnwrap(descendants(modal).first { $0.accessibilityIdentifier() == "bk-import-cancel" } as? HBtn)
        let commit = try XCTUnwrap(descendants(modal).first { $0.accessibilityIdentifier() == "bk-import-submit" } as? HBtn)
        XCTAssertEqual(cancel.keyEquivalent, "\r"); XCTAssertEqual(commit.keyEquivalent, "")
        cancel.performClick(nil); XCTAssertTrue(secret.buf.allSatisfy { $0 == 0 })
    }
}
