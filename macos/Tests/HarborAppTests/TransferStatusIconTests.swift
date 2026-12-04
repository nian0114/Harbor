import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class TransferStatusIconTests: XCTestCase {
    private final class Surface: NSView {
        override func draw(_ rect: NSRect) { NSColor.windowBackgroundColor.setFill(); bounds.fill() }
    }
    private func mount(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 120, width: 600, height: 180),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView!.addSubview(view)
        window.orderFrontRegardless(); window.contentView!.layoutSubtreeIfNeeded(); CATransaction.flush()
        return window
    }
    private func glyph(_ view: TransferStatusIcon) throws -> CALayer {
        try XCTUnwrap(view.layer?.sublayers?.first { $0.name == "transfer-glyph" })
    }
    private func spin(_ seconds: TimeInterval = 0.03) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)); CATransaction.flush()
    }
    func testActualRotationUsesTheGraphicCenterLinearClockwiseCycleAndDoesNotRestartOnProgress() throws {
        let icon = TransferStatusIcon(reduceMotion: { false }); icon.frame = NSRect(x: 30, y: 50, width: 13, height: 13)
        let window = mount(icon); defer { window.close() }
        let layer = try glyph(icon)
        XCTAssertEqual(layer.anchorPoint, CGPoint(x: 0.5, y: 0.5)); XCTAssertEqual(layer.position, CGPoint(x: 6.5, y: 6.5))
        let animation = try XCTUnwrap(layer.animation(forKey: "transfer-running") as? CABasicAnimation)
        XCTAssertEqual(animation.duration, 1.2); XCTAssertEqual(animation.repeatCount, .infinity)
        XCTAssertEqual((animation.toValue as? NSNumber)?.doubleValue ?? 0, -2 * .pi, accuracy: 0.0001)
        var point: [Float] = [0, 0]
        let timing = try XCTUnwrap(animation.timingFunction)
        timing.getControlPoint(at: 1, values: &point); XCTAssertEqual(point, [0, 0])
        timing.getControlPoint(at: 2, values: &point); XCTAssertEqual(point, [1, 1])
        var samples: [[String: Double]] = [], previous: Double?, angle: Double = 0
        let start = CACurrentMediaTime()
        while CACurrentMediaTime() - start < 1.3 {
            if let presentation = layer.presentation() {
                let current = atan2(presentation.transform.m12, presentation.transform.m11)
                if let previous {
                    var delta = current - previous
                    if delta > .pi { delta -= 2 * .pi }; if delta < -.pi { delta += 2 * .pi }
                    angle += delta
                }
                previous = current
                samples.append(["elapsed": CACurrentMediaTime() - start, "angle": angle,
                                "centerX": presentation.position.x, "centerY": presentation.position.y])
                XCTAssertEqual(presentation.position, CGPoint(x: 6.5, y: 6.5))
            }
            icon.update(state: .run); spin(0.02)
        }
        XCTAssertLessThan(angle, -6.1); XCTAssertGreaterThan(angle, -7.5)
        XCTAssertEqual(layer.transform.m11, 1)
        if let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let evidence: [String: Any] = ["scope": "isolated production icon, actual CA presentation and repeated state refresh", "duration": 1.2, "samples": samples]
            try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: folder).appendingPathComponent("rotation-presentation.json"))
        }
    }
    func testTerminalStatesImmediatelyReplaceTheGraphicAndRemoveItsCycle() throws {
        let icon = TransferStatusIcon(reduceMotion: { false }); icon.frame = NSRect(x: 20, y: 40, width: 13, height: 13)
        let window = mount(icon); defer { window.close() }; let layer = try glyph(icon)
        for (state, skipped, name) in [(XState.done, false, "check"), (.cancel, false, "x"), (.fail, false, "x"), (.done, true, "chevron-r")] {
            icon.update(state: .run); XCTAssertNotNil(layer.animation(forKey: "transfer-running"))
            icon.update(state: state, skipped: skipped)
            XCTAssertEqual(icon.iconName, name); XCTAssertTrue((layer.animationKeys() ?? []).isEmpty, "Remaining animations: \(layer.animationKeys() ?? [])")
            XCTAssertEqual(layer.transform.m11, 1); XCTAssertEqual(layer.transform.m12, 0)
        }
    }
    func testBackingScaleChangesCannotLeaveAnImplicitAnimationOnAFinishedGlyph() throws {
        let icon = TransferStatusIcon(reduceMotion: { false })
        icon.frame = NSRect(x: 20, y: 40, width: 13, height: 13)
        let window = mount(icon); defer { window.close() }
        let layer = try glyph(icon)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.contentsScale = window.backingScaleFactor == 1 ? 2 : 1
        CATransaction.commit(); layer.removeAllAnimations()
        CATransaction.begin(); CATransaction.setDisableActions(false); CATransaction.setAnimationDuration(1)
        icon.viewDidChangeBackingProperties()
        icon.update(state: .done)
        CATransaction.commit(); CATransaction.flush()
        XCTAssertEqual(layer.contentsScale, window.backingScaleFactor)
        XCTAssertEqual(icon.iconName, "check")
        XCTAssertTrue((layer.animationKeys() ?? []).isEmpty, "Remaining animations: \(layer.animationKeys() ?? [])")
    }
    func testReducedMotionKeepsTheCycleButHiddenAndClosedWindowsDetachAndReleaseIt() throws {
        weak var lifetime: TransferStatusIcon?
        autoreleasepool {
            var reduced = false
            let parent = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            let icon = TransferStatusIcon(reduceMotion: { reduced }); icon.frame = NSRect(x: 10, y: 10, width: 13, height: 13)
            parent.addSubview(icon); lifetime = icon
            let window = mount(parent); let layer = icon.layer!.sublayers!.first!
            XCTAssertNotNil(layer.animation(forKey: "transfer-running"))
            let cycle = layer.animation(forKey: "transfer-running")
            reduced = true
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            XCTAssertEqual(layer.animation(forKey: "transfer-running")?.beginTime, cycle?.beginTime)
            reduced = false
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            XCTAssertNotNil(layer.animation(forKey: "transfer-running"))
            parent.isHidden = true; XCTAssertNil(layer.animation(forKey: "transfer-running"))
            parent.isHidden = false; XCTAssertNotNil(layer.animation(forKey: "transfer-running"))
            window.orderOut(nil); spin(); XCTAssertNil(layer.animation(forKey: "transfer-running"))
            window.orderFrontRegardless(); spin(); XCTAssertNotNil(layer.animation(forKey: "transfer-running"))
            window.close(); XCTAssertNil(layer.animation(forKey: "transfer-running"))
            icon.removeFromSuperview(); XCTAssertNil(layer.animation(forKey: "transfer-running"))
        }
        XCTAssertNil(lifetime)
    }
    func testRealCopyByteCountsAndCancellationDriveTheProductionComponentsWithoutInventedTicks() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("harbor-motion-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.bin"), target = directory.appendingPathComponent("target.bin")
        let bytes = Data(repeating: 0x73, count: 8 * 1024 * 1024); try bytes.write(to: source)
        let surface = Surface(frame: NSRect(x: 0, y: 0, width: 600, height: 180))
        let caption = NSTextField(labelWithString: "Isolated production components; actual disposable LocalCopy bytes")
        caption.frame = NSRect(x: 16, y: 142, width: 568, height: 20); surface.addSubview(caption)
        let icon = TransferStatusIcon(); icon.frame = NSRect(x: 20, y: 72, width: 13, height: 13); surface.addSubview(icon)
        let progress = TransferProgressView(frame: NSRect(x: 48, y: 76, width: 300, height: 5)); surface.addSubview(progress)
        let stats = NSTextField(labelWithString: ""); stats.frame = NSRect(x: 48, y: 40, width: 500, height: 20); surface.addSubview(stats)
        let window = mount(surface); defer { window.close() }
        func snapshot(_ name: String) throws {
            guard let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] else { return }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            surface.layoutSubtreeIfNeeded(); icon.layer?.sublayers?.forEach { $0.displayIfNeeded() }
            let bitmap = try XCTUnwrap(surface.bitmapImageRepForCachingDisplay(in: surface.bounds))
            surface.cacheDisplay(in: surface.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
        for cancelled in [false, true] {
            if cancelled { try Data("KEEP EXISTING TARGET".utf8).write(to: target) }
            let op = LocalCopy(src: source.path, dst: target.path, policy: Int32(HB_SFTP_OVERWRITE.rawValue))
            let release = DispatchSemaphore(value: 0), halfway = expectation(description: "actual half byte count"), finished = expectation(description: "actual worker finished")
            defer { release.signal() }
            op.onProgress = { done, total in
                DispatchQueue.main.async {
                    progress.update(percent: Double(done) / Double(total) * 100, color: "blue")
                    stats.stringValue = "\(done) / \(total) bytes"
                    if done == total / 2 { halfway.fulfill() }
                }
                if done == total / 2 { _ = release.wait(timeout: .now() + 5) }
            }
            icon.update(state: .run); progress.update(percent: 0, color: "blue")
            op.run {
                op.onProgress = nil
                progress.update(percent: Double(op.done) / Double(op.total) * 100, color: op.cancelled ? "cancelled" : "green")
                icon.update(state: op.cancelled ? .cancel : .done)
                finished.fulfill()
            }
            wait(for: [halfway], timeout: 4); spin(0.16)
            XCTAssertEqual(progress.fraction, 0.5); XCTAssertEqual(progress.filledWidth, 150, accuracy: 0.1)
            if !cancelled { try snapshot("transfer-real-half") }
            if cancelled { XCTAssertTrue(op.cancel()) }
            release.signal(); wait(for: [finished], timeout: 4)
            XCTAssertNil(op.err); XCTAssertFalse(progress.gradientVisible)
            XCTAssertNil(try glyph(icon).animation(forKey: "transfer-running"))
            XCTAssertEqual(try Data(contentsOf: target), cancelled ? Data("KEEP EXISTING TARGET".utf8) : bytes)
            XCTAssertEqual(progress.fraction, cancelled ? 0.5 : 1)
            XCTAssertEqual(icon.iconName, cancelled ? "x" : "check")
            XCTAssertTrue((try FileManager.default.contentsOfDirectory(atPath: directory.path)).allSatisfy { !$0.hasPrefix(".harbor-transfer-") })
            try snapshot(cancelled ? "transfer-real-cancelled" : "transfer-real-completed")
        }
    }
}
