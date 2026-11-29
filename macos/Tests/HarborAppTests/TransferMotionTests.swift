import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class TransferMotionTests: XCTestCase {
    private func mount(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 30, y: 100, width: 600, height: 180),
            styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView!.addSubview(view)
        window.orderFrontRegardless(); window.contentView!.layoutSubtreeIfNeeded()
        CATransaction.flush(); return window
    }
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)); CATransaction.flush()
    }
    private func fill(_ view: TransferProgressView) throws -> CALayer {
        try XCTUnwrap(view.layer?.sublayers?.first { $0.name == "transfer-fill" } ?? view.subviews.first?.layer)
    }
    func testCancellationAtTheSamePercentStopsAnyPendingWidthAnimationImmediately() throws {
        let view = TransferProgressView(frame: NSRect(x: 20, y: 60, width: 300, height: 5))
        let window = mount(view); defer { window.close() }
        view.update(percent: 0, color: "blue"); spin(0.05)
        view.update(percent: 100, color: "blue"); CATransaction.flush()
        let layer = try fill(view)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            XCTAssertFalse((layer.animationKeys() ?? []).isEmpty)
        }
        spin(0.025)
        view.update(percent: 100, color: "cancelled"); CATransaction.flush()
        XCTAssertTrue((layer.animationKeys() ?? []).isEmpty)
        XCTAssertEqual(layer.presentation()?.bounds.width ?? -1, 300, accuracy: 0.5)
        XCTAssertFalse(view.gradientVisible)
    }
    func testResizeDuringAWidthTransitionCannotLeaveAnOldTargetOutsideTheNewTrack() throws {
        let view = TransferProgressView(frame: NSRect(x: 20, y: 60, width: 300, height: 5))
        let window = mount(view); defer { window.close() }
        view.update(percent: 0, color: "blue"); spin(0.04)
        view.update(percent: 100, color: "blue"); CATransaction.flush()
        view.setFrameSize(NSSize(width: 80, height: 5)); view.layoutSubtreeIfNeeded(); CATransaction.flush()
        let layer = try fill(view)
        XCTAssertEqual(view.filledWidth, 80, accuracy: 0.1)
        XCTAssertTrue((layer.animationKeys() ?? []).isEmpty)
        XCTAssertLessThanOrEqual(layer.presentation()?.bounds.width ?? -1, 80.1)
    }
    func testRetargetInterpolatesFromCurrentPresentationWithOneHundredTwentyMillisecondLinearTiming() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let view = TransferProgressView(frame: NSRect(x: 20, y: 60, width: 300, height: 5))
        let window = mount(view); defer { window.close() }
        view.update(percent: 0, color: "blue"); spin(0.05)
        view.update(percent: 50, color: "blue"); CATransaction.flush(); spin(0.025)
        let layer = try fill(view)
        let before = try XCTUnwrap(layer.presentation()).bounds.width
        XCTAssertGreaterThan(before, 0); XCTAssertLessThan(before, 150)
        view.update(percent: 80, color: "blue"); CATransaction.flush()
        let after = try XCTUnwrap(layer.presentation()).bounds.width
        XCTAssertEqual(after, before, accuracy: 20)
        for key in try XCTUnwrap(layer.animationKeys()) {
            let animation = try XCTUnwrap(layer.animation(forKey: key))
            XCTAssertEqual(animation.duration, 0.12, accuracy: 0.0001)
            let timing = try XCTUnwrap(animation.timingFunction)
            var point: [Float] = [0, 0]
            timing.getControlPoint(at: 1, values: &point); XCTAssertEqual(point, [0, 0])
            timing.getControlPoint(at: 2, values: &point); XCTAssertEqual(point, [1, 1])
        }
        var samples: [[String: Double]] = []
        let start = CACurrentMediaTime()
        while CACurrentMediaTime() - start < 0.22 {
            samples.append(["elapsed": CACurrentMediaTime() - start, "width": Double(layer.presentation()?.bounds.width ?? -1)])
            spin(0.008)
        }
        XCTAssertTrue(samples.allSatisfy { $0["width"]! >= 0 && $0["width"]! <= 240.1 })
        XCTAssertEqual(samples.last?["width"] ?? -1, 240, accuracy: 0.1)
        XCTAssertTrue((layer.animationKeys() ?? []).isEmpty)
        if let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let evidence: [String: Any] = ["scope": "isolated production progress view, injected 0/50/80 percentages, actual CA presentation", "duration": 0.12, "samples": samples]
            try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: folder).appendingPathComponent("progress-presentation.json"))
        }
    }
}
