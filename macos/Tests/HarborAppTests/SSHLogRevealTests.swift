import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SSHLogRevealTests:XCTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    private func page(_ proto:String="ssh") -> SSHOnboardingPage {
        var host=HostRec(id:"");host.proto=proto;host.name="Audit";host.address="example.invalid";host.user="deploy"
        return SSHOnboardingPage(host:host,persistence:QuickSSHHostStore(vault:nil))
    }
    private func mount(_ page:SSHOnboardingPage,visible:Bool=true)->NSWindow {
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=page
        if visible { window.alphaValue=0;window.orderBack(nil) }
        page.layoutSubtreeIfNeeded();return window
    }
    private func log(_ page:SSHOnboardingPage) throws -> NSView { try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="ssh-onboarding-log-card" }) }
    func testAutomaticFailureRevealUsesLogEaseInEveryProtocolWithoutCallingConnectOrSaving() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("System Reduce Motion disables entry") }
        for proto in ["ssh","rdp","vnc"] {
            let page=page(proto),window=mount(page);defer { page.invalidate();window.close() }
            var connects=0;page.onConnect={ _,_ in connects += 1 }
            let box=try log(page);XCTAssertTrue(box.isHidden)
            page.failed("isolated failure",details:nil)
            let motion=try XCTUnwrap(box.layer?.animation(forKey:"harbor-entrance") as? CAAnimationGroup)
            XCTAssertEqual(motion.duration,0.32)
            let move=try XCTUnwrap(motion.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath=="transform" })
            XCTAssertEqual((move.fromValue as? NSValue)?.caTransform3DValue.m42,-8)
            var cp:[Float]=[0,0];motion.timingFunction?.getControlPoint(at:1,values:&cp);XCTAssertEqual(cp,[0.25,0.1]);motion.timingFunction?.getControlPoint(at:2,values:&cp);XCTAssertEqual(cp,[0.25,1])
            XCTAssertFalse(box.isHidden);XCTAssertEqual(connects,0);XCTAssertFalse(page.savedConnection)
        }
    }
    func testVisibleLogAppendPreservesSelectionAndDoesNotReplayButHideCancels() throws {
        let page=page(),window=mount(page);defer { page.invalidate();window.close() }
        page.append("first diagnostic",stage:0,error:false);page.failed("isolated failure",details:nil)
        let box=try log(page),text=try XCTUnwrap(all(box).compactMap { $0 as? SSHLogView }.first)
        text.textView.setSelectedRange(NSRange(location:0,length:5));ViewEntrance.cancel(in:box)
        page.append("second diagnostic",stage:1,error:false)
        XCTAssertNil(box.layer?.animation(forKey:"harbor-entrance"));XCTAssertEqual(text.textView.selectedRange(),NSRange(location:0,length:5))
        let toggle=try XCTUnwrap(all(page).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier()=="ssh-onboarding-logs" })
        toggle.performClick(nil);XCTAssertTrue(box.isHidden)
        toggle.performClick(nil);XCTAssertFalse(box.isHidden)
        toggle.performClick(nil);XCTAssertTrue(box.isHidden)
        XCTAssertNil(box.layer?.animation(forKey:"harbor-entrance"))
        XCTAssertTrue(text.stringValue.contains("first diagnostic"));XCTAssertTrue(text.stringValue.contains("second diagnostic"))
    }
    func testHiddenReducedAndReattachedFailureKeepTheDisplayState() throws {
        let saved=ViewEntrance.devReduceMotion;defer { ViewEntrance.devReduceMotion=saved }
        let page=page(),window=mount(page,visible:false);defer { page.invalidate();window.close() }
        let box=try log(page);page.failed("retained error",details:nil)
        XCTAssertNil(box.layer?.animation(forKey:"harbor-entrance"))
        ViewEntrance.devReduceMotion=true
        window.contentView=NSView(frame:page.bounds);window.alphaValue=0;window.orderBack(nil);window.contentView=page
        XCTAssertNil(box.layer?.animation(forKey:"harbor-entrance"));XCTAssertEqual(page.phase,.failed)
        ViewEntrance.devReduceMotion=saved
        window.contentView=NSView(frame:page.bounds);window.contentView=page
        if !ViewEntrance.reduceMotion { XCTAssertNotNil(box.layer?.animation(forKey:"harbor-entrance")) }
        page.removeFromSuperview();XCTAssertNil(box.layer?.animation(forKey:"harbor-entrance"))
    }
}
