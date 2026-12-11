import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class RemoteMenuTests: XCTestCase {
    func testSystemMenuStateTracksTheActualRemoteCommandToggles() {
        let tab = DesktopTab(hostId:UUID().uuidString,title:"System menu fixture")
        defer { tab.kill() }
        for command in ["readonly","fit","pass"] {
            let original = tab.remoteCommandState(command)
            tab.performRemoteCommand(command)
            XCTAssertNotEqual(tab.remoteCommandState(command),original,command)
            tab.performRemoteCommand(command)
            XCTAssertEqual(tab.remoteCommandState(command),original,command)
        }
    }
    func testEachDropdownOnlyChangesItsOwnSettingAndUsesActualDepthStatus() throws {
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        hb_obj_set_str(object,"proto","rdp")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        let id = hb_obj_id(object).str; defer { Vault.shared.delete(id) }
        let tab = DesktopTab(hostId:id,title:"Menu fixture")
        defer { tab.kill() }
        let original = tab.remoteSettings
        let resolution = tab.remoteMenuEntries(.resolution)
        XCTAssertEqual(resolution.filter { !$0.sep && !$0.header }.count,7)
        XCTAssertEqual(resolution.filter(\.checked).count,1)
        resolution[2].fire?()
        XCTAssertEqual(tab.remoteSettings.resolution,"1280x720")
        XCTAssertEqual(tab.remoteSettings.clipboard,original.clipboard)
        XCTAssertEqual(tab.remoteSettings.colorDepth,original.colorDepth)
        let color = tab.remoteMenuEntries(.color)
        XCTAssertEqual(color.filter { !$0.header }.count,4)
        color[3].fire?(); XCTAssertEqual(tab.remoteSettings.colorDepth,16)
        XCTAssertTrue(tab.remoteMenuEntries(.color)[3].checked)
        let clipboard = tab.remoteMenuEntries(.clipboard)
        XCTAssertEqual(clipboard.filter { !$0.header }.count,4)
        clipboard.last?.fire?(); XCTAssertEqual(tab.remoteSettings.clipboard,.none)
        XCTAssertEqual(tab.remoteSettings.resolution,"1280x720")
        XCTAssertEqual(tab.remoteSettings.audio,original.audio)
        tab.kill(); XCTAssertFalse(color[1].validate?() ?? true)
    }
    func testDropdownCanCloseFromItsOwnAnchorAndSwitchWithoutRebuildingControls() throws {
        let tab = DesktopTab(hostId:UUID().uuidString,title:"Toggle fixture")
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = tab.view
        defer { VMenu.close(); tab.kill(); window.close() }
        func all(_ v:NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
        let resolution = try XCTUnwrap(all(tab.view).first { $0.accessibilityIdentifier() == "rd-open-resolution" } as? TBtn)
        let color = try XCTUnwrap(all(tab.view).first { $0.accessibilityIdentifier() == "rd-open-clipboard" } as? TBtn)
        resolution.performClick(nil); XCTAssertTrue(VMenu.isOpen(in:window)); XCTAssertEqual(resolution.dropdownOpen,true)
        XCTAssertEqual(resolution.mode,.menuOpen)
        color.performClick(nil); XCTAssertTrue(VMenu.isOpen(in:window)); XCTAssertEqual(resolution.dropdownOpen,false); XCTAssertEqual(color.dropdownOpen,true)
        color.performClick(nil); XCTAssertFalse(VMenu.isOpen(in:window)); XCTAssertEqual(color.dropdownOpen,false)
        XCTAssertTrue(all(tab.view).contains { $0 === resolution })
    }
    func testPairedAnchorReleaseStaysOpenUntilTheNativeToggleAction() throws {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:600,height:400),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let anchor = NSButton(frame:NSRect(x:30,y:350,width:90,height:30))
        let overlay = NSView(frame:NSRect(x:30,y:100,width:220,height:200))
        window.contentView!.addSubview(anchor); window.contentView!.addSubview(overlay)
        let policy = MenuClickDismissal(), location = anchor.convert(NSPoint(x:45,y:15),to:nil)
        func event(_ type:NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
        }
        XCTAssertFalse(policy.shouldDismiss(try event(.leftMouseDown),in:overlay,toggleAnchor:anchor))
        XCTAssertFalse(policy.shouldDismiss(try event(.leftMouseUp),in:overlay,toggleAnchor:anchor))
        XCTAssertFalse(policy.shouldDismiss(try event(.leftMouseDown),in:overlay))
        XCTAssertTrue(policy.shouldDismiss(try event(.leftMouseUp),in:overlay))
    }
    func testDockedToolbarHasThreeLabeledGroupsAndOneEndAction() throws {
        let tab = DesktopTab(hostId:UUID().uuidString,title:"Toolbar fixture")
        defer { tab.kill() }
        func all(_ v:NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
        let views = all(tab.view)
        for id in ["rd-open-resolution","rd-open-clipboard","rd-open-view","rd-disconnect"] {
            XCTAssertNotNil(views.first { $0.accessibilityIdentifier() == id })
        }
        XCTAssertNil(views.first { $0.accessibilityIdentifier() == "rd-status-badge" })
        XCTAssertNil(views.first { $0.accessibilityIdentifier() == "rd-settings" })
        let controls = views.compactMap { $0 as? NSButton }
        let resolution = try XCTUnwrap(controls.first { $0.accessibilityIdentifier() == "rd-open-resolution" })
        let color = try XCTUnwrap(controls.first { $0.accessibilityIdentifier() == "rd-open-clipboard" })
        XCTAssertNotEqual(resolution.action,color.action)
        XCTAssertEqual((resolution as? TBtn)?.titleText,L("画面"))
        XCTAssertEqual((color as? TBtn)?.titleText,L("转发"))
        XCTAssertNil(views.first { $0.accessibilityIdentifier() == "rd-toggle-audio" })
        XCTAssertNil(views.first { $0.accessibilityIdentifier() == "rd-open-color" })
        XCTAssertEqual(tab.remoteMenuEntries(.color).filter { !$0.header }.count,3,"VNC uses 32/16/8-bit")
        let forwarding = tab.remoteMenuEntries(.forwarding)
        XCTAssertTrue(forwarding.contains { $0.title == L("剪贴板仅支持纯文本") })
        XCTAssertFalse(forwarding.contains { $0.title == L("声音转发") })
        let pass = try XCTUnwrap(forwarding.first { $0.title == L("键盘透传") })
        let before = tab.remoteCommandState("pass"); pass.fire?()
        XCTAssertNotEqual(tab.remoteCommandState("pass"),before)
        XCTAssertTrue(tab.remoteMenuEntries(.display).contains { $0.title == L("保存为主机默认") })
    }
}
