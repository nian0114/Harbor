import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SSHMenuPressTests:AppControllerTestCase {
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    func testPublicSplitMenuUsesRowPressAndReleaseWithoutSubmittingOrMovingItsFrame() throws {
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900))
        window.alphaValue=0;window.orderBack(nil)
        let reduce=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        defer { TactileFeedback.finishAll();window.close();ViewEntrance.devReduceMotion=reduce }
        window.openSSH(hostId:nil,quickTarget:"example.invalid",title:"example.invalid")
        let root=try XCTUnwrap(window.contentView);root.layoutSubtreeIfNeeded()
        let page=try XCTUnwrap(all(root).compactMap { $0 as? SSHOnboardingPage }.first)
        let more=try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="ssh-onboarding-more" } as? NSButton)
        more.performClick(nil);root.layoutSubtreeIfNeeded()
        let row=try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="ssh-onboarding-continue" } as? SSHFlowButton)
        XCTAssertEqual(row.kind,.menu);XCTAssertFalse(row.isHiddenOrHasHiddenAncestor)
        let frame=row.frame,feedback=try XCTUnwrap(TactileFeedback.forView(row))
        var calls=0;row.fire={ calls += 1 };ViewEntrance.devReduceMotion=false
        feedback.update(hovered:true,pressed:true)
        let down=try XCTUnwrap(row.layer?.animation(forKey:"harbor-tactile-transform") as? CABasicAnimation)
        XCTAssertEqual(down.duration,0.06,accuracy:0.00001)
        let layer=try XCTUnwrap(row.layer),transform=layer.transform
        XCTAssertEqual(transform.m11,0.984,accuracy:0.00001)
        let centerDisplacement=(0.5-layer.anchorPoint.y)*layer.bounds.height*(transform.m22-1)+transform.m42
        XCTAssertEqual(centerDisplacement,0,accuracy:0.00001)
        var first:[Float]=[0,0],second:[Float]=[0,0]
        down.timingFunction?.getControlPoint(at:1,values:&first);down.timingFunction?.getControlPoint(at:2,values:&second)
        XCTAssertEqual(first,[0.2,0]);XCTAssertEqual(second,[0.4,1])
        feedback.update(hovered:true,pressed:false)
        let up=try XCTUnwrap(row.layer?.animation(forKey:"harbor-tactile-transform") as? CABasicAnimation)
        XCTAssertEqual(up.duration,0.24,accuracy:0.00001)
        up.timingFunction?.getControlPoint(at:1,values:&first);up.timingFunction?.getControlPoint(at:2,values:&second)
        XCTAssertEqual(first,[0.34,1.36]);XCTAssertEqual(second,[0.64,1])
        XCTAssertEqual(row.frame,frame);XCTAssertEqual(calls,0)
        XCTAssertEqual(page.phase,.username)
    }
}
