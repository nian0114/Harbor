import AppKit
import HarborKit
import XCTest
@testable import Harbor
final class HostDrawerShadowTests: XCTestCase {
    func testRetainedDrawerFollowsTheBrowserShadowGoldensAndKeepsItsSingleCornerOutline() throws {
        let old=Theme.appThemeID,mode=Theme.mode;defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        var host=HostRec(id:"public-shadow-fixture");host.proto="local";host.os="local";host.name="Local shell"
        let drawer=HostDrawer(host:host,store:HostStore(),frame:NSRect(x:0,y:0,width:400,height:848))
        // Frozen CSS shadows:light blur50/y18 plus blur4/y1 contact;
        // dark blur60/y22, no contact. Native Gaussian radii are half CSS blur.
        let goldens:[(String,UInt32,Double,Bool)]=[("harbor-light",0x0c1e28,0.22,false),("nordic-mist",0x0f1930,0.20,false),("warm-sand",0x24180e,0.22,false),("midnight-slate",0,0.58,true),("graphite-pro",0,0.62,true),("forest-night",0,0.60,true)]
        for (id,rgb,alpha,dark) in goldens {
            Theme.appThemeID=id;Theme.mode=dark ? .dark:.light;Theme.reapply()
            for size in [NSSize(width:400,height:848),NSSize(width:320,height:480),NSSize(width:400,height:848)] {
                drawer.setFrameSize(size);drawer.needsLayout=true;drawer.layoutSubtreeIfNeeded()
                XCTAssertEqual(drawer.shadow?.shadowBlurRadius,dark ? 30:25)
                XCTAssertEqual(drawer.shadow?.shadowOffset,NSSize(width:0,height:dark ? 22:18))
                XCTAssertEqual(drawer.shadow?.shadowColor as? NSColor,Theme.RGBA(rgb,alpha).color)
                let contacts=drawer.layer?.sublayers?.filter {$0.name == "harbor-pop-contact"} ?? []
                XCTAssertEqual(contacts.count,1)
                if let contact=contacts.first {
                    XCTAssertEqual(contact.shadowOpacity,dark ? 0:1)
                    XCTAssertEqual(contact.shadowRadius,2)
                    XCTAssertEqual(contact.shadowOffset,CGSize(width:0,height:1))
                    XCTAssertEqual(contact.shadowPath?.boundingBox,drawer.bounds)
                    if let mask=contact.mask as? CAShapeLayer,let path=mask.path {
                        XCTAssertFalse(path.contains(CGPoint(x:128+size.width-0.5,y:128.5),using:.evenOdd))
                        XCTAssertTrue(path.contains(CGPoint(x:128.5,y:128.5),using:.evenOdd))
                    } else { XCTFail("Missing outside-only contact mask") }
                }
                if let path=drawer.layer?.shadowPath {
                    XCTAssertEqual(path.boundingBox,drawer.bounds)
                    XCTAssertFalse(path.contains(CGPoint(x:0.5,y:0.5)))
                    XCTAssertTrue(path.contains(CGPoint(x:size.width-0.5,y:0.5)))
                    XCTAssertTrue(path.contains(CGPoint(x:0.5,y:size.height-0.5)))
                    XCTAssertTrue(path.contains(CGPoint(x:size.width-0.5,y:size.height-0.5)))
                } else { XCTFail("Missing single-corner shadow path") }
            }
        }
    }
    func testNativeParentRenderingKeepsTheFullDrawerScrollViewport() throws {
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;defer { window.close() }
        var host=HostRec(id:"public-shadow-viewport");host.proto="local";host.os="local";host.name="Local shell"
        let drawer=HostDrawer(host:host,store:HostStore(),frame:NSRect(x:80,y:80,width:400,height:480))
        let root=try XCTUnwrap(window.contentView);root.wantsLayer=true;root.layer?.hbBg="content";root.addSubview(drawer)
        func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
        for width:CGFloat in [400,320,400] {
            drawer.setFrameSize(NSSize(width:width,height:480))
            for _ in 0..<8 { drawer.needsLayout=true;root.layoutSubtreeIfNeeded() }
            let canvas=try XCTUnwrap(UICaptureBitmap(width:1400,height:900));canvas.paint(root,in:root.bounds)
            let views=all(drawer),scroll=try XCTUnwrap(views.compactMap {$0 as? NSScrollView}.first)
            let first=try XCTUnwrap(views.first {$0.accessibilityIdentifier()=="drawer-row-protocol"})
            XCTAssertEqual(scroll.scrollerStyle,.overlay)
            XCTAssertEqual(scroll.contentView.bounds.width,width-2,accuracy:0.01)
            XCTAssertEqual(first.bounds.width,width-46,accuracy:0.01)
        }
    }

}
