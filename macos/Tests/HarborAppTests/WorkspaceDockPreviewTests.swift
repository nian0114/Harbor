import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceDockPreviewTests:XCTestCase {
    func testRetainedPreviewTracksAllApplicationThemeTokens() throws {
        let old=Theme.appThemeID,mode=Theme.mode;Theme.appThemeID="harbor-light";Theme.mode = .light;Theme.reapply()
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        let preview=WorkspaceDockPreview(frame:NSRect(x:0,y:0,width:300,height:200))
        for skin in ["harbor-light","nordic-mist","warm-sand","midnight-slate","graphite-pro","forest-night"] {
            Theme.appThemeID=skin;Theme.mode=AppTheme.for(skin).isDark ? .dark : .light;Theme.reapply()
            XCTAssertEqual(preview.layer?.backgroundColor,Theme.c("accent-soft-strong").color.cgColor)
            XCTAssertEqual(preview.layer?.borderColor,Theme.blue.color.cgColor)
            XCTAssertEqual(preview.layer?.borderWidth,2);XCTAssertEqual(preview.layer?.cornerRadius,9)
            XCTAssertNil(preview.hitTest(CGPoint(x:30,y:30)))
        }
    }
    func testInsetGlowIsConfinedInsideTheBorderAndFollowsTheme() throws {
        let preview=WorkspaceDockPreview(frame:NSRect(x:0,y:0,width:300,height:200));preview.layoutSubtreeIfNeeded()
        let glow=try XCTUnwrap(preview.layer?.sublayers?.first { $0.name=="workspace-dock-inset-glow" } as? CAShapeLayer)
        let clip=try XCTUnwrap(glow.mask as? CAShapeLayer)
        XCTAssertEqual(glow.shadowRadius,12);XCTAssertEqual(glow.shadowOffset,.zero)
        XCTAssertEqual(glow.shadowColor,Theme.c("accent-glow").color.cgColor)
        XCTAssertEqual(glow.fillRule,.evenOdd)
        XCTAssertEqual(clip.path?.boundingBoxOfPath,NSRect(x:2,y:2,width:296,height:196))
        XCTAssertFalse(try XCTUnwrap(glow.path).contains(CGPoint(x:150,y:100),using:.evenOdd))
        XCTAssertTrue(try XCTUnwrap(clip.path).contains(CGPoint(x:150,y:100)))
        XCTAssertFalse(try XCTUnwrap(clip.path).contains(CGPoint(x:1,y:100)))
    }
    func testSelectedHalvesAndCenterKeepThreePointMarginsAndClampTinyTargets() {
        let rect=NSRect(x:10,y:20,width:100,height:80)
        for (zone,expected) in [(WsModel.Dock.left,NSRect(x:13,y:23,width:44,height:74)),(.right,NSRect(x:63,y:23,width:44,height:74)),(.top,NSRect(x:13,y:63,width:94,height:34)),(.bottom,NSRect(x:13,y:23,width:94,height:34)),(.center,NSRect(x:13,y:23,width:94,height:74))] {
            XCTAssertEqual(WorkspaceDockPreview.targetFrame(rect,zone:zone),expected)
        }
        let tiny=WorkspaceDockPreview.targetFrame(NSRect(x:0,y:0,width:4,height:2),zone:.left)
        XCTAssertEqual(tiny,NSRect(x:3,y:3,width:0,height:0))
    }
    func testGeometryMotionOnlyInterpolatesItsRequestedPropertyFor120ms() {
        for path in ["position","bounds","path","shadowPath"] {
            let motion=WorkspaceDockPreview.geometryMotion(path,from:1,to:2)
            XCTAssertEqual(motion.keyPath,path);XCTAssertEqual(motion.duration,0.12)
            var first:[Float]=[0,0],second:[Float]=[0,0]
            motion.timingFunction?.getControlPoint(at:1,values:&first);motion.timingFunction?.getControlPoint(at:2,values:&second)
            XCTAssertEqual(first,[0.22,1]);XCTAssertEqual(second,[0.36,1])
            XCTAssertEqual(motion.fromValue as? Int,1);XCTAssertEqual(motion.toValue as? Int,2)
        }
    }
    func testOffscreenGeometrySnapsWithoutAVisibleWindowAndDetachClearsMasksToo() throws {
        let preview=WorkspaceDockPreview(frame:NSRect(x:0,y:0,width:100,height:100)),host=NSView(frame:NSRect(x:0,y:0,width:500,height:400))
        host.addSubview(preview)
        let window=NSWindow(contentRect:host.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=host;defer { window.close() }
        let rect=NSRect(x:100,y:20,width:200,height:300)
        preview.move(to:rect,animated:true);XCTAssertEqual(preview.frame,rect)
        XCTAssertTrue(preview.layer?.animationKeys()?.isEmpty ?? true)
        let root=try XCTUnwrap(preview.layer),glow=try XCTUnwrap(root.sublayers?.first),mask=try XCTUnwrap(glow.mask)
        let motion=WorkspaceDockPreview.geometryMotion("opacity",from:0,to:1)
        ViewEntrance.add(motion,to:root,key:"harbor-dock-test",owner:preview)
        ViewEntrance.add(motion,to:mask,key:"harbor-dock-test",owner:preview)
        XCTAssertNotNil(mask.animation(forKey:"harbor-dock-test"))
        preview.removeFromSuperview()
        XCTAssertNil(root.animation(forKey:"harbor-dock-test"));XCTAssertNil(mask.animation(forKey:"harbor-dock-test"))
        XCTAssertFalse(window.isVisible);XCTAssertFalse(preview.acceptsFirstResponder)
    }

}
