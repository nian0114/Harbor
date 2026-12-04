import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceDockReducedMotionTests:AppControllerTestCase {
    // Exercise visible-owner policy without ordering or capturing a desktop window.
    private final class VisibleWindow:NSWindow { override var isVisible:Bool { true } }
    private func fixture(_ body:(VisibleWindow,NSView,WorkspaceDockPreview)throws->Void) throws {
        let reduce=ViewEntrance.devReduceMotion
        let root=NSView(frame:NSRect(x:0,y:0,width:800,height:600))
        let window=VisibleWindow(contentRect:root.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=root
        defer { window.close();ViewEntrance.devReduceMotion=reduce }
        let preview=WorkspaceDockPreview(frame:NSRect(x:20,y:20,width:300,height:400))
        root.addSubview(preview);preview.layoutSubtreeIfNeeded()
        try body(window,root,preview)
    }
    private func assertDockMotion(_ preview:WorkspaceDockPreview,file:StaticString=#filePath,line:UInt=#line) throws {
        let layer=try XCTUnwrap(preview.layer,file:file,line:line)
        let glow=try XCTUnwrap(layer.sublayers?.first,file:file,line:line),mask=try XCTUnwrap(glow.mask,file:file,line:line)
        for (target,keys) in [(layer,["position","bounds"]),(glow,["position","bounds","path","shadowPath"]),(mask,["position","bounds","path"])] {
            for key in keys {
                let motion=try XCTUnwrap(target.animation(forKey:"harbor-dock-"+key) as? CABasicAnimation,key,file:file,line:line)
                XCTAssertEqual(motion.duration,0.12,file:file,line:line)
                var first:[Float]=[0,0],last:[Float]=[0,0]
                motion.timingFunction?.getControlPoint(at:1,values:&first);motion.timingFunction?.getControlPoint(at:2,values:&last)
                XCTAssertEqual(first,[0.22,1],file:file,line:line);XCTAssertEqual(last,[0.36,1],file:file,line:line)
            }
        }
    }
    func testReducedMotionStillInterpolatesTheDockRectangleAndInsetPaths() throws {
        try fixture { _,_,preview in
            ViewEntrance.devReduceMotion=true
            let destination=NSRect(x:400,y:40,width:250,height:500)
            preview.move(to:destination,animated:true)
            XCTAssertEqual(preview.frame,destination)
            try assertDockMotion(preview)
            XCTAssertNil(preview.hitTest(NSPoint(x:20,y:20)))
            XCTAssertFalse(preview.acceptsFirstResponder)
        }
    }
    func testEnablingReducedMotionKeepsDockMotionButFinishesOrdinaryEntrances() throws {
        try fixture { _,root,preview in
            ViewEntrance.devReduceMotion=false
            preview.move(to:NSRect(x:400,y:40,width:250,height:500),animated:true)
            try assertDockMotion(preview)
            let ordinary=NSView(frame:NSRect(x:0,y:0,width:100,height:100));ordinary.wantsLayer=true;root.addSubview(ordinary)
            ViewEntrance.show(ordinary,duration:1,key:"harbor-test-suppressed")
            XCTAssertNotNil(ordinary.layer?.animation(forKey:"harbor-test-suppressed"))
            ViewEntrance.devReduceMotion=true
            XCTAssertNil(ordinary.layer?.animation(forKey:"harbor-test-suppressed"))
            try assertDockMotion(preview)
        }
    }
    func testPreservedDockMotionStillCleansUpOnHideDetachWindowCloseAndExplicitSnap() throws {
        for action in ["hide","detach","close","snap"] {
            try fixture { window,_,preview in
                ViewEntrance.devReduceMotion=true
                preview.move(to:NSRect(x:400,y:40,width:250,height:500),animated:true)
                try assertDockMotion(preview)
                let layer=try XCTUnwrap(preview.layer),glow=try XCTUnwrap(layer.sublayers?.first),mask=try XCTUnwrap(glow.mask)
                switch action {
                case "hide":preview.isHidden=true;preview.viewDidHide()
                case "detach":preview.removeFromSuperview()
                case "close":window.close()
                default:preview.move(to:NSRect(x:40,y:40,width:200,height:300),animated:false)
                }
                for target in [layer,glow,mask] { XCTAssertTrue(target.animationKeys()?.isEmpty ?? true,action) }
            }
        }
    }
    func testPreservedPolicyIsPerLayerAndCanBeReplacedOnAReusedAnimationKey() throws {
        try fixture { _,_,preview in
            ViewEntrance.devReduceMotion=false
            let a=CALayer(),b=CALayer(),motion=WorkspaceDockPreview.geometryMotion("opacity",from:0,to:1)
            preview.layer?.addSublayer(a);preview.layer?.addSublayer(b)
            ViewEntrance.add(motion,to:a,key:"harbor-policy-reused",owner:preview,reducedMotion:.preserve)
            ViewEntrance.add(motion,to:b,key:"harbor-policy-reused",owner:preview)
            ViewEntrance.devReduceMotion=true
            XCTAssertNotNil(a.animation(forKey:"harbor-policy-reused"))
            XCTAssertNil(b.animation(forKey:"harbor-policy-reused"))
            ViewEntrance.add(motion,to:a,key:"harbor-policy-reused",owner:preview)
            XCTAssertNil(a.animation(forKey:"harbor-policy-reused"))
            ViewEntrance.add(motion,to:a,key:"harbor-policy-reused",owner:preview,reducedMotion:.preserve)
            XCTAssertNotNil(a.animation(forKey:"harbor-policy-reused"))
            ViewEntrance.finishAll()
            XCTAssertNil(a.animation(forKey:"harbor-policy-reused"))
        }
    }
}
