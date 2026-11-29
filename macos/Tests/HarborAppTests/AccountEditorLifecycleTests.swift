import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class AccountEditorLifecycleTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
    private func open(_ selector: String) throws -> (NSWindow, NSWindow) {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let page = AccountPage(frame: parent.contentView!.bounds)
        parent.contentView = page
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString(selector), to: page, from: nil))
        return (parent, try XCTUnwrap(parent.attachedSheet))
    }
    private func close(_ parent: NSWindow, _ sheet: NSWindow) {
        if sheet.sheetParent != nil { parent.endSheet(sheet) }
        sheet.orderOut(nil); parent.orderOut(nil)
    }
    private func button(_ title: String, in sheet: NSWindow) throws -> NSButton {
        try XCTUnwrap(descendants(try XCTUnwrap(sheet.contentView)).compactMap { $0 as? NSButton }
            .first { $0.title == title })
    }
    private func checkCancel(_ selector: String) throws {
        let (parent, sheet) = try open(selector)
        defer { close(parent, sheet) }
        let busy = SyncService.shared.isBusy
        try button(L("取消"), in: sheet).performClick(nil)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
        XCTAssertNil(parent.attachedSheet)
        XCTAssertFalse(sheet.isVisible)
        XCTAssertEqual(SyncService.shared.isBusy, busy)
    }

    func testRegisterCancelReleasesItsActualSheetWithoutSubmitting() throws {
        try checkCancel("openRegister")
    }
    func testRecoverCancelReleasesItsActualSheetWithoutSubmitting() throws {
        try checkCancel("openRecover")
    }
    func testPasswordCancelUsesTheSameSafeClosePath() throws {
        try checkCancel("openChangePw")
    }
    func testRegisterSubmitReachesValidationAndRetainsTheDraft() throws {
        let (parent, sheet) = try open("openRegister")
        defer { close(parent, sheet) }
        try button(L("注册"), in: sheet).performClick(nil)
        XCTAssertTrue(descendants(sheet.contentView!).compactMap { $0 as? NSTextField }
            .contains { $0.stringValue == L("请填写邮箱") })
        XCTAssertTrue(parent.attachedSheet === sheet)
        XCTAssertFalse(SyncService.shared.isBusy)
    }
    func testRecoverSubmitValidatesAllWordsBeforeAnyServiceRequest() throws {
        let (parent, sheet) = try open("openRecover")
        defer { close(parent, sheet) }
        try button(L("恢复"), in: sheet).performClick(nil)
        XCTAssertTrue(descendants(sheet.contentView!).compactMap { $0 as? NSTextField }
            .contains { $0.stringValue == L("请输入全部 24 个词") })
        XCTAssertTrue(parent.attachedSheet === sheet)
        XCTAssertFalse(SyncService.shared.isBusy)
    }
    func testPasswordSubmitReachesValidationWithoutSendingEmptySecrets() throws {
        let (parent, sheet) = try open("openChangePw")
        defer { close(parent, sheet) }
        try button(L("修改"), in: sheet).performClick(nil)
        XCTAssertTrue(descendants(sheet.contentView!).compactMap { $0 as? NSTextField }
            .contains { $0.stringValue == L("新密码至少 8 位") })
        XCTAssertTrue(parent.attachedSheet === sheet)
        XCTAssertFalse(SyncService.shared.isBusy)
    }
}
