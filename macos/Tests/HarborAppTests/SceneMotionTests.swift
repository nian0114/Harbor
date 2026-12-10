import AppKit
import QuartzCore
import XCTest
@testable import Harbor

final class SceneMotionTests:XCTestCase {
    private func spin(_ delay:Double = 0.02) { RunLoop.main.run(until:Date(timeIntervalSinceNow:delay)); CATransaction.flush() }
    func testSectionEntrancesAndSharedTabMotionKeepFinalLayoutAndDoNotReplayOnSameSection() throws {
        let reduced = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = reduced }
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1200,height:800),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let vault = VaultTab(); window.contentView = vault.view; window.orderFrontRegardless(); spin()
        ViewEntrance.show(vault.view,duration:0.22,offset:4,key:"harbor-tab-scene")
        let group = try XCTUnwrap(vault.view.layer?.animation(forKey:"harbor-tab-scene") as? CAAnimationGroup)
        XCTAssertEqual(group.duration,0.22)
        let frame = vault.view.frame
        vault.showSection(5)
        let page = try XCTUnwrap(vault.sectionArea.subviews.last)
        let section = try XCTUnwrap(page.layer?.animation(forKey:"harbor-section-scene") as? CAAnimationGroup)
        XCTAssertEqual(section.duration,0.15)
        let opacity = try XCTUnwrap(section.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == "opacity" })
        XCTAssertEqual((opacity.fromValue as? NSNumber)?.doubleValue ?? -1,0.4,accuracy:0.0001)
        let token = UUID().uuidString
        section.setValue(token,forKey:"fixture-transition")
        page.layer?.add(section,forKey:"harbor-section-scene")
        vault.showSection(5)
        XCTAssertEqual(page.layer?.animation(forKey:"harbor-section-scene")?.value(forKey:"fixture-transition") as? String,token, "Revisiting the current section must retain its existing transition")
        XCTAssertEqual(vault.view.frame,frame)
        window.close(); XCTAssertNil(vault.view.layer?.animation(forKey:"harbor-tab-scene"))
    }
    func testOutgoingSnapshotsAreNoninteractiveBoundedAndClearedImmediatelyForReducedMotion() throws {
        let saved = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = saved }
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:600,height:400),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }; window.orderFrontRegardless()
        let host = try XCTUnwrap(window.contentView), source = NSView(frame:NSRect(x:0,y:0,width:600,height:400))
        host.addSubview(source); source.wantsLayer = true
        let snapshot = try XCTUnwrap(ViewEntrance.snapshot(of:source,in:host))
        XCTAssertNil(snapshot.hitTest(NSPoint(x:10,y:10)))
        ViewEntrance.fadePrevious(snapshot,in:host)
        let group = try XCTUnwrap(snapshot.layer?.animation(forKey:"harbor-transition") as? CAAnimationGroup)
        XCTAssertEqual(group.duration,0.2)
        let scale = try XCTUnwrap(group.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == "transform" })
        XCTAssertEqual((scale.toValue as? NSValue)?.caTransform3DValue.m11 ?? 0,1.012,accuracy:0.0001)
        let second = try XCTUnwrap(ViewEntrance.snapshot(of:source,in:host)); ViewEntrance.fadePrevious(second,in:host)
        XCTAssertNil(snapshot.superview); XCTAssertEqual(host.subviews.count,2)
        ViewEntrance.devReduceMotion = true; XCTAssertNil(second.superview)
        spin(0.25); XCTAssertEqual(host.subviews.count,1)
    }
    func testPopupScaleOriginDoesNotMutateTheViewAnchorOrHitRectangle() throws {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:400,height:300),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }; window.orderFrontRegardless()
        let view = NSView(frame:NSRect(x:80,y:20,width:280,height:180)); view.wantsLayer = true
        window.contentView!.addSubview(view)
        let frame = view.frame, anchor = try XCTUnwrap(view.layer).anchorPoint
        ViewEntrance.show(view,duration:0.18,offset:-5,scale:0.97,origin:CGPoint(x:1,y:1))
        XCTAssertEqual(view.frame,frame); XCTAssertEqual(view.layer?.anchorPoint,anchor)
        XCTAssertEqual(view.layer?.opacity,1)
        ViewEntrance.cancel(in:view); XCTAssertNil(view.layer?.animation(forKey:"harbor-entrance"))
        ViewEntrance.show(view,duration:0.24,delay:0.05)
        let delayed = try XCTUnwrap(view.layer?.animation(forKey:"harbor-entrance") as? CAAnimationGroup)
        XCTAssertEqual(delayed.duration,0.29)
        XCTAssertEqual(delayed.animations?.first?.beginTime,0.05)
        XCTAssertEqual(delayed.animations?.first?.duration,0.24)
    }
}
