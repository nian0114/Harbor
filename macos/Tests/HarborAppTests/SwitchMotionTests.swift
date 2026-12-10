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
    private func layers(_ control: NSView) throws -> (CAGradientLayer, CAGradientLayer) {
        let all = try XCTUnwrap(control.layer?.sublayers)
        XCTAssertEqual(all.count, 2)
        return (try XCTUnwrap(all[0] as? CAGradientLayer), try XCTUnwrap(all[1] as? CAGradientLayer))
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
    func testSkinShadowsStayNeutralAndFocusOwnsTheTrackBorder() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 160, height: 80)); root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.white.cgColor
        let owner = NSView(frame: NSRect(x: 56, y: 29, width: 38, height: 22)); owner.wantsLayer = true; root.addSubview(owner)
        let motion = SwitchMotion(in: owner, reduceMotion: { true })
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = root; window.orderFrontRegardless()
        defer { window.close() }
        let (track, knob) = try layers(owner), contact = try XCTUnwrap(knob.sublayers?.first)
        let inset = try XCTUnwrap(track.sublayers?.first as? CAGradientLayer)
        func expect(_ color: CGColor?, _ expected: [Double], file: StaticString = #filePath, line: UInt = #line) {
            let actual = rgb(color) + [Double(color?.alpha ?? -1)]
            XCTAssertEqual(actual.count, 4, file: file, line: line)
            for (a,b) in zip(actual,expected) { XCTAssertEqual(a,b,accuracy:0.000001,file:file,line:line) }
        }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for on in [false, true] {
                for focused in [false, true] {
                    motion.update(on:on,focused:focused,animated:false)
                    expect(knob.shadowColor,[0,0,0,0.24]); expect(contact.shadowColor,[0,0,0,0.12])
                    let border = skin.color("accent-border")
                    expect(track.borderColor,focused ? [Double(border.r),Double(border.g),Double(border.b),Double(border.a)] : [0,0,0,on ? 0.12 : 0.06])
                    if !focused { expect((inset.colors as? [CGColor])?.first,on ? [1,1,1,0.24] : [0,0,0,0.14]) }
                }
            }
        }
        // Outside the track, a black thumb shadow on white must remain gray.
        motion.update(on:false,animated:false)
        let bitmap = try XCTUnwrap(UICaptureBitmap(width:160,height:80)); bitmap.paint(root,in:root.bounds)
        let image = try XCTUnwrap(NSBitmapImageRep(data:try XCTUnwrap(bitmap.png)))
        var pixel = [Int](repeating:0,count:4); image.getPixel(&pixel,atX:62,y:50)
        XCTAssertLessThan(pixel[0],255); XCTAssertEqual(pixel[0],pixel[1]); XCTAssertEqual(pixel[1],pixel[2])
    }
    func testTrackAndThumbUseIndependentPrototypeDurationsAndCurves() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let control = VSwitch(frame:.zero); let window = mount(control); defer { window.close() }
        control.isOn = true
        let (track,knob) = try layers(control)
        for (layer,key,duration,points) in [
            (track,"switch-color",0.22,[Float(0.25),0.1,0.25,1]),
            (knob,"switch-position",0.24,[Float(0.34),1.32,0.64,1]),
            (knob,"switch-width",0.16,[Float(0.25),0.1,0.25,1])
        ] {
            let animation = try XCTUnwrap(layer.animation(forKey:key))
            XCTAssertEqual(animation.duration,duration)
            let timing = try XCTUnwrap(animation.timingFunction)
            var point:[Float] = [0,0]
            timing.getControlPoint(at:1,values:&point); XCTAssertEqual(point,Array(points[0..<2]))
            timing.getControlPoint(at:2,values:&point); XCTAssertEqual(point,Array(points[2..<4]))
        }
    }
    func testUnattachedInitializationNeverAddsAnimationsForPersistedOnState() throws {
        let control = VSwitch(frame: .zero)
        control.isOn = true
        let (track, knob) = try layers(control)
        XCTAssertTrue((track.animationKeys() ?? []).isEmpty)
        XCTAssertTrue((knob.animationKeys() ?? []).isEmpty)
        XCTAssertEqual(knob.frame, NSRect(x: 20, y: 3, width: 16, height: 16))
    }
    func testGradientGeometryHoverFocusAndDisabledStates() throws {
        let control = VSwitch(frame:.zero); let window = mount(control); defer { window.close() }
        let (track,knob) = try layers(control)
        XCTAssertEqual(track.frame,NSRect(x:0,y:1,width:38,height:20))
        XCTAssertEqual(knob.frame,NSRect(x:2,y:3,width:16,height:16))
        func expect(_ values:[UInt32]) {
            XCTAssertEqual((track.colors as? [CGColor])?.map { rgb($0) },values.map { rgb(Theme.RGBA($0).color.cgColor) })
        }
        expect([0xcdd5e0,0xdbe2eb])
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        control.mouseEntered(with:event); expect([0xc0cad8,0xcfd8e4])
        control.setOn(true); expect([0x4b94ff,0x1f68e0])
        control.mouseExited(with:event); expect([0x3c8aff,0x2470eb])
        XCTAssertTrue(window.makeFirstResponder(control))
        let halo = try XCTUnwrap(track.sublayers?.last as? CAShapeLayer)
        XCTAssertTrue(halo.isHidden, "Programmatic focus must not imitate keyboard navigation")
        let tab = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,characters:"\t",charactersIgnoringModifiers:"\t",isARepeat:false,keyCode:48))
        KeyboardFocusVisibility.observe(tab,in:window)
        XCTAssertFalse(halo.isHidden); XCTAssertEqual(halo.lineWidth,3)
        window.makeFirstResponder(nil); XCTAssertTrue(halo.isHidden)
        control.isEnabled = false; XCTAssertEqual(track.opacity,0.5); XCTAssertEqual(knob.opacity,0.5)
        XCTAssertFalse(control.accessibilityPerformPress()); XCTAssertTrue(control.isOn)
    }
    func testPressStretchesTowardTheCenterAndOnlyReleaseInsideCommits() throws {
        let control = VSwitch(frame:.zero), receiver = Receiver()
        control.target = receiver; control.action = #selector(Receiver.changed(_:))
        let window = mount(control); defer { window.close() }
        let (_,knob) = try layers(control)
        func event(_ type:NSEvent.EventType,_ inside:Bool = true) throws -> NSEvent {
            let location = control.convert(NSPoint(x:inside ? 19 : 60,y:11),to:nil)
            return try XCTUnwrap(NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
        }
        control.mouseDown(with:try event(.leftMouseDown))
        XCTAssertEqual(knob.frame.minX,2); XCTAssertEqual(knob.bounds.width,20); XCTAssertEqual(receiver.count,0)
        control.mouseUp(with:try event(.leftMouseUp))
        XCTAssertTrue(control.isOn); XCTAssertEqual(knob.frame.minX,20); XCTAssertEqual(knob.bounds.width,16); XCTAssertEqual(receiver.count,1)
        control.mouseDown(with:try event(.leftMouseDown))
        XCTAssertEqual(knob.frame.minX,16); XCTAssertEqual(knob.frame.maxX,36)
        control.mouseDragged(with:try event(.leftMouseDragged,false))
        XCTAssertEqual(knob.bounds.width,16)
        control.mouseUp(with:try event(.leftMouseUp,false))
        XCTAssertTrue(control.isOn); XCTAssertEqual(receiver.count,1)
        control.mouseDown(with:try event(.leftMouseDown)); control.isEnabled = false
        control.mouseUp(with:try event(.leftMouseUp)); XCTAssertEqual(receiver.count,1)
    }
    func testBothControlsActuallyAnimateColorAndPositionWithPresentationImages() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let previous = Theme.mode; defer { Theme.mode = previous; Theme.reapply() }
        Theme.mode = .light; Theme.reapply()
        let surface = Surface(frame: NSRect(x: 0, y: 0, width: 520, height: 180))
        let caption = NSTextField(labelWithString: "Isolated production switches; actual CA presentation rendering")
        caption.frame = NSRect(x: 12, y: 145, width: 496, height: 20); surface.addSubview(caption)
        let blue = VSwitch(frame: NSRect(x: 35, y: 80, width: 38, height: 22))
        let green = VSwitch(frame: NSRect(x: 185, y: 80, width: 38, height: 22))
        let helper = GSwitch(frame: NSRect(x: 335, y: 80, width: 38, height: 22))
        for (control, title) in [(blue as NSView, "VSwitch blue"), (green as NSView, "VSwitch default"), (helper as NSView, "GSwitch helper")] {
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
                let color = rgb((track.presentation()?.colors as? [CGColor])?.first)
                values.append(["left": Double(left), "rgb": color])
                XCTAssertEqual(knob.bounds.size, NSSize(width: 16, height: 16))
                XCTAssertGreaterThanOrEqual(left, 1.0); XCTAssertLessThanOrEqual(left, 22.0)
            }
            samples.append(["elapsed": CACurrentMediaTime() - start, "controls": values])
            if !capturedMid, let left = values[0]["left"] as? Double, left > 4 && left < 15 {
                for value in values {
                    let color = try XCTUnwrap(value["rgb"] as? [Double])
                    XCTAssertFalse(color.isEmpty)
                    XCTAssertNotEqual(color, rgb(Theme.RGBA(0xcdd5e0).color.cgColor))
                }
                try snapshot("switch-mid"); capturedMid = true
            }
            spin(0.008)
        }
        XCTAssertTrue(capturedMid); try snapshot("switch-on")
        for control in controls {
            let (track, knob) = try layers(control)
            XCTAssertTrue((track.animationKeys() ?? []).isEmpty); XCTAssertTrue((knob.animationKeys() ?? []).isEmpty)
            XCTAssertEqual(knob.frame.minX, 20)
        }
        blue.isOn = false; green.isOn = false; helper.isOn = false; spin(0.30)
        try snapshot("switch-returned-off")
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        for control in [blue,green,helper] { control.mouseEntered(with:event) }
        spin(0.30); try snapshot("switch-off-hover")
        for control in [blue,green,helper] { control.setOn(true) }
        spin(0.30); try snapshot("switch-on-hover")
        for control in [blue,green,helper] {
            control.mouseExited(with:event)
            let down = try XCTUnwrap(NSEvent.mouseEvent(with:.leftMouseDown,location:control.convert(NSPoint(x:19,y:11),to:nil),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
            control.mouseDown(with:down)
        }
        spin(0.30); try snapshot("switch-pressed-on")
        let outside = try XCTUnwrap(NSEvent.mouseEvent(with:.leftMouseUp,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:0))
        for control in [blue,green,helper] { control.mouseUp(with:outside) }
        window.makeFirstResponder(blue); spin(0.30); try snapshot("switch-keyboard-focus")
        Theme.mode = .dark; Theme.reapply(); spin(0.05); try snapshot("switch-dark")
        for control in [blue,green,helper] { control.isEnabled = false }
        spin(0.05); try snapshot("switch-disabled")
        if let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] {
            let evidence: [String: Any] = ["scope": "isolated production VSwitch both variants and GSwitch; actual CA presentation, no account/forward service", "duration": 0.24, "samples": samples]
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
        let color = try XCTUnwrap(track.presentation()?.colors as? [CGColor])
        control.setOn(false)
        let movement = try XCTUnwrap(knob.animation(forKey: "switch-position") as? CABasicAnimation)
        let background = try XCTUnwrap(track.animation(forKey: "switch-color") as? CABasicAnimation)
        XCTAssertEqual((movement.fromValue as? NSNumber)?.doubleValue ?? -1, Double(x), accuracy: 0.1)
        XCTAssertEqual((background.fromValue as! [CGColor]).map { rgb($0) }, color.map { rgb($0) })
        XCTAssertEqual(receiver.count, 1)
        spin(0.30); XCTAssertEqual(knob.frame.minX, 2)
        XCTAssertTrue((track.animationKeys() ?? []).isEmpty); XCTAssertTrue((knob.animationKeys() ?? []).isEmpty)
    }
    func testReducedMotionAndDetachedClosedViewsSnapWithoutRetainingTheDriver() throws {
        weak var lifetime: SwitchMotion?
        autoreleasepool {
            var reduced = false
            let view = NSView(frame: NSRect(x: 20, y: 30, width: 38, height: 22)); view.wantsLayer = true
            let driver = SwitchMotion(in: view, reduceMotion: { reduced }); lifetime = driver
            let window = mount(view); driver.windowChanged()
            driver.update(on: true, animated: true)
            XCTAssertNotNil(view.layer?.sublayers?.first?.animation(forKey: "switch-color"))
            reduced = true
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            XCTAssertTrue(view.layer!.sublayers!.allSatisfy { ($0.animationKeys() ?? []).isEmpty })
            XCTAssertEqual(view.layer!.sublayers![1].frame.minX, 20)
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
        XCTAssertEqual(rgb((pair.0.colors as? [CGColor])?.first), rgb(Theme.RGBA(0x3c8aff).color.cgColor))
        XCTAssertTrue((pair.0.animationKeys() ?? []).isEmpty); XCTAssertTrue((pair.1.animationKeys() ?? []).isEmpty)
        control.isOn = false; Theme.reapply(); pair = try layers(control)
        XCTAssertEqual(rgb((pair.0.colors as? [CGColor])?.first), rgb(Theme.RGBA(0xcdd5e0).color.cgColor))
        XCTAssertTrue(changes.isEmpty)
        XCTAssertTrue(control.accessibilityPerformPress()); XCTAssertEqual(changes, [true])
    }
}
