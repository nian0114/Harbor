import AppKit
import QuartzCore
import XCTest
@testable import Harbor

final class TactileFeedbackTests:XCTestCase {
    private func mounted(_ body:(NSWindow,HBtn) throws -> Void) rethrows {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:600,height:400),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { TactileFeedback.finishAll(); window.close() }
        let button = HBtn("Primary",style:.primary); button.frame = NSRect(x:40,y:40,width:160,height:36)
        window.contentView!.addSubview(button); window.orderFrontRegardless(); window.contentView!.layoutSubtreeIfNeeded()
        try body(window,button)
    }
    func testPressAndSpringRetargetFromPresentationWithoutChangingFramesOrSendingActions() throws {
        try mounted { window,button in
            let saved = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
            defer { ViewEntrance.devReduceMotion = saved }
            var actions = 0; button.onTap = { actions += 1 }
            let feedback = try XCTUnwrap(TactileFeedback.forView(button)), frame = button.frame
            feedback.update(hovered:true,pressed:true)
            let down = try XCTUnwrap(button.layer?.animation(forKey:"harbor-tactile-transform") as? CABasicAnimation)
            XCTAssertEqual(down.duration,0.065); XCTAssertEqual(button.layer?.transform.m11 ?? 0,0.968,accuracy:0.0001)
            XCTAssertEqual(button.frame,frame); XCTAssertEqual(actions,0)
            CATransaction.flush(); RunLoop.main.run(until:Date(timeIntervalSinceNow:0.025))
            let current = button.layer?.presentation()?.transform.m11
            feedback.update(hovered:true,pressed:false)
            let up = try XCTUnwrap(button.layer?.animation(forKey:"harbor-tactile-transform") as? CABasicAnimation)
            XCTAssertEqual(up.duration,0.22)
            if let current { XCTAssertEqual((up.fromValue as? NSValue)?.caTransform3DValue.m11 ?? 0,current,accuracy:0.01) }
            var point:[Float] = [0,0]; up.timingFunction?.getControlPoint(at:1,values:&point); XCTAssertEqual(point,[0.34,1.42])
            XCTAssertEqual(actions,0); button.performClick(nil); XCTAssertEqual(actions,1)
            TactileFeedback.install()
            feedback.update(hovered:true,pressed:true)
            NotificationCenter.default.post(name:NSWindow.didResignKeyNotification,object:window)
            XCTAssertTrue(CATransform3DIsIdentity(button.layer!.transform))
            window.close(); TactileFeedback.finishAll(); XCTAssertTrue(CATransform3DIsIdentity(button.layer!.transform))
        }
    }
    func testOnlyApprovedTargetsReceiveFeedbackAndDisabledReducedMotionStatesAreImmediate() throws {
        try mounted { window,button in
            let field = NSTextField(frame:NSRect(x:0,y:0,width:100,height:24)); button.addSubview(field)
            XCTAssertNil(TactileFeedback.target(from:field))
            XCTAssertNil(TactileFeedback.target(from:NSButton(checkboxWithTitle:"Check",target:nil,action:nil)))
            XCTAssertTrue(TactileFeedback.target(from:button) === button)
            let feedback = try XCTUnwrap(TactileFeedback.forView(button))
            button.isEnabled = false; feedback.update(hovered:true,pressed:true)
            XCTAssertTrue(CATransform3DIsIdentity(button.layer!.transform))
            button.isEnabled = true
            let old = ViewEntrance.devReduceMotion; defer { ViewEntrance.devReduceMotion = old }
            ViewEntrance.devReduceMotion = true; feedback.update(hovered:true,pressed:true)
            XCTAssertEqual(button.layer?.transform.m11 ?? 0,0.968,accuracy:0.0001)
            XCTAssertNil(button.layer?.animation(forKey:"harbor-tactile-transform"))
            feedback.update(hovered:false,pressed:false); XCTAssertTrue(CATransform3DIsIdentity(button.layer!.transform))
        }
    }
    func testCardLiftPressAndShadowReturnToTheirOriginalModel() throws {
        try mounted { window,_ in
            let card = HostCard(frame:NSRect(x:40,y:140,width:260,height:90)); window.contentView!.addSubview(card)
            let frame = card.frame, shadow = card.shadow?.shadowBlurRadius
            let feedback = try XCTUnwrap(TactileFeedback.forView(card))
            feedback.update(hovered:true,pressed:false)
            XCTAssertEqual(card.shadow?.shadowBlurRadius,9)
            feedback.update(hovered:true,pressed:true)
            XCTAssertEqual(card.layer?.transform.m11 ?? 0,0.986,accuracy:0.0001); XCTAssertEqual(card.shadow?.shadowBlurRadius,shadow)
            feedback.update(hovered:true,pressed:false)
            let release = try XCTUnwrap(card.layer?.animation(forKey:"harbor-tactile-transform"))
            XCTAssertEqual(release.duration,0.24); XCTAssertEqual(card.frame,frame)
            feedback.update(hovered:false,pressed:false)
            XCTAssertEqual(card.shadow?.shadowBlurRadius,shadow)
            XCTAssertTrue(CATransform3DIsIdentity(card.layer!.transform))
            feedback.finish(); XCTAssertEqual(card.shadow?.shadowBlurRadius,shadow); XCTAssertTrue(CATransform3DIsIdentity(card.layer!.transform))
        }
    }
}
