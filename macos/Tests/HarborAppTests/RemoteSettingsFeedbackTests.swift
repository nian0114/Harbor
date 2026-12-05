import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class RemoteSettingsFeedbackTests: XCTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    private func settle() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.35)) }
    func testSavingDefaultsClearsSheetUpdateAndShowsReceiptInOwnerWindow() throws {
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        hb_obj_set_str(object,"proto","vnc"); hb_obj_set_str(object,"name","Saved desktop")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        let id = hb_obj_id(object).str; defer { Vault.shared.delete(id) }
        let tab = DesktopTab(hostId:id,title:"Tab title")
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = tab.view
        defer { tab.kill(); window.close() }
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("showRemoteSettings"),to:tab,from:nil))
        let modal = try XCTUnwrap(window.attachedSheet?.contentView as? HModal)
        let choice = try XCTUnwrap(all(modal).first { $0.accessibilityIdentifier()=="rd-clip-none" } as? SSHFlowButton)
        choice.performClick(nil)
        let updateCards = all(modal).compactMap { $0 as? SftpToast }
        XCTAssertEqual(updateCards.count, 1)
        let save = try XCTUnwrap(all(modal).first { $0.accessibilityIdentifier()=="rd-save-defaults" } as? NSButton)
        save.performClick(nil); settle()
        XCTAssertNil(window.attachedSheet)
        XCTAssertTrue(all(modal).compactMap { $0 as? SftpToast }.isEmpty)
        XCTAssertEqual(updateCards.first?.phase, .removed)
        let saved = try XCTUnwrap(Vault.shared.get(id)); defer { hb_obj_free(saved) }
        XCTAssertEqual(RemoteDesktopSettings.read(saved).clipboard,.none)
        let cards = all(tab.view).compactMap { $0 as? SftpToast }
        XCTAssertEqual(cards.count,1)
        let body = try XCTUnwrap(cards.first.flatMap { card in all(card).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier()=="toast-body" } })
        XCTAssertEqual(body.stringValue,String(format:L("已将当前显示与转发配置保存为 %@ 的默认值"),"Saved desktop"))
        XCTAssertTrue(cards.first?.source?.window === window)
    }
    func testFailedDefaultSaveKeepsSheetAndDoesNotEmitSuccess() throws {
        let tab = DesktopTab(hostId:UUID().uuidString,title:"Missing host")
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = tab.view
        defer { tab.kill(); window.close() }
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("showRemoteSettings"),to:tab,from:nil))
        let sheet = try XCTUnwrap(window.attachedSheet)
        let modal = try XCTUnwrap(sheet.contentView as? HModal)
        let save = try XCTUnwrap(all(modal).first { $0.accessibilityIdentifier()=="rd-save-defaults" } as? NSButton)
        save.performClick(nil); settle()
        XCTAssertTrue(window.attachedSheet === sheet)
        XCTAssertTrue(all(tab.view).compactMap { $0 as? SftpToast }.isEmpty)
        let body = try XCTUnwrap(all(modal).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier()=="toast-body" })
        XCTAssertEqual(body.stringValue,L("无法保存远程桌面设置，请重试"))
    }
    func testActualClipboardActionsShowImmediateFeedbackInsideTheSettingsSheet() throws {
        let tab=DesktopTab(hostId:UUID().uuidString,title:"Feedback fixture")
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=tab.view
        defer { tab.kill();window.close() }
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("showRemoteSettings"),to:tab,from:nil))
        let modal=try XCTUnwrap(window.attachedSheet?.contentView as? HModal)
        let buttons=all(modal).compactMap { $0 as? SSHFlowButton }
        let none=try XCTUnwrap(buttons.first { $0.accessibilityIdentifier()=="rd-clip-none" })
        let receive=try XCTUnwrap(buttons.first { $0.accessibilityIdentifier()=="rd-clip-b2a" })
        none.performClick(nil)
        XCTAssertEqual(all(modal).compactMap { $0 as? SftpToast }.count, 1)
        receive.performClick(nil)
        XCTAssertEqual(tab.remoteSettings.clipboard,.b2a)
        let cards=all(modal).compactMap { $0 as? SftpToast }
        XCTAssertEqual(cards.count,2)
        XCTAssertTrue(all(try XCTUnwrap(window.contentView)).compactMap { $0 as? SftpToast }.isEmpty)
        let body=try XCTUnwrap(all(try XCTUnwrap(cards.first)).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier()=="toast-body" })
        XCTAssertEqual(body.stringValue,L("显示与转发设置已更新；远端效果以协商结果为准"))
        XCTAssertTrue(cards.allSatisfy { $0.source === modal && $0.window === window.attachedSheet })
        modal.dismiss(false)
        XCTAssertTrue(all(modal).compactMap { $0 as? SftpToast }.isEmpty)
        XCTAssertTrue(cards.allSatisfy { $0.phase == .removed })
    }
    func testSilentNoOpAndInvalidUpdatesDoNotEmitSuccessAndClosingClearsFeedback() {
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
        XCTAssertTrue(tab.applyRemoteSettings(silent,notify:true))
        XCTAssertEqual(all(tab.view).compactMap { $0 as? SftpToast }.count, 1)
        tab.kill();settle()
        XCTAssertTrue(all(tab.view).compactMap { $0 as? SftpToast }.isEmpty)
        silent.clipboard = .none
        XCTAssertFalse(tab.applyRemoteSettings(silent,notify:true))
    }
}
