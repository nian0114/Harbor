import AppKit
import XCTest
@testable import Harbor

final class StatusPulseTests: XCTestCase {
    private final class FixtureSurface: NSView {
        override func draw(_ dirtyRect: NSRect) { NSColor.windowBackgroundColor.setFill(); bounds.fill() }
    }
    private func mount(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 60, y: 100, width: 600, height: 180),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView!.addSubview(view)
        window.orderFrontRegardless()
        window.contentView!.layoutSubtreeIfNeeded()
        CATransaction.flush()
        return window
    }
    private func spin(_ seconds: TimeInterval = 0.04) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        CATransaction.flush()
    }
    private func animation(_ view: NSView) -> CAKeyframeAnimation? {
        view.layer?.animation(forKey: StatusPulseView.animationKey) as? CAKeyframeAnimation
    }
    func testBothPeriodsUseCSSKeyframesAndPresentationActuallyChangesOpacity() throws {
        for period in [1.0, 1.6] {
            let dot = StatusPulseView(period: period, reduceMotion: { false })
            dot.frame = NSRect(x: 30, y: 30, width: 22, height: 22)
            dot.layer?.backgroundColor = NSColor.blue.cgColor
            dot.pulsing = true
            let window = mount(dot); defer { window.close() }
            dot.refreshMotion(); spin()
            let pulse = try XCTUnwrap(animation(dot))
            XCTAssertEqual(pulse.duration, period)
            XCTAssertEqual(pulse.repeatCount, .infinity)
            XCTAssertEqual(pulse.values?.compactMap { ($0 as? NSNumber)?.doubleValue }, [1, 0.45, 1])
            XCTAssertEqual(pulse.keyTimes, [0, 0.5, 1])
            for function in try XCTUnwrap(pulse.timingFunctions) {
                var point: [Float] = [0, 0]
                function.getControlPoint(at: 1, values: &point)
                XCTAssertEqual(point, [0.25, 0.1])
                function.getControlPoint(at: 2, values: &point)
                XCTAssertEqual(point, [0.25, 1])
            }
            var opacities: [Float] = []
            let deadline = Date(timeIntervalSinceNow: period + 0.15)
            while Date() < deadline {
                if let opacity = dot.layer?.presentation()?.opacity { opacities.append(opacity) }
                spin(0.02)
            }
            XCTAssertLessThan(try XCTUnwrap(opacities.min()), 0.50)
            XCTAssertGreaterThan(try XCTUnwrap(opacities.max()), 0.95)
            XCTAssertTrue(opacities.allSatisfy { $0 >= 0.44 && $0 <= 1.01 })
            XCTAssertEqual(dot.layer?.opacity, 1) // The model never gets stranded at the low frame.
            if let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] {
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                let evidence: [String: Any] = ["scope": "isolated production opacity view, actual Core Animation presentation samples; no online service",
                    "period": period, "keyframes": [1, 0.45, 1], "opacities": opacities]
                try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(
                    to: URL(fileURLWithPath: folder).appendingPathComponent("pulse-\(period)-presentation.json"))
            }
            dot.pulsing = true
            XCTAssertEqual(animation(dot)?.beginTime, pulse.beginTime)
            dot.pulsing = false; XCTAssertNil(animation(dot)); XCTAssertEqual(dot.layer?.opacity, 1)
        }
    }
    func testReducedMotionAndHiddenAncestorStopAndResumeWithoutChangingStatus() throws {
        var reduced = false
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        let dot = StatusPulseView(period: 1.6, reduceMotion: { reduced })
        host.addSubview(dot); dot.pulsing = true
        let window = mount(host); defer { window.close() }
        dot.refreshMotion(); XCTAssertNotNil(animation(dot))
        reduced = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        XCTAssertNil(animation(dot)); XCTAssertTrue(dot.pulsing); XCTAssertEqual(dot.layer?.opacity, 1)
        reduced = false
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        XCTAssertNotNil(animation(dot))
        host.isHidden = true; XCTAssertNil(animation(dot))
        host.isHidden = false; XCTAssertNotNil(animation(dot))
        dot.removeFromSuperview(); XCTAssertNil(animation(dot))
        host.addSubview(dot); XCTAssertNotNil(animation(dot))
        window.orderOut(nil); spin(); XCTAssertNil(animation(dot))
        window.orderFrontRegardless(); spin(); XCTAssertNotNil(animation(dot))
        window.close(); XCTAssertNil(animation(dot))
    }
    func testClosingAndReleasingAnAnimatingViewDoesNotLeaveAnObserverOwner() {
        weak var weakDot: StatusPulseView?
        autoreleasepool {
            let dot = StatusPulseView(period: 1, reduceMotion: { false })
            dot.pulsing = true; weakDot = dot
            let window = mount(dot); dot.refreshMotion()
            XCTAssertNotNil(animation(dot))
            window.close(); dot.removeFromSuperview()
        }
        XCTAssertNil(weakDot)
    }
    func testRealStageAdvancementRepeatedLogsFailureAndRemovalGateOneCycle() throws {
        let progress = SSHConnectionProgress(frame: NSRect(x: 0, y: 70, width: 430, height: 22))
        let window = mount(progress); defer { window.close() }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        XCTAssertTrue(progress.nodes.allSatisfy { animation($0) == nil })
        for index in 0..<5 {
            progress.advance(to: index)
            let current = try XCTUnwrap(progress.nodes[index] as? StatusPulseView)
            XCTAssertTrue(current.pulsing); XCTAssertEqual(current.period, 1)
            let firstTime = animation(current)?.beginTime
            spin(); progress.advance(to: index)
            XCTAssertEqual(animation(current)?.beginTime, firstTime)
            XCTAssertEqual(progress.nodes.filter { animation($0) != nil }.count, reduced ? 0 : 1)
            XCTAssertTrue(progress.bars.allSatisfy { ($0.layer?.animationKeys() ?? []).isEmpty })
        }
        progress.stop(); XCTAssertTrue(progress.nodes.allSatisfy { animation($0) == nil })
        progress.advance(to: 0)
        XCTAssertEqual(progress.nodes.filter { animation($0) != nil }.count, reduced ? 0 : 1)
        progress.removeFromSuperview(); XCTAssertTrue(progress.nodes.allSatisfy { animation($0) == nil })
    }
    func testSharedDotsTrackTabUUIDsViewportAndMetadataWithoutBlockingClicks() throws {
        let strip = TabStrip(frame: NSRect(x: 0, y: 60, width: 360, height: 52))
        let pin = TermTab(title: "Vault", view: NSView()); pin.closable = false
        let tabs = (0..<5).map { TermTab(title: "session-\($0)", view: NSView()) }
        tabs[0].shareOn = true; tabs[4].shareOn = true
        strip.tabs = [pin] + tabs
        let window = mount(strip); defer { window.close() }
        strip.layoutSubtreeIfNeeded()
        let first = try XCTUnwrap(strip.sharingDots[tabs[0].id])
        XCTAssertEqual(first.frame.size, NSSize(width: 8, height: 8))
        XCTAssertEqual(first.layer?.shadowRadius, 6); XCTAssertEqual(first.period, 1.6)
        XCTAssertNil(first.hitTest(.zero)); XCTAssertNil(first.superview?.hitTest(.zero))
        let begin = animation(first)?.beginTime
        strip.reloadMetadata(); strip.layoutSubtreeIfNeeded()
        XCTAssertTrue(first === strip.sharingDots[tabs[0].id])
        XCTAssertEqual(animation(first)?.beginTime, begin)
        strip.selected = 5; strip.layoutSubtreeIfNeeded()
        XCTAssertTrue(first.isHidden); XCTAssertNil(animation(first))
        let last = try XCTUnwrap(strip.sharingDots[tabs[4].id])
        XCTAssertFalse(last.isHidden)
        XCTAssertEqual(last.superview?.layer?.masksToBounds, true)
        strip.tabs = [pin] + tabs.reversed(); strip.layoutSubtreeIfNeeded()
        XCTAssertTrue(last === strip.sharingDots[tabs[4].id])
        tabs[4].shareOn = false; strip.reloadMetadata()
        XCTAssertNil(strip.sharingDots[tabs[4].id]); XCTAssertNil(animation(last))
        XCTAssertNil(last.superview)
        strip.tabs = [pin]; XCTAssertTrue(strip.sharingDots.isEmpty)
    }
    func testProductionTabAndStageComponentLayoutsWithExplicitIsolatedCaption() throws {
        let root = FixtureSurface(frame: NSRect(x: 0, y: 0, width: 600, height: 180))
        let caption = NSTextField(labelWithString: "Isolated status components; no live SSH or share service")
        caption.frame = NSRect(x: 18, y: 150, width: 564, height: 20); root.addSubview(caption)
        let strip = TabStrip(frame: NSRect(x: 18, y: 90, width: 564, height: 52))
        let shared = TermTab(title: "Shared component fixture", view: NSView()); shared.shareOn = true
        strip.tabs = [shared, TermTab(title: "Plain fixture", view: NSView())]
        root.addSubview(strip)
        let progress = SSHConnectionProgress(frame: NSRect(x: 60, y: 42, width: 430, height: 22))
        root.addSubview(progress); progress.advance(to: 2)
        let label = NSTextField(labelWithString: "Real five-stage view; stage callback injected only in this test")
        label.frame = NSRect(x: 18, y: 10, width: 564, height: 20); root.addSubview(label)
        let window = mount(root); defer { window.close() }
        func snapshot(_ name: String) throws {
            root.layoutSubtreeIfNeeded(); root.displayIfNeeded()
            guard let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] else { return }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
            root.cacheDisplay(in: root.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
        try snapshot("pulse-components-active-layout")
        shared.shareOn = false; strip.reloadMetadata(); progress.stop()
        try snapshot("pulse-components-stopped-layout")
        XCTAssertTrue(strip.sharingDots.isEmpty)
        XCTAssertTrue(progress.nodes.allSatisfy { animation($0) == nil })
    }
}
