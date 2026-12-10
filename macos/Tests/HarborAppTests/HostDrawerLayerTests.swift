import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor
final class HostDrawerLayerTests:AppControllerTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    private func withDrawerHost(_ body:(MainWindow,NSView,HostsPage,String,NSButton,NSView)throws->Void) throws {
        let saved=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true;NotifyCenter.shared.clear()
        defer { ViewEntrance.devReduceMotion=saved;NotifyCenter.shared.clear() }
        let object=try XCTUnwrap(hb_obj_new("host"));defer {hb_obj_free(object)}
        hb_obj_set_str(object,"name","Drawer layer fixture");hb_obj_set_str(object,"proto","local");hb_obj_set_str(object,"os","local")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK);let id=String(cString:hb_obj_id(object));defer {_ = hb_vault_delete(Vault.shared.vault,id)}
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900));window.select(0);window.vaultTab.showSection(0)
        let root=try XCTUnwrap(window.contentView);root.layoutSubtreeIfNeeded()
        let page=try XCTUnwrap(all(root).compactMap {$0 as? HostsPage}.first)
        let bell=try XCTUnwrap(all(root).first {$0.accessibilityIdentifier()=="bell"} as? NSButton)
        let anchor=NSView(frame:NSRect(x:1120,y:root.bounds.height-80,width:32,height:32));root.addSubview(anchor)
        defer { page.closeDrawer();Palette.close(in:window,restoreFocus:false);VMenu.close();OperationFeedback.dismissAll(in:window);window.close() }
        NotifyCenter.shared.post(kind:"info",title:"Notice",body:"Retained notification body",targetID:nil)
        try body(window,root,page,id,bell,anchor)
    }
    func testDrawerCoversNotificationAndMenuRegardlessOfCreationOrder() throws {
        for kind in ["notification","menu"] { for first in [false,true] {
            try withDrawerHost { _,root,page,id,bell,anchor in
                func openLower() { if kind=="notification" {bell.performClick(nil)} else {VMenu.show(anchor:anchor,entries:[VMenuEntry("Menu fixture"),VMenuEntry("Second entry")])} }
                if first { openLower() };XCTAssertTrue(page.devSelect(id:id));if !first {openLower()};root.layoutSubtreeIfNeeded()
                let drawer=try XCTUnwrap(all(root).compactMap {$0 as? HostDrawerOverlay}.first)
                XCTAssertTrue(drawer.superview === root)
                let lower=try XCTUnwrap(root.subviews.first {kind=="notification" ? $0 is NotifyPanel:$0 is VMenuPanel})
                let overlap=root.convert(drawer.bounds,from:drawer).intersection(lower.frame);XCTAssertFalse(overlap.isEmpty)
                let local=NSPoint(x:overlap.midX,y:overlap.midY),point=root.convert(local,to:nil)
                let hit=WindowOverlay.hit(in:root.window!,at:point)
                XCTAssertTrue(hit === drawer || hit?.isDescendant(of:drawer)==true,"Drawer80 must cover \(kind)")
                XCTAssertEqual(NotifyCenter.shared.unread,kind == "notification" ? 0 : 1)
            }
        } }
    }
    func testToastStaysAboveDrawerAndResizeKeepsTitlebarUncovered() throws {
        for first in [false,true] { try withDrawerHost { window,root,page,id,_,anchor in
            let toast=SftpToast(text:"Retained feedback",ttl:600,reduceMotion:{true})
            if first {OperationFeedback.show(toast,from:anchor)};XCTAssertTrue(page.devSelect(id:id));if !first {OperationFeedback.show(toast,from:anchor)}
            for size in [NSSize(width:1400,height:900),NSSize(width:1000,height:700),NSSize(width:1400,height:900)] {
                window.setContentSize(size);root.layoutSubtreeIfNeeded()
                let drawer=try XCTUnwrap(all(root).compactMap {$0 as? HostDrawerOverlay}.first)
                XCTAssertTrue(drawer.superview === root)
                XCTAssertEqual(root.convert(drawer.bounds,from:drawer),root.convert(window.content.bounds,from:window.content))
                let point=toast.convert(NSPoint(x:toast.bounds.midX,y:toast.bounds.midY),to:nil)
                XCTAssertTrue(WindowOverlay.hit(in:window,at:point) === toast)
                let chrome=try XCTUnwrap(all(root).compactMap {$0 as? WindowChromeBar}.first)
                let titlePoint=chrome.convert(NSPoint(x:chrome.bounds.midX,y:chrome.bounds.midY),to:nil)
                let hit=WindowOverlay.hit(in:window,at:titlePoint)
                XCTAssertFalse(hit === drawer || hit?.isDescendant(of:drawer)==true)
                XCTAssertEqual(toast.phase,.visible)
            }
        } }
    }
    func testCloseAndTabNavigationRemovePromotedDrawerWithoutLeavingARootBlocker() throws {
        try withDrawerHost { window,root,page,id,_,_ in
            XCTAssertTrue(page.devSelect(id:id));let old=try XCTUnwrap(all(root).compactMap {$0 as? HostDrawerOverlay}.first)
            let close=try XCTUnwrap(all(old).first {$0.accessibilityIdentifier()=="drawer-close"} as? NSButton);close.performClick(nil)
            XCTAssertFalse(page.isDrawerOpen);XCTAssertNil(old.superview)
            XCTAssertTrue(page.devSelect(id:id));window.select(1)
            XCTAssertFalse(page.isDrawerOpen);XCTAssertTrue(all(root).compactMap {$0 as? HostDrawerOverlay}.isEmpty)
            window.select(0);XCTAssertTrue(page.devSelect(id:id));window.close()
            XCTAssertTrue(all(root).compactMap {$0 as? HostDrawerOverlay}.isEmpty)
        }
    }
}
