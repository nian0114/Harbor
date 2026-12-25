import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class NewTabGeometrySkinTests: XCTestCase {
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func render(_ view:NSView) throws -> NSBitmapImageRep {
        let canvas=try XCTUnwrap(UICaptureBitmap(width:Int(view.bounds.width),height:Int(view.bounds.height)))
        canvas.paint(view,in:view.bounds)
        return try XCTUnwrap(NSBitmapImageRep(data:try XCTUnwrap(canvas.png)))
    }
    private func matches(_ image:NSBitmapImageRep,x:Int,y:Int,color:Theme.RGBA) -> Bool {
        var pixel=[Int](repeating:0,count:4);image.getPixel(&pixel,atX:x,y:y)
        return zip(pixel.prefix(3),[color.r,color.g,color.b]).allSatisfy { abs(Double($0)-$1*255)<=2 }
    }
    func testSectionFramesFollowSeventeenPointHeadingsAndSixtyNinePointQuickCards() throws {
        let page=NewTabPage(store:HostStore(vault:nil));page.frame=NSRect(x:0,y:0,width:1400,height:848)
        page.layoutSubtreeIfNeeded()
        let quick=try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier()=="new-tab-local" })
        let title=try XCTUnwrap(descendants(page).compactMap { $0 as? NSTextField }.first { $0.stringValue==L("快速开始") })
        let recent=try XCTUnwrap(descendants(page).compactMap { $0 as? NSTextField }.first { $0.stringValue==L("最近连接") })
        let empty=try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier()=="new-tab-empty" })
        XCTAssertEqual(title.frame.minY,156);XCTAssertEqual(title.frame.height,17)
        XCTAssertEqual(quick.frame.minY,title.frame.maxY+12);XCTAssertEqual(quick.frame.height,69)
        let collaboration = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier()=="new-tab-collaboration" })
        let host = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier()=="new-tab-host" })
        XCTAssertEqual(quick.frame.width,355)
        XCTAssertEqual(collaboration.frame,quick.frame.offsetBy(dx:0,dy:79))
        XCTAssertEqual(host.frame,collaboration.frame.offsetBy(dx:365,dy:0))
        XCTAssertEqual(recent.frame.minY,host.frame.maxY+34);XCTAssertEqual(recent.frame.height,17)
        XCTAssertEqual(empty.frame.minY,recent.frame.maxY+12);XCTAssertEqual(empty.frame.minY,396)
        XCTAssertEqual(empty.frame.height,188)
        let heading=try XCTUnwrap(descendants(empty).compactMap { $0 as? NSTextField }.first { $0.stringValue==L("没有匹配的主机") })
        let detail=try XCTUnwrap(descendants(empty).compactMap { $0 as? NSTextField }.first { $0.stringValue==L("试试 IP、用户名或主机分组") })
        let clear=try XCTUnwrap(descendants(empty).first { $0.accessibilityIdentifier()=="new-tab-clear" })
        // Native glyph fields keep their own height inside the CSS line boxes.
        XCTAssertEqual(heading.frame.midY,78);XCTAssertEqual(detail.frame.midY,103.5)
        XCTAssertEqual(clear.frame.height,27)
        let scroll=try XCTUnwrap(empty.enclosingScrollView)
        XCTAssertGreaterThanOrEqual(scroll.documentView!.frame.height,empty.frame.maxY+48)
    }
    func testRetainedRecentHoverAndEmptyOutlineUseEverySkinAndKeepRouting() throws {
        let oldID=Theme.appThemeID,mode=Theme.mode,reduced=ViewEntrance.devReduceMotion
        let object=try XCTUnwrap(hb_obj_new("host"));defer { hb_obj_free(object) }
        hb_obj_set_str(object,"name","Geometry local fixture");hb_obj_set_str(object,"proto","local")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        let id=String(cString:hb_obj_id(object))
        defer { _=hb_vault_delete(Vault.shared.vault,id);Theme.appThemeID=oldID;Theme.mode=mode;ViewEntrance.devReduceMotion=reduced;Theme.reapply() }
        ViewEntrance.devReduceMotion=true
        let page=NewTabPage()
        let row=try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier()=="new-tab-recent-"+id } as? NSButton)
        row.frame=NSRect(x:0,y:0,width:500,height:62)
        let emptyPage=NewTabPage(store:HostStore(vault:nil));emptyPage.frame=NSRect(x:0,y:0,width:1400,height:848);emptyPage.layoutSubtreeIfNeeded()
        let empty=try XCTUnwrap(descendants(emptyPage).first { $0.accessibilityIdentifier()=="new-tab-empty" })
        let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0))
        var opened:[HostConnectIntent]=[];page.onConnect={ opened.append($0) }
        for skin in AppTheme.all {
            Theme.appThemeID=skin.id;Theme.mode=skin.isDark ? .dark : .light;Theme.reapply()
            row.mouseEntered(with:event)
            XCTAssertTrue(matches(try render(row),x:250,y:8,color:skin.color("hover-bg")),skin.id)
            row.mouseExited(with:event)
            XCTAssertTrue(matches(try render(row),x:250,y:8,color:skin.color("card")),skin.id)
            let bitmap=try render(empty)
            XCTAssertGreaterThan((200..<280).filter { matches(bitmap,x:$0,y:0,color:skin.color("line-strong")) }.count,20,skin.id)
            row.performClick(nil);XCTAssertEqual(opened.last,.saved(id))
        }
        XCTAssertEqual(opened.count,6)
    }
}
