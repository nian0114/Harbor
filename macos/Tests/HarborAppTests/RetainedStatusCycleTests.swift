import AppKit
import XCTest
@testable import Harbor

final class RetainedStatusCycleTests: XCTestCase {
    private final class MotionWindow: NSWindow {
        var shown = false
        override var isVisible: Bool { shown }
    }
    private func fixture(_ body: (MotionWindow, NSView) throws -> Void) rethrows {
        let root = NSView(frame: NSRect(x:0,y:0,width:1400,height:900))
        let window = MotionWindow(contentRect:root.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = root
        defer { window.shown = false; window.close() }
        try body(window,root)
    }
    private func preferenceChanged() {
        NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
    }
    func testSharingPulseKeepsItsClockAcrossPreferenceChangesAndMetadataRefresh() throws {
        try fixture { window,root in
            var reduced = false
            let dot = SharingStatusDot(reduceMotion:{ reduced }); dot.pulsing = true
            dot.frame = NSRect(x:20,y:20,width:8,height:8); root.addSubview(dot)
            window.shown = true; dot.refreshMotion()
            let pulse = try XCTUnwrap(dot.layer?.animation(forKey:StatusPulseView.animationKey) as? CAKeyframeAnimation)
            XCTAssertEqual(pulse.duration,1.6); XCTAssertEqual(pulse.repeatCount,.infinity)
            XCTAssertEqual(pulse.values?.compactMap { ($0 as? NSNumber)?.doubleValue },[1,0.45,1])
            reduced = true; preferenceChanged(); dot.pulsing = true
            XCTAssertEqual(dot.layer?.animation(forKey:StatusPulseView.animationKey)?.beginTime,pulse.beginTime)
            reduced = false; preferenceChanged()
            XCTAssertEqual(dot.layer?.animation(forKey:StatusPulseView.animationKey)?.beginTime,pulse.beginTime)
            dot.pulsing = false; XCTAssertNil(dot.layer?.animation(forKey:StatusPulseView.animationKey))
            XCTAssertEqual(dot.layer?.opacity,1)
        }
    }
    func testSharingStartsInReducedMotionButOrdinaryConnectionPulseRemainsSuppressed() {
        fixture { window,root in
            let shared = SharingStatusDot(reduceMotion:{ true })
            let connection = StatusPulseView(period:1,reduceMotion:{ true })
            for dot in [shared,connection] { dot.pulsing = true;root.addSubview(dot) }
            window.shown = true
            for dot in [shared,connection] { dot.refreshMotion() }
            XCTAssertNotNil(shared.layer?.animation(forKey:StatusPulseView.animationKey))
            XCTAssertNil(connection.layer?.animation(forKey:StatusPulseView.animationKey))
            root.isHidden = true; XCTAssertNil(shared.layer?.animation(forKey:StatusPulseView.animationKey))
            root.isHidden = false; XCTAssertNotNil(shared.layer?.animation(forKey:StatusPulseView.animationKey))
            shared.removeFromSuperview(); XCTAssertNil(shared.layer?.animation(forKey:StatusPulseView.animationKey))
            root.addSubview(shared); XCTAssertNotNil(shared.layer?.animation(forKey:StatusPulseView.animationKey))
            NotificationCenter.default.post(name:NSWindow.willCloseNotification,object:window)
            XCTAssertNil(shared.layer?.animation(forKey:StatusPulseView.animationKey))
        }
    }
    func testRunningTransferKeepsRotationIdentityWhenReducedMotionIsEnabled() throws {
        try fixture { window,root in
            var reduced = false
            let icon = TransferStatusIcon(reduceMotion:{ reduced }); root.addSubview(icon)
            icon.frame = NSRect(x:20,y:20,width:13,height:13);icon.layoutSubtreeIfNeeded()
            window.shown = true; icon.refreshMotion()
            let glyph = try XCTUnwrap(icon.layer?.sublayers?.first { $0.name == "transfer-glyph" })
            let spin = try XCTUnwrap(glyph.animation(forKey:"transfer-running") as? CABasicAnimation)
            XCTAssertEqual(spin.duration,1.2);XCTAssertEqual(spin.repeatCount,.infinity)
            XCTAssertEqual((spin.toValue as? NSNumber)?.doubleValue ?? 0,-2 * .pi,accuracy:0.00001)
            reduced = true; preferenceChanged(); icon.update(state:.run)
            XCTAssertEqual(glyph.animation(forKey:"transfer-running")?.beginTime,spin.beginTime)
            XCTAssertEqual(icon.iconName,"refresh")
            reduced = false; preferenceChanged()
            XCTAssertEqual(glyph.animation(forKey:"transfer-running")?.beginTime,spin.beginTime)
            for state in [XState.done,.fail,.cancel] {
                reduced = true; icon.update(state:.run)
                XCTAssertNotNil(glyph.animation(forKey:"transfer-running"))
                icon.update(state:state); XCTAssertNil(glyph.animation(forKey:"transfer-running"))
                XCTAssertEqual(glyph.transform.m11,1);XCTAssertEqual(glyph.transform.m12,0)
            }
        }
    }
    func testTerminalBlinkTimerContinuesBeforeAndAfterReducedMotionChanges() throws {
        let reduced = ViewEntrance.devReduceMotion
        defer { ViewEntrance.devReduceMotion = reduced }
        let terminal = TerminalView()
        terminal.frame = NSRect(x:0,y:0,width:400,height:200)
        for preference in [true,false] {
            ViewEntrance.devReduceMotion = preference
            let initial = try XCTUnwrap(terminal.appearanceInfo["cursorOn"] as? Bool)
            let deadline = Date(timeIntervalSinceNow:1.4)
            while terminal.appearanceInfo["cursorOn"] as? Bool == initial && Date() < deadline {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02))
            }
            XCTAssertNotEqual(terminal.appearanceInfo["cursorOn"] as? Bool,initial)
        }
    }
    func testExplicitSuppressionCanStillStopAnOptOutTransferConsumer() throws {
        try fixture { window,root in
            let icon = TransferStatusIcon(reducedMotion:.suppress,reduceMotion:{ true });root.addSubview(icon)
            window.shown = true;icon.refreshMotion()
            let glyph = try XCTUnwrap(icon.layer?.sublayers?.first)
            XCTAssertNil(glyph.animation(forKey:"transfer-running"))
            XCTAssertEqual(icon.iconName,"refresh")
        }
    }
    func testRunningTransferStartsUnderReducedMotionAndStillCleansUpWhenHiddenDetachedOrClosed() throws {
        try fixture { window,root in
            let icon = TransferStatusIcon(reduceMotion:{ true });root.addSubview(icon)
            let glyph = try XCTUnwrap(icon.layer?.sublayers?.first)
            window.shown = true;icon.refreshMotion()
            XCTAssertNotNil(glyph.animation(forKey:"transfer-running"))
            root.isHidden = true;XCTAssertNil(glyph.animation(forKey:"transfer-running"))
            root.isHidden = false;XCTAssertNotNil(glyph.animation(forKey:"transfer-running"))
            icon.removeFromSuperview();XCTAssertNil(glyph.animation(forKey:"transfer-running"))
            root.addSubview(icon);XCTAssertNotNil(glyph.animation(forKey:"transfer-running"))
            NotificationCenter.default.post(name:NSWindow.willCloseNotification,object:window)
            XCTAssertNil(glyph.animation(forKey:"transfer-running"))
        }
    }
}
