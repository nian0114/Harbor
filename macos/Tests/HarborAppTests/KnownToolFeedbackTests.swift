import AppKit
import HarborKit
import XCTest
@testable import Harbor

private final class KnownToolActionCounter: NSObject {
    var calls = 0
    @objc func activate(_ sender:Any?) { calls += 1 }
}

final class KnownToolFeedbackTests: XCTestCase {
    func testRenderedHoverReversesContinuouslyAndSelectionThemeAndDisabledStatesResolve() throws {
        let button = KnownToolButton(icon:"calendar",title:"Sort")
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:100,height:80),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; button.frame = NSRect(x:20,y:20,width:30,height:30)
        window.contentView!.addSubview(button); window.orderFrontRegardless()
        let motion = ViewEntrance.devReduceMotion, theme = Theme.mode
        ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = motion; Theme.mode = theme; Theme.reapply(); window.close() }
        let event = try XCTUnwrap(NSEvent.enterExitEvent(with:.mouseEntered,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,trackingNumber:0,userData:nil))
        func alpha() throws -> CGFloat {
            let bitmap = try XCTUnwrap(button.bitmapImageRepForCachingDisplay(in:button.bounds))
            button.cacheDisplay(in:button.bounds,to:bitmap)
            return try XCTUnwrap(bitmap.colorAt(x:2,y:bitmap.pixelsHigh/2)).alphaComponent
        }
        XCTAssertEqual(try alpha(),0,accuracy:0.01)
        button.mouseEntered(with:event); RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        let halfway = try alpha(); XCTAssertGreaterThan(halfway,0); XCTAssertLessThan(halfway,1)
        button.mouseExited(with:event)
        XCTAssertEqual(try alpha(),halfway,accuracy:0.12)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.2)); XCTAssertEqual(try alpha(),0,accuracy:0.01)
        button.selected = true; RunLoop.main.run(until:Date(timeIntervalSinceNow:0.2))
        XCTAssertEqual(try alpha(),1,accuracy:0.01)
        button.selected = false; RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))
        Theme.mode = .dark; Theme.reapply()
        XCTAssertEqual(try alpha(),0,accuracy:0.01)
        ViewEntrance.devReduceMotion = true; button.mouseEntered(with:event)
        XCTAssertEqual(try alpha(),1,accuracy:0.01)
        button.isEnabled = false
        XCTAssertEqual(try alpha(),0,accuracy:0.01)
    }
    func testIconPressKeepsTheNativeTargetActionAndHitFrame() throws {
        let button = KnownToolButton(icon:"grid",title:"View"), counter = KnownToolActionCounter()
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:100,height:80),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; button.frame = NSRect(x:20,y:20,width:30,height:30)
        button.target = counter; button.action = #selector(KnownToolActionCounter.activate(_:))
        window.contentView!.addSubview(button); window.orderFrontRegardless()
        let prior = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = prior; TactileFeedback.finishAll(); window.close() }
        let feedback = try XCTUnwrap(TactileFeedback.forView(button)), frame = button.frame
        feedback.update(hovered:true,pressed:true)
        XCTAssertEqual(button.layer?.animation(forKey:"harbor-tactile-transform")?.duration,0.06)
        XCTAssertEqual(button.layer?.transform.m11 ?? 0,0.9,accuracy:0.0001)
        feedback.update(hovered:true,pressed:false)
        XCTAssertEqual(button.layer?.animation(forKey:"harbor-tactile-transform")?.duration,0.22)
        XCTAssertEqual(button.frame,frame); XCTAssertEqual(counter.calls,0)
        XCTAssertTrue(window.contentView!.hitTest(NSPoint(x:frame.midX,y:frame.midY)) === button)
        button.performClick(nil); XCTAssertEqual(counter.calls,1)
        button.isEnabled = false; button.performClick(nil); XCTAssertEqual(counter.calls,1)
    }
}
