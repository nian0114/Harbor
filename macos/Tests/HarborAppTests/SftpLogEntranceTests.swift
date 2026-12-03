import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SftpLogEntranceTests:XCTestCase {
    private func descendants(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(descendants) }
    private func mount() throws -> (SftpView,SftpConnectionPage,NSWindow) {
        let view=SftpView(notifications:NotifyCenter(system:NoopSystemNotifier()))
        let page=try XCTUnwrap(descendants(view).compactMap { $0 as? SftpConnectionPage }.first)
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.alphaValue=0;window.contentView=view;window.orderBack(nil)
        view.layoutSubtreeIfNeeded();view.panes[0].setState(.conn);view.layoutSubtreeIfNeeded()
        return (view,page,window)
    }
    private func entrance(_ page:SftpConnectionPage) throws -> CAAnimationGroup {
        try XCTUnwrap(page.logCard.layer?.animation(forKey:"harbor-entrance") as? CAAnimationGroup)
    }
    func testEnteringVisibleConnectionUsesLogRiseWithoutStartingATransport() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("System Reduce Motion disables entry") }
        let (view,page,window)=try mount();defer { view.teardown();window.close() }
        let group=try entrance(page)
        XCTAssertEqual(group.duration,0.32);XCTAssertEqual(group.beginTime,0)
        let opacity=try XCTUnwrap(group.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath=="opacity" })
        XCTAssertEqual(opacity.fromValue as? Int,0);XCTAssertEqual(opacity.toValue as? Int,1)
        let movement=try XCTUnwrap(group.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath=="transform" })
        XCTAssertEqual((movement.fromValue as? NSValue)?.caTransform3DValue.m42,-8)
        var cp:[Float]=[0,0];group.timingFunction?.getControlPoint(at:1,values:&cp);XCTAssertEqual(cp,[0.25,0.1]);group.timingFunction?.getControlPoint(at:2,values:&cp);XCTAssertEqual(cp,[0.25,1])
        XCTAssertEqual(page.logCard.layer?.opacity,1);XCTAssertNil(view.panes[0].ctl);XCTAssertNil(view.panes[0].sess)
    }
    func testAppendingAndRevealingReplayLogRiseWhileHiddenUpdatesStayUnanimated() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("System Reduce Motion disables entry") }
        let (view,page,window)=try mount();defer { view.teardown();window.close() }
        ViewEntrance.cancel(in:page)
        page.append("resolve",error:false)
        XCTAssertEqual(try entrance(page).duration,0.32)
        let identity=ObjectIdentifier(page.logCard)
        page.setLogsHidden(true);XCTAssertNil(page.logCard.layer?.animation(forKey:"harbor-entrance"))
        page.append("TCP",error:false);XCTAssertNil(page.logCard.layer?.animation(forKey:"harbor-entrance"))
        page.setLogsHidden(false)
        XCTAssertEqual(try entrance(page).duration,0.32)
        XCTAssertEqual(ObjectIdentifier(page.logCard),identity);XCTAssertEqual(page.lines,["resolve","TCP"])
        XCTAssertNil(view.panes[0].ctl);XCTAssertNil(view.panes[0].sess)
    }
    func testHideDetachAndReducedMotionClearTheLogEntryWithoutLosingRows() throws {
        let saved=ViewEntrance.devReduceMotion;defer { ViewEntrance.devReduceMotion=saved }
        let (view,page,window)=try mount();defer { view.teardown();window.close() }
        page.append("retained diagnostic",error:false)
        view.panes[0].setState(.select)
        XCTAssertNil(page.logCard.layer?.animation(forKey:"harbor-entrance"))
        ViewEntrance.devReduceMotion=true;view.panes[0].setState(.conn)
        XCTAssertNil(page.logCard.layer?.animation(forKey:"harbor-entrance"))
        page.append("reduced diagnostic",error:true)
        XCTAssertNil(page.logCard.layer?.animation(forKey:"harbor-entrance"))
        XCTAssertEqual(page.lines.count,2)
        ViewEntrance.devReduceMotion=saved
        page.append("before detach",error:false)
        if !ViewEntrance.reduceMotion { XCTAssertNotNil(page.logCard.layer?.animation(forKey:"harbor-entrance")) }
        page.removeFromSuperview()
        XCTAssertNil(page.logCard.layer?.animation(forKey:"harbor-entrance"))
    }
    func testReturningToThePendingConnectionReplaysWithoutStartingATransport() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("System Reduce Motion disables entry") }
        let (view,page,window)=try mount();defer { view.teardown();window.close() }
        page.append("retained through navigation",error:false)
        window.contentView=NSView(frame:view.bounds)
        XCTAssertNil(page.logCard.layer?.animation(forKey:"harbor-entrance"))
        window.contentView=view
        XCTAssertEqual(try entrance(page).duration,0.32)
        XCTAssertEqual(view.panes[0].state,.conn);XCTAssertEqual(page.lines,["retained through navigation"])
        XCTAssertNil(view.panes[0].ctl);XCTAssertNil(view.panes[0].sess)
    }
}
