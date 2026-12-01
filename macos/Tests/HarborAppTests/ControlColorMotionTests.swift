import AppKit
import XCTest
@testable import Harbor

final class ControlColorMotionTests: XCTestCase {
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
