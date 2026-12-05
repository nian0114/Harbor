import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class RemotePopoutPlaceholderTests: AppControllerTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    func testActualPopoutHasHostAndResolutionAndReturnsTheSameCanvas() throws {
        let host=try XCTUnwrap(hb_obj_new("host"));defer { hb_obj_free(host) }
        hb_obj_set_str(host,"proto","vnc");hb_obj_set_str(host,"name","Placeholder fixture")
        hb_obj_set_str(host,"address","placeholder.fixture.invalid")
        var settings=RemoteDesktopSettings();settings.resolution="custom";settings.customWidth=1600;settings.customHeight=900
        settings.write(host);XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK)
        let id=hb_obj_id(host).str;defer { Vault.shared.delete(id) }
        let tab=DesktopTab(hostId:id,title:"Placeholder fixture")
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=tab.view
        defer { tab.kill();window.close() }
        let canvas=try XCTUnwrap(all(tab.view).compactMap { $0 as? RdCanvasView }.first)
        // Presentation-only fixture: no connection success or actual fullscreen is fabricated.
        tab.moveToPopout(present:false)
        let placeholder=try XCTUnwrap(all(tab.view).compactMap { $0 as? RdPopoutPlaceholder }.first)
        XCTAssertTrue(placeholder.titleLabel.stringValue.contains("Placeholder fixture"))
        XCTAssertTrue(placeholder.detailLabel.stringValue.contains("1600×900"))
        settings.customWidth=1920;XCTAssertTrue(tab.applyRemoteSettings(settings))
        XCTAssertTrue(placeholder.detailLabel.stringValue.contains("1920×900"))
        XCTAssertTrue(all(try XCTUnwrap(tab.popoutWindow?.contentView)).contains { $0 === canvas })
        placeholder.returnButton.performClick(nil)
        XCTAssertNil(tab.popoutWindow);XCTAssertTrue(all(tab.view).contains { $0 === canvas })
        XCTAssertFalse(all(tab.view).contains { $0 is RdPopoutPlaceholder })
    }
}
