import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ToastMotionTests: XCTestCase {
    private final class Surface: NSView {
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
        required init?(coder: NSCoder) { nil }
        override func draw(_ rect: NSRect) { Theme.RGBA(0xedf1f4).color.setFill(); bounds.fill() }
    }
    private func mount() -> (NSWindow, NSView) {
        let window = NSWindow(contentRect: NSRect(x: 30, y: 80, width: 600, height: 340), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let source = Surface(frame: window.contentView!.bounds)
        window.contentView!.wantsLayer = true; window.contentView!.addSubview(source)
        window.orderFrontRegardless(); return (window, source)
    }
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)); CATransaction.flush()
    }
    func testReentrantExpiryDismissalDoesNotRestartAnimationsOnARemovedCard() {
        let (window, source) = mount(); defer { window.close() }
        var now: TimeInterval = 100
        var card: SftpToast!
        card = SftpToast(text: "Isolated reentrant expiry", onDismiss: { card.dismiss() }, clock: { now })
        OperationFeedback.show(card, from: source)
        now = 106; card.tick()
        XCTAssertEqual(card.phase, .removed); XCTAssertNil(card.superview)
        XCTAssertTrue((card.layer?.animationKeys() ?? []).isEmpty)
    }
    func testHitTestingChecksTheDeadlineEvenBeforeTheTimerRuns() {
        let (window, source) = mount(); defer { OperationFeedback.dismissAll(in: window); window.close() }
        var now: TimeInterval = 100
        let card = SftpToast(text: "Isolated deadline", action: "Undo", onAction: {}, clock: { now })
        OperationFeedback.show(card, from: source)
        now = 109
        let hit = card.hitTest(NSPoint(x: card.frame.midX, y: card.frame.midY))
        XCTAssertNil(hit); XCTAssertEqual(card.phase, .exiting); XCTAssertFalse(card.actionButton!.isEnabled)
    }
    func testActualEntryExitPresentationAndThreeHundredFiftyMillisecondRemovalBoundary() throws {
        let (window, source) = mount(); defer { OperationFeedback.dismissAll(in: window); window.close() }
        let caption = NSTextField(labelWithString: "Isolated production toast; actual CA rendering, no system banner")
        caption.frame = NSRect(x: 12, y: 312, width: 576, height: 20); source.addSubview(caption)
        var now: TimeInterval = 100, dismissals = 0
        let card = SftpToast(text: "Disposable Undo feedback fixture", title: "Isolated operation", action: "Undo", onAction: {}, onDismiss: { dismissals += 1 }, reduceMotion: { false }, clock: { now })
        OperationFeedback.show(card, from: source); CATransaction.flush()
        func snapshot(_ name: String) throws {
            guard let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] else { return }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 680, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = NSSize(width: 600, height: 340)
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            try XCTUnwrap(window.contentView!.layer?.presentation()).render(in: context.cgContext)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
        func checkTiming() throws {
            for key in ["toast-movement", "toast-opacity"] {
                let animation = try XCTUnwrap(card.layer?.animation(forKey: key))
                XCTAssertEqual(animation.duration, 0.3)
                let timing = try XCTUnwrap(animation.timingFunction)
                var point: [Float] = [0, 0]
                timing.getControlPoint(at: 1, values: &point); XCTAssertEqual(point, [0.25, 0.1])
                timing.getControlPoint(at: 2, values: &point); XCTAssertEqual(point, [0.25, 1])
            }
        }
        try checkTiming(); try snapshot("toast-entry-initial")
        var evidence: [String: Any] = ["scope": "isolated production SftpToast, actual CA presentation/rendering; test clock advances only TTL boundary, no system banner", "entry_duration": 0.3, "exit_duration": 0.3, "removal_delay": 0.35, "ttl": card.ttl]
        for entering in [true, false] {
            if !entering {
                now = 109; card.tick(); CATransaction.flush()
                XCTAssertEqual(card.phase, .exiting); XCTAssertFalse(card.actionButton!.isEnabled)
                XCTAssertEqual(dismissals, 1); try checkTiming()
            }
            let start = CACurrentMediaTime(); var samples: [[String: Double]] = [], captured = false
            while CACurrentMediaTime() - start < 0.34 {
                if let p = card.layer?.presentation() {
                    let x = p.transform.m41, opacity = Double(p.opacity)
                    samples.append(["elapsed": CACurrentMediaTime() - start, "x": x, "opacity": opacity])
                    XCTAssertGreaterThanOrEqual(x, -0.01); XCTAssertLessThanOrEqual(x, entering ? 30.01 : 40.01)
                    XCTAssertEqual(opacity, entering ? 1 - x / 30 : 1 - x / 40, accuracy: 0.015)
                    if !captured, x > 4 && x < (entering ? 24 : 34), opacity > 0.15 && opacity < 0.85 {
                        try snapshot(entering ? "toast-entry-mid" : "toast-exit-mid"); captured = true
                    }
                }
                spin(0.008)
            }
            XCTAssertTrue(captured); XCTAssertGreaterThan(samples.count, 12)
            XCTAssertEqual(samples.last?["x"] ?? -1, entering ? 0 : 40, accuracy: 0.01)
            XCTAssertEqual(samples.last?["opacity"] ?? -1, entering ? 1 : 0, accuracy: 0.01)
            evidence[entering ? "entry_samples" : "exit_samples"] = samples
            if entering { try snapshot("toast-visible") }
        }
        now = 109.349; card.tick(); XCTAssertNotNil(card.superview)
        now = 109.351; card.tick(); XCTAssertNil(card.superview); XCTAssertEqual(card.phase, .removed)
        XCTAssertTrue((card.layer?.animationKeys() ?? []).isEmpty); XCTAssertEqual(dismissals, 1)
        spin(0.02); try snapshot("toast-removed")
        if let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] {
            try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: folder).appendingPathComponent("toast-presentation.json"))
        }
    }
    func testUndoButtonHitRegionFollowsItsMovingPresentationDuringEntry() throws {
        let (window, source) = mount(); defer { OperationFeedback.dismissAll(in: window); window.close() }
        var actions = 0
        let card = SftpToast(text: "Moving Undo fixture", action: "Undo", onAction: { actions += 1 }, reduceMotion: { false })
        OperationFeedback.show(card, from: source); CATransaction.flush()
        let button = try XCTUnwrap(card.actionButton), parent = try XCTUnwrap(card.superview)
        let translation = try XCTUnwrap(card.layer?.presentation()).transform.m41
        XCTAssertGreaterThan(translation, 15)
        let frame = button.convert(button.bounds, to: parent)
        let point = NSPoint(x: frame.maxX - 1 + translation, y: frame.midY)
        let hit = try XCTUnwrap(card.hitTest(point))
        XCTAssertTrue(hit === button || hit.isDescendant(of: button))
        button.performClick(nil); XCTAssertEqual(actions, 1); XCTAssertEqual(card.phase, .removed)
        XCTAssertTrue((card.layer?.animationKeys() ?? []).isEmpty)
    }
    func testReducedMotionPreservesExpiryExitAndPreferenceChangesCannotTruncateIt() throws {
        for initiallyReduced in [true,false] {
            let (window,source)=mount()
            defer { OperationFeedback.dismissAll(in:window);window.close() }
            var now:TimeInterval=100,reduced=initiallyReduced,dismissed=0
            let card=SftpToast(text:"Reduced expiry fixture",onDismiss:{dismissed+=1},reduceMotion:{reduced},clock:{now})
            OperationFeedback.show(card,from:source)
            if initiallyReduced { XCTAssertNil(card.layer?.animation(forKey:"toast-movement")) }
            else { spin(0.32) }
            now=106;card.tick();CATransaction.flush()
            let exit=try XCTUnwrap(card.layer?.animation(forKey:"toast-movement") as? CABasicAnimation)
            XCTAssertEqual(exit.duration,0.3)
            XCTAssertEqual((exit.fromValue as? NSNumber)?.doubleValue,0)
            XCTAssertEqual((exit.toValue as? NSNumber)?.doubleValue,40)
            var point:[Float]=[0,0]
            exit.timingFunction?.getControlPoint(at:1,values:&point);XCTAssertEqual(point,[0.25,0.1])
            exit.timingFunction?.getControlPoint(at:2,values:&point);XCTAssertEqual(point,[0.25,1])
            spin(0.10)
            let x=try XCTUnwrap(card.layer?.presentation()).transform.m41
            XCTAssertGreaterThan(x,0);XCTAssertLessThan(x,40)
            reduced=true
            NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
            XCTAssertNotNil(card.layer?.animation(forKey:"toast-movement"))
            spin(0.07)
            let p=try XCTUnwrap(card.layer?.presentation())
            XCTAssertGreaterThan(p.transform.m41,x);XCTAssertLessThan(p.transform.m41,40)
            XCTAssertEqual(Double(p.opacity),1-p.transform.m41/40,accuracy:0.015)
            XCTAssertNil(card.hitTest(NSPoint(x:card.frame.midX,y:card.frame.midY)))
            now=106.349;card.tick();XCTAssertNotNil(card.superview)
            now=106.351;card.tick();XCTAssertNil(card.superview)
            XCTAssertEqual(card.phase,.removed);XCTAssertEqual(dismissed,1)
        }
    }
    func testReducedMotionSnapsEntryButKeepsExitWithoutExtendingTTLAndDetachFinalizesOnce() throws {
        let (window, source) = mount(); defer { OperationFeedback.dismissAll(in: window); window.close() }
        var now: TimeInterval = 100, reduced = false, dismissed = 0
        let card = SftpToast(text: "Reduced motion fixture", onDismiss: { dismissed += 1 }, reduceMotion: { reduced }, clock: { now })
        OperationFeedback.show(card, from: source)
        XCTAssertNotNil(card.layer?.animation(forKey: "toast-movement"))
        reduced = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        XCTAssertTrue((card.layer?.animationKeys() ?? []).isEmpty); XCTAssertEqual(card.layer?.opacity, 1)
        now = 106; card.tick(); XCTAssertEqual(card.phase, .exiting)
        XCTAssertNotNil(card.layer?.animation(forKey: "toast-movement"))
        XCTAssertNotNil(card.layer?.animation(forKey: "toast-opacity")); XCTAssertEqual(card.layer?.opacity, 0)
        now = 106.351; card.tick(); XCTAssertEqual(card.phase, .removed); XCTAssertEqual(dismissed, 1)
        let other = SftpToast(text: "Detach fixture", onDismiss: { dismissed += 1 })
        OperationFeedback.show(other, from: source); other.removeFromSuperview()
        XCTAssertEqual(other.phase, .removed); XCTAssertTrue((other.layer?.animationKeys() ?? []).isEmpty)
        other.dismiss(); XCTAssertEqual(dismissed, 2)
    }
    func testReentrantStartDismissalAndWindowCloseReleaseTimersAndCallbacks() {
        weak var lifetime: SftpToast?
        autoreleasepool {
            let (window, source) = mount(); defer { window.close() }
            var starts = 0, dismissals = 0
            var card: SftpToast!
            card = SftpToast(text: "Reentrant start fixture", onDismiss: { dismissals += 1 }, onStart: { _ in starts += 1; card.dismiss() })
            OperationFeedback.show(card, from: source); card.start()
            XCTAssertEqual(starts, 1); XCTAssertEqual(dismissals, 1); XCTAssertEqual(card.phase, .removed)
            XCTAssertTrue((card.layer?.animationKeys() ?? []).isEmpty)
            let closing = SftpToast(text: "Close fixture", onDismiss: { dismissals += 1 })
            lifetime = closing; OperationFeedback.show(closing, from: source); window.close()
            XCTAssertEqual(closing.phase, .removed); XCTAssertTrue((closing.layer?.animationKeys() ?? []).isEmpty)
            XCTAssertEqual(dismissals, 2)
        }
        XCTAssertNil(lifetime)
    }
}
