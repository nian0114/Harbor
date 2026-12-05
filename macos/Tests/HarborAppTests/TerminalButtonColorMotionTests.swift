import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TerminalButtonColorMotionTests: XCTestCase {
    private final class MotionWindow: NSWindow {
        var simulatedVisible = false
        override var isVisible: Bool { simulatedVisible }
    }
    private final class ActionSink: NSObject {
        var calls = 0
        @objc func activate(_ sender: Any?) { calls += 1 }
    }
    private func channels(_ color: NSColor) throws -> [CGFloat] {
        let c = try XCTUnwrap(color.usingColorSpace(.sRGB))
        return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
    }
    private func event() -> NSEvent {
        NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
                          windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
    }
    func testModeTransitionsAnimatePaintedForegroundAndUseModernMixOnlyForOnSurfaces() throws {
        let saved = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = saved }
        for theme in ["harbor", "paper-warm", "catppuccin"] {
            for route in ["on", "off", "share", "seamless-on"] {
                let button = TBtn("Monitor", icon: "eye")
                button.applyTheme(TermTheme.for(theme)); button.seamless = route == "seamless-on"
                button.mode = route == "off" ? .on : .plain
                let window = MotionWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 50),
                                          styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false; window.contentView!.addSubview(button); window.contentView!.layoutSubtreeIfNeeded()
                defer { window.simulatedVisible = false; window.close() }
                let frame = button.frame, from = button.displayedColors
                window.simulatedVisible = true
                button.mode = route == "off" ? .plain : route == "share" ? .share : .on
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045))
                let actual = button.displayedColors
                window.simulatedVisible = false
                // Resolve the destination through the same real control while
                // hidden, so this assertion doesn't duplicate its theme mapping.
                button.applyTheme(TermTheme.for(theme))
                let to = button.displayedColors
                let a = try channels(from[2]), b = try channels(to[2]), shown = try channels(actual[2])
                let index = (0..<3).max { abs(b[$0]-a[$0]) < abs(b[$1]-a[$1]) }!
                let progress = (shown[index]-a[index])/(b[index]-a[index])
                XCTAssertGreaterThan(progress, 0, "\(theme)/\(route)")
                XCTAssertLessThan(progress, 1, "foreground must not snap: \(theme)/\(route)")
                for slot in 0..<3 {
                    let space: ControlColorMotion.ColorSpace = slot < 2 && (route == "on" || route == "off") ? .oklab : .sRGB
                    let expected = try channels(ControlColorMotion.interpolate(from[slot], to[slot], fraction: progress, space: space))
                    for (got, want) in zip(try channels(actual[slot]), expected) {
                        XCTAssertEqual(got, want, accuracy: 0.00001, "\(theme)/\(route)/slot\(slot)")
                    }
                }
                XCTAssertEqual(button.frame, frame)
            }
        }
    }
    func testLegacyHoverReversalAndReducedMotionKeepActionsAndGeometry() throws {
        let saved = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = saved }
        let button = TBtn("Monitor", icon: "eye")
        let window = MotionWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 50),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView!.addSubview(button); window.contentView!.layoutSubtreeIfNeeded()
        defer { window.simulatedVisible = false; window.close() }
        let frame = button.frame, start = button.displayedColors
        window.simulatedVisible = true; button.mouseEntered(with: event())
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045))
        let hover = button.displayedColors
        let a = try channels(start[0]), b = try channels(button.theme.border.color), mid = try channels(hover[0])
        let progress = (mid[0]-a[0])/(b[0]-a[0])
        XCTAssertGreaterThan(progress, 0); XCTAssertLessThan(progress, 1)
        for c in 0..<3 { XCTAssertEqual(mid[c], a[c]+(b[c]-a[c])*progress, accuracy: 0.00001) }
        button.mouseExited(with: event())
        for (got, want) in zip(try channels(button.displayedColors[0]), mid) { XCTAssertEqual(got, want, accuracy: 0.02) }
        button.mode = .on
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.035))
        let beforeReverse = button.displayedColors
        button.mode = .plain
        for slot in 0..<3 {
            for (got, want) in zip(try channels(button.displayedColors[slot]), try channels(beforeReverse[slot])) {
                XCTAssertEqual(got, want, accuracy: 0.02)
            }
        }
        ViewEntrance.devReduceMotion = true; button.mode = .on
        let reduced = button.displayedColors
        window.simulatedVisible = false; button.applyTheme(button.theme)
        XCTAssertEqual(button.displayedColors, reduced)
        XCTAssertEqual(button.frame, frame)
        XCTAssertEqual(button.titleText, "Monitor"); XCTAssertEqual(button.accessibilityLabel(), "Monitor")
    }
    func testHiddenAndDetachedControlsClearTransientHoverWithoutDispatchingActions() throws {
        let saved = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = saved }
        let sink = ActionSink(), button = TBtn("Monitor", icon: "eye")
        button.target = sink; button.action = #selector(ActionSink.activate(_:))
        let window = MotionWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 50),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView!.addSubview(button)
        defer { window.simulatedVisible = false; window.close() }
        window.simulatedVisible = true
        button.mouseEntered(with: event()); button.mode = .on
        button.isHidden = true
        XCTAssertEqual(button.displayedColors[2], button.theme.cursor.color.usingColorSpace(.sRGB))
        button.isHidden = false; button.mode = .plain
        button.mouseEntered(with: event()); button.removeFromSuperview()
        XCTAssertEqual(button.displayedColors[0], button.theme.line.color.usingColorSpace(.sRGB))
        window.contentView!.addSubview(button)
        XCTAssertEqual(button.displayedColors[0], button.theme.line.color.usingColorSpace(.sRGB))
        XCTAssertEqual(sink.calls, 0)
        button.performClick(nil); XCTAssertEqual(sink.calls, 1)
        button.isEnabled = false; button.performClick(nil); XCTAssertEqual(sink.calls, 1)
    }
}
