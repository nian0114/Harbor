import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SceneTransitionRoutingTests:AppControllerTestCase {
    private func mount() -> MainWindow {
        let window=MainWindow();window.isReleasedWhenClosed=false
        // Exercise the real visibility-gated route without covering the desktop.
        window.alphaValue=0;window.orderBack(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }
    private func snapshots(_ window:MainWindow) -> [NSView] {
        window.content.subviews.filter { $0 is NSImageView }
    }
    private func requireMotion() throws {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            throw XCTSkip("System Reduce Motion disables scene animation")
        }
    }
    func testNewTabCapturesTheOldVaultOrSftpWithoutTakingInputOrMutatingItsIdentity() throws {
        try requireMotion()
        for index in [0,1] {
            let window=mount();defer { window.close() }
            window.select(index)
            let old=window.tabs[index],id=old.id
            window.newTabPage()
            XCTAssertTrue(window.tabs[window.selTab] is NewTab)
            XCTAssertTrue(window.tabs[index] === old);XCTAssertEqual(old.id,id)
            XCTAssertEqual(window.tabs.count,3)
            let snapshot=try XCTUnwrap(snapshots(window).first)
            XCTAssertEqual(snapshots(window).count,1)
            XCTAssertNil(snapshot.hitTest(NSPoint(x:10,y:10)))
            XCTAssertEqual(snapshot.frame,window.content.bounds)
            let animation=try XCTUnwrap(snapshot.layer?.animation(forKey:"harbor-transition") as? CAAnimationGroup)
            XCTAssertEqual(animation.duration,0.2)
            var point:[Float]=[0,0]
            let timing=try XCTUnwrap(animation.timingFunction)
            timing.getControlPoint(at:1,values:&point);XCTAssertEqual(point,[0.4,0])
            timing.getControlPoint(at:2,values:&point);XCTAssertEqual(point,[1,1])
            let fade=try XCTUnwrap(animation.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath=="opacity" })
            XCTAssertEqual(fade.fromValue as? Int,1);XCTAssertEqual(fade.toValue as? Int,0)
            XCTAssertEqual(snapshot.layer?.opacity,0);XCTAssertFalse(snapshot.isAccessibilityElement())
            let scale=try XCTUnwrap(animation.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath=="transform" })
            XCTAssertEqual((scale.toValue as? NSValue)?.caTransform3DValue.m11 ?? 0,1.012,accuracy:0.000001)
        }
    }
    func testRapidNewTabsKeepOneSnapshotAndOrdinaryTabSelectionClearsIt() throws {
        try requireMotion()
        let window=mount();defer { window.close() }
        window.newTabPage()
        let first=try XCTUnwrap(snapshots(window).first)
        window.newTabPage()
        XCTAssertNil(first.superview);XCTAssertEqual(snapshots(window).count,1)
        window.select(0)
        XCTAssertTrue(snapshots(window).isEmpty)
        XCTAssertTrue(window.tabs[window.selTab] === window.vaultTab)
    }
    func testNewTabHiddenOrReducedMotionHasNoOutgoingSnapshot() throws {
        let saved=ViewEntrance.devReduceMotion
        defer { ViewEntrance.devReduceMotion=saved }
        let hidden=MainWindow();hidden.isReleasedWhenClosed=false;defer { hidden.close() }
        hidden.newTabPage();XCTAssertFalse(hidden.isVisible);XCTAssertTrue(snapshots(hidden).isEmpty)
        let window=mount();defer { window.close() }
        ViewEntrance.devReduceMotion=true
        window.newTabPage()
        XCTAssertTrue(snapshots(window).isEmpty);XCTAssertEqual(window.tabs.count,3)
    }
    func testOutgoingSurfaceUsesContentBaseResizesAndIsRemovedAtItsDeadline() throws {
        try requireMotion()
        let window=mount();defer { window.close() }
        window.newTabPage()
        let snapshot=try XCTUnwrap(snapshots(window).first)
        XCTAssertEqual(snapshot.layer?.hbBg,"content")
        let width=window.content.bounds.width+80,height=window.content.bounds.height+20
        window.content.setFrameSize(NSSize(width:width,height:height))
        XCTAssertEqual(snapshot.frame,window.content.bounds)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.24))
        XCTAssertNil(snapshot.superview);XCTAssertTrue(snapshots(window).isEmpty)
    }
}
