import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostConnectSkinTests: XCTestCase {
    private func image(_ source: NSImage) throws -> Data {
        let view=NSImageView(image:source);view.frame=NSRect(origin:.zero,size:source.size)
        let canvas=try XCTUnwrap(UICaptureBitmap(width:13,height:13));canvas.paint(view,in:view.bounds)
        return try XCTUnwrap(canvas.png)
    }
    func testRetainedConnectControlRefreshesBothStatesWithoutChangingItsAction() throws {
        let old=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        Theme.appThemeID="harbor-light";Theme.mode = .light
        let card=HostCard(frame:NSRect(x:0,y:0,width:350,height:66))
        var host=HostRec(id:"connect-skin");host.name="Fixture";host.os="local";host.proto="local";card.host=host
        let window=NSWindow(contentRect:card.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=card;defer { window.close() }
        let go=try XCTUnwrap(card.subviews.compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier()=="host-connect-connect-skin" })
        let frame=go.frame,action=go.action
        func hover(_ active:Bool) throws {
            let local=active ? NSPoint(x:go.frame.midX,y:go.frame.midY) : NSPoint(x:5,y:5)
            let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:card.convert(local,to:nil),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
            card.mouseMoved(with:event)
        }
        for hot in [false,true] {
            try hover(hot)
            for skin in AppTheme.all {
                Theme.appThemeID=skin.id;Theme.mode=skin.isDark ? .dark : .light;Theme.reapply()
                XCTAssertEqual(go.layer?.backgroundColor,Theme.c(hot ? "blue" : "subtle").color.cgColor,skin.id)
                XCTAssertEqual(try image(XCTUnwrap(go.image)),try image(hbIcon("plug",size:13,tint:Theme.c(hot ? "onAccent" : "text3").color)),skin.id)
                XCTAssertEqual(go.frame,frame);XCTAssertEqual(go.frame.size,NSSize(width:30,height:30))
                XCTAssertTrue(go.target === card);XCTAssertEqual(go.action,action)
            }
        }
        var connected:[String]=[],opened=0
        card.onGo={ connected.append($0.id) };card.onOpen={ _ in opened+=1 }
        go.performClick(nil);XCTAssertEqual(connected,[host.id]);XCTAssertEqual(opened,0)
        card.isHidden=true;card.isHidden=false
        XCTAssertEqual(go.layer?.backgroundColor,Theme.chip.color.cgColor)
        try hover(true);card.host=nil
        XCTAssertFalse(go.isEnabled);XCTAssertEqual(go.layer?.backgroundColor,Theme.chip.color.cgColor)
        go.performClick(nil);XCTAssertEqual(connected,[host.id])
        card.host=host;try hover(true);card.removeFromSuperview()
        XCTAssertEqual(go.layer?.backgroundColor,Theme.chip.color.cgColor)
    }
}
