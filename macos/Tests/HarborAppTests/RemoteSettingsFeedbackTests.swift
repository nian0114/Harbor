import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class RemoteSettingsFeedbackTests: XCTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    private func settle() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.35)) }
    func testActualClipboardActionsCoalesceFeedbackOutsideTheSettingsSheet() throws {
        let tab=DesktopTab(hostId:UUID().uuidString,title:"Feedback fixture")
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=tab.view
        defer { tab.kill();window.close() }
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("showRemoteSettings"),to:tab,from:nil))
        let modal=try XCTUnwrap(window.attachedSheet?.contentView as? HModal)
        let buttons=all(modal).compactMap { $0 as? SSHFlowButton }
        let none=try XCTUnwrap(buttons.first { $0.accessibilityIdentifier()=="rd-clip-none" })
        let receive=try XCTUnwrap(buttons.first { $0.accessibilityIdentifier()=="rd-clip-b2a" })
        none.performClick(nil);receive.performClick(nil)
        XCTAssertEqual(tab.remoteSettings.clipboard,.b2a)
        XCTAssertTrue(all(modal).compactMap { $0 as? SftpToast }.isEmpty)
        settle()
        XCTAssertTrue(all(modal).compactMap { $0 as? SftpToast }.isEmpty)
        let cards=all(try XCTUnwrap(window.contentView)).compactMap { $0 as? SftpToast }
        XCTAssertEqual(cards.count,1)
        let body=try XCTUnwrap(all(try XCTUnwrap(cards.first)).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier()=="toast-body" })
        XCTAssertEqual(body.stringValue,L("显示与转发设置已更新；远端效果以协商结果为准"))
        XCTAssertTrue(cards.first?.source?.window === window)
    }
    func testSilentNoOpAndInvalidUpdatesDoNotEmitSuccessAndClosingCancelsPendingFeedback() {
        let tab=DesktopTab(hostId:UUID().uuidString,title:"Feedback lifetime")
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=tab.view
        defer { tab.kill();window.close() }
        XCTAssertTrue(tab.applyRemoteSettings(tab.remoteSettings,notify:true))
        var invalid=tab.remoteSettings;invalid.resolution="custom";invalid.customWidth=1
        XCTAssertFalse(tab.applyRemoteSettings(invalid,notify:true))
        var silent=tab.remoteSettings;silent.clipboard = .none
        XCTAssertTrue(tab.applyRemoteSettings(silent));settle()
        XCTAssertTrue(all(tab.view).compactMap { $0 as? SftpToast }.isEmpty)
        silent.clipboard = .both
        XCTAssertTrue(tab.applyRemoteSettings(silent,notify:true));tab.kill();settle()
        XCTAssertTrue(all(tab.view).compactMap { $0 as? SftpToast }.isEmpty)
    }
}
