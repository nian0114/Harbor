import AppKit
import XCTest
@testable import Harbor

final class ControlColorMotionTests: XCTestCase {
    func testRepeatedSettledTargetsDoNotPublishOrInvalidateAgain() {
        let previous = ViewEntrance.devReduceMotion
        defer { ViewEntrance.devReduceMotion = previous }
        let owner = NSView(), motion = ControlColorMotion(in:owner)
        var updates = 0
        motion.onUpdate = { updates += 1 }
        motion.set([.black],animated:false)
        XCTAssertEqual(updates,1)
        for reduced in [false,true] {
            ViewEntrance.devReduceMotion = reduced
            for animated in [false,true] {
                for _ in 0..<12 { motion.set([.black],animated:animated) }
            }
        }
        XCTAssertEqual(updates,1,"Settled colors must not reenter paint callbacks")
        motion.set([.white],animated:false)
        XCTAssertEqual(updates,2)
    }
    private final class VisibleWindow:NSWindow { override var isVisible:Bool { true } }
    func testPreservedPolicyKeepsReversalAndRepeatedTargetsWhileDefaultPolicyStillSnaps() throws {
        let reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        defer { ViewEntrance.devReduceMotion=reduced }
        let owner=NSView(frame:NSRect(x:0,y:0,width:100,height:30))
        let window=VisibleWindow(contentRect:owner.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=owner;defer { window.close() }
        let normal=ControlColorMotion(in:owner),preserved=ControlColorMotion(in:owner,duration:0.18,reducedMotion:.preserve)
        for motion in [normal,preserved] { motion.set([.black],animated:false);motion.set([.white],animated:true) }
        XCTAssertFalse(normal.isAnimating);XCTAssertTrue(preserved.isAnimating)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))
        let current=try XCTUnwrap(preserved.colors.first?.usingColorSpace(.sRGB)).redComponent
        XCTAssertGreaterThan(current,0);XCTAssertLessThan(current,1)
        ViewEntrance.devReduceMotion=true;preserved.set([.white],animated:true)
        XCTAssertTrue(preserved.isAnimating)
        XCTAssertEqual(try XCTUnwrap(preserved.colors.first?.usingColorSpace(.sRGB)).redComponent,current,accuracy:0.03)
        preserved.set([.black],animated:true)
        XCTAssertEqual(try XCTUnwrap(preserved.colors.first?.usingColorSpace(.sRGB)).redComponent,current,accuracy:0.03)
        owner.isHidden=true;RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))
        XCTAssertFalse(preserved.isAnimating);XCTAssertEqual(preserved.colors.first?.usingColorSpace(.sRGB)?.redComponent,0)
        owner.isHidden=false;owner.removeFromSuperview();preserved.set([.white],animated:true)
        XCTAssertFalse(preserved.isAnimating);XCTAssertEqual(preserved.colors.first?.usingColorSpace(.sRGB)?.redComponent,1)
    }
    func testRapidReversalStartsFromTheRenderedColorAndClosingStopsTheTimer() throws {
        let owner = NSView(frame:NSRect(x:0,y:0,width:100,height:30))
        let window = NSWindow(contentRect:owner.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = owner; window.orderFrontRegardless()
        defer { window.close() }
        let motion = ControlColorMotion(in:owner)
        motion.set([.clear],animated:false)
        motion.set([NSColor.white.withAlphaComponent(0.1)],animated:true)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        let rendered = try XCTUnwrap(motion.colors.first)
        XCTAssertGreaterThan(rendered.alphaComponent,0)
        XCTAssertLessThan(rendered.alphaComponent,0.1)
        XCTAssertEqual(rendered.usingColorSpace(.sRGB)?.redComponent ?? 0,1,accuracy:0.01)
        motion.set([.clear],animated:true)
        XCTAssertEqual(motion.colors.first?.alphaComponent ?? 0,rendered.alphaComponent,accuracy:0.01)
        window.orderOut(nil)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))
        XCTAssertFalse(motion.isAnimating)
        XCTAssertEqual(motion.colors.first?.alphaComponent,0)
    }
    func testReducedMotionImmediatelyResolvesAnInterruptedColor() {
        let previous = ViewEntrance.devReduceMotion; defer { ViewEntrance.devReduceMotion = previous }
        let owner = NSView(frame:NSRect(x:0,y:0,width:100,height:30))
        let window = NSWindow(contentRect:owner.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = owner; window.orderFrontRegardless()
        defer { window.close() }
        let motion = ControlColorMotion(in:owner)
        motion.set([.black],animated:false); motion.set([.white],animated:true)
        ViewEntrance.devReduceMotion = true; motion.set([.white],animated:true)
        XCTAssertFalse(motion.isAnimating)
        XCTAssertEqual(motion.colors.first?.usingColorSpace(.sRGB)?.redComponent,1)
    }
}
