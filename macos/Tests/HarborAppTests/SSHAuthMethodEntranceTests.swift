import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SSHAuthMethodEntranceTests:XCTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    private func mount(_ page:SSHOnboardingPage,visible:Bool=true)->NSWindow {
        let w=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        w.isReleasedWhenClosed=false;w.contentView=page
        if visible { w.alphaValue=0;w.orderBack(nil) }
        page.layoutSubtreeIfNeeded();return w
    }
    private func child(_ id:String,_ page:SSHOnboardingPage) throws -> NSView {
        try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="ssh-onboarding-"+id })
    }
    private func button(_ id:String,_ page:SSHOnboardingPage) throws -> NSButton { try XCTUnwrap(child(id,page) as? NSButton) }
    private func auth(_ page:SSHOnboardingPage,reply:@escaping (String?)->Void={_ in}) {
        page.askSecret(.init(passphrase:false,target:true,password:true,title:"Password:",attempt:1),reply:reply)
    }
    func testMethodSwitchReplaysBodyWithoutSubmittingOrLosingTransientInput() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("System Reduce Motion disables entry") }
        let page=SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")),persistence:QuickSSHHostStore(vault:nil)),w=mount(page)
        defer { page.invalidate();w.close() }
        var connects=0,replies=0;page.onConnect={ _,_ in connects += 1 };auth(page) { _ in replies += 1 }
        page.passwordBox.stringValue="ephemeral input fixture"
        let body=try child("body",page);ViewEntrance.cancel(in:body)
        try button("key-mode",page).performClick(nil)
        let group=try XCTUnwrap(body.layer?.animation(forKey:"ssh-flow-body") as? CAAnimationGroup)
        XCTAssertEqual(group.duration,0.2)
        let move=try XCTUnwrap(group.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath=="transform" })
        XCTAssertEqual((move.fromValue as? NSValue)?.caTransform3DValue.m42,8)
        var cp:[Float]=[0,0];group.timingFunction?.getControlPoint(at:1,values:&cp);XCTAssertEqual(cp,[0.22,1]);group.timingFunction?.getControlPoint(at:2,values:&cp);XCTAssertEqual(cp,[0.36,1])
        ViewEntrance.cancel(in:body);try button("key-mode",page).performClick(nil)
        XCTAssertNil(body.layer?.animation(forKey:"ssh-flow-body"))
        try button("password-mode",page).performClick(nil)
        XCTAssertNotNil(body.layer?.animation(forKey:"ssh-flow-body"))
        XCTAssertEqual(page.passwordBox.stringValue,"ephemeral input fixture")
        XCTAssertEqual(connects,0);XCTAssertEqual(replies,0);XCTAssertFalse(page.savedConnection);XCTAssertEqual(page.phase,.authentication)
    }
    func testInitialHeaderStepperAndUsernameBodyKeepIndependentDeclaredTimings() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("System Reduce Motion disables entry") }
        let page=SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("example.invalid")),persistence:QuickSSHHostStore(vault:nil)),w=mount(page)
        defer { page.invalidate();w.close() }
        let body=try child("body",page),frame=body.frame
        page.animateEntrance()
        let header=try child("header",page),headMotion=try XCTUnwrap(header.layer?.animation(forKey:"harbor-entrance") as? CAAnimationGroup)
        let stepMotion=try XCTUnwrap(page.progress.layer?.animation(forKey:"harbor-entrance") as? CAAnimationGroup),step=try XCTUnwrap(stepMotion.animations?.first as? CAAnimationGroup)
        XCTAssertEqual(headMotion.duration,0.26);XCTAssertEqual(step.duration,0.26);XCTAssertEqual(step.beginTime,0.04)
        XCTAssertEqual(stepMotion.duration,0.30,accuracy:0.000001)
        XCTAssertEqual((body.layer?.animation(forKey:"ssh-flow-body") as? CAAnimationGroup)?.duration,0.2)
        XCTAssertEqual(body.frame,frame)
    }
    func testHiddenAndReducedMethodChangesKeepTheDisplayWithoutAddingMotion() throws {
        let saved=ViewEntrance.devReduceMotion;defer { ViewEntrance.devReduceMotion=saved }
        for visible in [false,true] {
            ViewEntrance.devReduceMotion=visible
            let page=SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")),persistence:QuickSSHHostStore(vault:nil)),w=mount(page,visible:visible)
            defer { page.invalidate();w.close() };auth(page)
            let body=try child("body",page)
            try button("key-mode",page).performClick(nil)
            XCTAssertNil(body.layer?.animation(forKey:"ssh-flow-body"));XCTAssertEqual(page.phase,.authentication)
        }
    }
    func testConnectingAndConnectedActionsDoNotInheritThePreviousAuthBodyEntrance() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("System Reduce Motion disables entry") }
        let page=SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")),persistence:QuickSSHHostStore(vault:nil)),w=mount(page)
        defer { page.invalidate();w.close() }
        var answers=0;auth(page) { _ in answers += 1 }
        let body=try child("body",page)
        XCTAssertNotNil(body.layer?.animation(forKey:"ssh-flow-body"))
        page.passwordBox.stringValue="ephemeral fixture";page.submit(save:false)
        XCTAssertEqual(page.phase,.connecting);XCTAssertEqual(answers,1)
        XCTAssertNil(body.layer?.animation(forKey:"ssh-flow-body"))
        auth(page);XCTAssertNotNil(body.layer?.animation(forKey:"ssh-flow-body"))
        page.connected()
        XCTAssertEqual(page.phase,.connected);XCTAssertNil(body.layer?.animation(forKey:"ssh-flow-body"))
        XCTAssertNotNil(page.progress.nodes.last?.layer?.animation(forKey:"ssh-step-pop"))
    }
    func testRestartReplaysHeaderAndStepperWhileRequestingConnectionImmediately() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("System Reduce Motion disables entry") }
        let page=SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")),persistence:QuickSSHHostStore(vault:nil)),w=mount(page)
        defer { page.invalidate();w.close() }
        var requests=0;page.onConnect={ _,_ in requests += 1 }
        page.failed("isolated failure",details:nil);page.startOver()
        XCTAssertEqual(requests,1);XCTAssertEqual(page.phase,.connecting)
        let header=try child("header",page),group=try XCTUnwrap(header.layer?.animation(forKey:"harbor-entrance") as? CAAnimationGroup)
        XCTAssertEqual(group.duration,0.26)
        let outer=try XCTUnwrap(page.progress.layer?.animation(forKey:"harbor-entrance") as? CAAnimationGroup)
        XCTAssertEqual(outer.animations?.first?.beginTime,0.04)
        XCTAssertNil(try child("body",page).layer?.animation(forKey:"ssh-flow-body"));XCTAssertFalse(page.savedConnection)
    }
    func testDisconnectRetainsTheConnectionPageWithoutReplayingItsHeader() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("System Reduce Motion disables entry") }
        let leaf=SSHTab(hostId:nil,quickTarget:"deploy@example.invalid",window:nil,title:"Audit"),w=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        w.isReleasedWhenClosed=false;w.alphaValue=0;w.contentView=leaf.view;w.orderBack(nil)
        defer { leaf.kill();w.close() }
        let old=try XCTUnwrap(leaf.onboarding),id=leaf.wsLeafId
        let entry = try child("header",old).layer?.animation(forKey:"harbor-entrance")?.duration
        leaf.connDisconnected(leaf.conn)
        let page=try XCTUnwrap(leaf.onboarding),header=try child("header",page)
        XCTAssertTrue(page === old);XCTAssertEqual(leaf.wsLeafId,id);XCTAssertNil(leaf.session)
        XCTAssertEqual(header.layer?.animation(forKey:"harbor-entrance")?.duration,entry)
    }
}
