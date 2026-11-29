import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SwitchMotionTests: XCTestCase {
    private final class Surface: NSView {
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
        required init?(coder: NSCoder) { nil }
        override func draw(_ rect: NSRect) { NSColor.white.setFill(); bounds.fill() }
    }
    private final class Receiver: NSObject {
        var count = 0
        @objc func changed(_ sender: Any?) { count += 1 }
    }
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)); CATransaction.flush()
    }
    private func rgb(_ color: CGColor?) -> [Double] {
        guard let color, let value = NSColor(cgColor: color)?.usingColorSpace(.sRGB) else { return [] }
        return [Double(value.redComponent), Double(value.greenComponent), Double(value.blueComponent)]
    }
    private func layers(_ control: NSView) throws -> (CALayer, CALayer) {
        let all = try XCTUnwrap(control.layer?.sublayers)
        XCTAssertEqual(all.count, 2)
        return (all[0], all[1])
    }
    private func mount(_ control: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 100, width: 520, height: 180), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if control is NSControl { control.frame.origin = NSPoint(x: 30, y: 60) }
        window.contentView!.addSubview(control); window.orderFrontRegardless()
        window.contentView!.layoutSubtreeIfNeeded(); CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
        return window
    }
    func testTrackAndKnobUseTheSameExplicitOneHundredEightyMillisecondCSSCurve() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let control = VSwitch(frame: .zero); let window = mount(control); defer { window.close() }
        control.isOn = true
        let (track, knob) = try layers(control)
        for (layer, key) in [(track, "switch-color"), (knob, "switch-position")] {
            let animation = try XCTUnwrap(layer.animation(forKey: key))
            XCTAssertEqual(animation.duration, 0.18)
            let timing = try XCTUnwrap(animation.timingFunction)
            var point: [Float] = [0, 0]
            timing.getControlPoint(at: 1, values: &point); XCTAssertEqual(point, [0.25, 0.1])
            timing.getControlPoint(at: 2, values: &point); XCTAssertEqual(point, [0.25, 1])
        }
    }
    func testUnattachedInitializationNeverAddsAnimationsForPersistedOnState() throws {
        let control = VSwitch(frame: .zero)
        control.isOn = true
        let (track, knob) = try layers(control)
        XCTAssertTrue((track.animationKeys() ?? []).isEmpty)
        XCTAssertTrue((knob.animationKeys() ?? []).isEmpty)
        XCTAssertEqual(knob.frame, NSRect(x: 18, y: 2, width: 18, height: 18))
    }
    func testBothControlsActuallyAnimateColorAndPositionWithPresentationImages() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let previous = Theme.mode; defer { Theme.mode = previous; Theme.reapply() }
        Theme.mode = .light; Theme.reapply()
        let surface = Surface(frame: NSRect(x: 0, y: 0, width: 520, height: 180))
        let caption = NSTextField(labelWithString: "Isolated production switches; actual CA presentation rendering")
        caption.frame = NSRect(x: 12, y: 145, width: 496, height: 20); surface.addSubview(caption)
        let blue = VSwitch(frame: NSRect(x: 35, y: 80, width: 38, height: 22)); blue.green = false
        let green = VSwitch(frame: NSRect(x: 185, y: 80, width: 38, height: 22))
        let helper = GSwitch(frame: NSRect(x: 335, y: 80, width: 38, height: 22))
        for (control, title) in [(blue as NSView, "VSwitch blue"), (green as NSView, "VSwitch green"), (helper as NSView, "GSwitch helper")] {
            surface.addSubview(control)
            let label = NSTextField(labelWithString: title)
            label.frame = NSRect(x: control.frame.minX, y: 45, width: 145, height: 20); surface.addSubview(label)
        }
        let window = mount(surface); defer { window.close() }; spin(0.04)
        func snapshot(_ name: String) throws {
            guard let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] else { return }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1040, pixelsHigh: 360, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = NSSize(width: 520, height: 180)
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            let presentation = try XCTUnwrap(surface.layer?.presentation())
            presentation.render(in: context.cgContext)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
        try snapshot("switch-off")
        let start = CACurrentMediaTime()
        blue.isOn = true; green.isOn = true; helper.isOn = true; CATransaction.flush()
        var samples: [[String: Any]] = [], capturedMid = false
        let controls = [blue as NSView, green, helper]
        while CACurrentMediaTime() - start < 0.30 {
            var values: [[String: Any]] = []
            for control in controls {
                let (track, knob) = try layers(control)
                let left = knob.presentation()?.frame.minX ?? -1
                let color = rgb(track.presentation()?.backgroundColor)
                values.append(["left": Double(left), "rgb": color])
                XCTAssertEqual(knob.bounds.size, NSSize(width: 18, height: 18))
                XCTAssertGreaterThanOrEqual(left, 1.99); XCTAssertLessThanOrEqual(left, 18.01)
            }
            samples.append(["elapsed": CACurrentMediaTime() - start, "controls": values])
            if !capturedMid, let left = values[0]["left"] as? Double, left > 4 && left < 15 {
                for value in values {
                    let color = try XCTUnwrap(value["rgb"] as? [Double])
                    XCTAssertFalse(color.isEmpty)
                    XCTAssertNotEqual(color, rgb(Theme.RGBA(0xcfd6de).color.cgColor))
                }
                try snapshot("switch-mid"); capturedMid = true
            }
            spin(0.008)
        }
        XCTAssertTrue(capturedMid); try snapshot("switch-on")
        for control in controls {
            let (track, knob) = try layers(control)
            XCTAssertTrue((track.animationKeys() ?? []).isEmpty); XCTAssertTrue((knob.animationKeys() ?? []).isEmpty)
            XCTAssertEqual(knob.frame.minX, 18)
        }
        blue.isOn = false; green.isOn = false; helper.isOn = false; spin(0.24)
        try snapshot("switch-returned-off")
        if let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] {
            let evidence: [String: Any] = ["scope": "isolated production VSwitch blue/green and GSwitch; actual CA presentation, no account/forward service", "duration": 0.18, "samples": samples]
            try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: folder).appendingPathComponent("switch-presentation.json"))
        }
    }
    func testRapidReversalStartsAtCurrentPresentationAndRollbackDoesNotResubmitAction() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let control = VSwitch(frame: .zero), receiver = Receiver()
        control.target = receiver; control.action = #selector(Receiver.changed(_:))
        let window = mount(control); defer { window.close() }
        control.isOn = true; CATransaction.flush(); spin(0.045)
        let (track, knob) = try layers(control)
        let x = try XCTUnwrap(knob.presentation()).position.x
        let color = try XCTUnwrap(track.presentation()?.backgroundColor)
        control.setOn(false)
        let movement = try XCTUnwrap(knob.animation(forKey: "switch-position") as? CABasicAnimation)
        let background = try XCTUnwrap(track.animation(forKey: "switch-color") as? CABasicAnimation)
        XCTAssertEqual((movement.fromValue as? NSNumber)?.doubleValue ?? -1, Double(x), accuracy: 0.1)
        XCTAssertEqual(rgb(background.fromValue as! CGColor), rgb(color))
        XCTAssertEqual(receiver.count, 1)
        spin(0.24); XCTAssertEqual(knob.frame.minX, 2)
        XCTAssertTrue((track.animationKeys() ?? []).isEmpty); XCTAssertTrue((knob.animationKeys() ?? []).isEmpty)
    }
    func testReducedMotionAndDetachedClosedViewsSnapWithoutRetainingTheDriver() throws {
        weak var lifetime: SwitchMotion?
        autoreleasepool {
            var reduced = false
            let view = NSView(frame: NSRect(x: 20, y: 30, width: 38, height: 22)); view.wantsLayer = true
            let driver = SwitchMotion(in: view, reduceMotion: { reduced }); lifetime = driver
            let window = mount(view); driver.windowChanged()
            driver.update(on: true, green: true, animated: true)
            XCTAssertNotNil(view.layer?.sublayers?.first?.animation(forKey: "switch-color"))
            reduced = true
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            XCTAssertTrue(view.layer!.sublayers!.allSatisfy { ($0.animationKeys() ?? []).isEmpty })
            XCTAssertEqual(view.layer!.sublayers![1].frame.minX, 18)
            window.close(); view.removeFromSuperview()
        }
        XCTAssertNil(lifetime)
        let control = VSwitch(frame: .zero); let window = mount(control); defer { window.close() }
        control.isOn = true; window.orderOut(nil); spin(0.02)
        var pair = try layers(control)
        XCTAssertTrue((pair.0.animationKeys() ?? []).isEmpty); XCTAssertTrue((pair.1.animationKeys() ?? []).isEmpty)
        window.orderFrontRegardless(); control.isOn = false; control.removeFromSuperview()
        pair = try layers(control); XCTAssertTrue((pair.0.animationKeys() ?? []).isEmpty); XCTAssertTrue((pair.1.animationKeys() ?? []).isEmpty)
    }
    func testGSwitchProgrammaticStateAndThemeRefreshDoNotInvokeBusinessCallbackOrAnimateInitialization() throws {
        let previous = Theme.mode; defer { Theme.mode = previous; Theme.reapply() }
        let control = GSwitch(frame: NSRect(x: 0, y: 0, width: 38, height: 22))
        var changes: [Bool] = []; control.onChange = { changes.append($0) }
        control.isOn = true
        let window = mount(control); defer { window.close() }
        var pair = try layers(control)
        XCTAssertTrue(changes.isEmpty); XCTAssertTrue((pair.0.animationKeys() ?? []).isEmpty)
        Theme.mode = .dark; Theme.reapply()
        XCTAssertEqual(rgb(pair.0.backgroundColor), rgb(Theme.green.color.cgColor))
        XCTAssertTrue((pair.0.animationKeys() ?? []).isEmpty); XCTAssertTrue((pair.1.animationKeys() ?? []).isEmpty)
        control.isOn = false; Theme.reapply(); pair = try layers(control)
        XCTAssertEqual(rgb(pair.0.backgroundColor), rgb(Theme.RGBA(0xcfd6de).color.cgColor))
        XCTAssertTrue(changes.isEmpty)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        control.mouseDown(with: event); XCTAssertEqual(changes, [true])
    }
}
