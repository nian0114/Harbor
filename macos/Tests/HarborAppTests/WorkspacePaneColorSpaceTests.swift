import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspacePaneColorSpaceTests: XCTestCase {
    private final class MotionWindow: NSWindow {
        var simulatedVisible = false
        override var isVisible: Bool { simulatedVisible }
    }
    private struct State {
        let focused: Bool
        let membership: WorkspacePaneAppearance.Membership
    }
    private func channels(_ color: NSColor) throws -> [CGFloat] {
        let c = try XCTUnwrap(color.usingColorSpace(.sRGB))
        return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
    }
    private func inset(_ pane: WorkspacePaneView) throws -> CAShapeLayer {
        try XCTUnwrap(pane.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first { $0.name == "workspace-broadcast-inset" })
    }
    func testActualPaneMixedBordersUseModernInterpolationOnEntryExitAndFocusChanges() throws {
        let saved = ViewEntrance.devReduceMotion, skin = Theme.appThemeID, mode = Theme.mode
        ViewEntrance.devReduceMotion = false; Theme.appThemeID = "harbor-light"; Theme.mode = .light
        defer { ViewEntrance.devReduceMotion = saved; Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply() }
        let plain = State(focused: false, membership: .none), focus = State(focused: true, membership: .none)
        let broadcast = State(focused: true, membership: .target), excluded = State(focused: true, membership: .excluded)
        for name in ["harbor", "paper-warm", "catppuccin"] {
            for (from, to) in [(plain, broadcast), (broadcast, plain), (focus, broadcast),
                               (broadcast, focus), (excluded, broadcast), (broadcast, excluded)] {
                ViewEntrance.devReduceMotion = false
                let theme = TermTheme.for(name), pane = WorkspacePaneView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
                pane.layer?.borderWidth = 1.5; pane.layer?.cornerRadius = 8
                let window = MotionWindow(contentRect: pane.bounds, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false; window.contentView = pane
                defer { window.simulatedVisible = false; window.close() }
                pane.configureAppearance(theme: theme, focused: from.focused, membership: from.membership, single: false)
                pane.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
                let start = try XCTUnwrap(NSColor(cgColor: try XCTUnwrap(pane.layer?.borderColor)))
                let end = WorkspacePaneAppearance.resolve(theme: theme, accent: Theme.blue,
                    focused: to.focused, membership: to.membership, single: false)
                let frame = pane.frame
                window.simulatedVisible = true
                pane.configureAppearance(theme: theme, focused: to.focused, membership: to.membership, single: false)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045))
                let alpha = try XCTUnwrap(NSColor(cgColor: try XCTUnwrap(inset(pane).strokeColor))).alphaComponent
                // The inset alpha supplies the shared eased phase independently
                // of which color space the border currently uses.
                let progress = to.membership == .target ? alpha/0.18 : 1-alpha/0.18
                XCTAssertGreaterThan(progress, 0); XCTAssertLessThan(progress, 1)
                let expected = try channels(ControlColorMotion.interpolate(start, end.border.color, fraction: progress, space: .oklab))
                let actual = try channels(try XCTUnwrap(NSColor(cgColor: try XCTUnwrap(pane.layer?.borderColor))))
                for (got, want) in zip(actual, expected) {
                    XCTAssertEqual(got, want, accuracy: 0.00001, name)
                }
                XCTAssertEqual(pane.frame, frame)
                ViewEntrance.devReduceMotion = true
                pane.configureAppearance(theme: theme, focused: to.focused, membership: to.membership, single: false)
                XCTAssertEqual(pane.layer?.borderColor, end.border.color.cgColor)
                XCTAssertEqual(pane.alphaValue, CGFloat(end.opacity))
            }
        }
    }
    func testDraggingKeepsTheLegacyAccentBorderWhileModernInsetFades() throws {
        let saved = ViewEntrance.devReduceMotion, skin = Theme.appThemeID, mode = Theme.mode
        ViewEntrance.devReduceMotion = false; Theme.appThemeID = "harbor-light"; Theme.mode = .light
        defer { ViewEntrance.devReduceMotion = saved; Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply() }
        let pane = WorkspacePaneView(frame: NSRect(x: 0, y: 0, width: 600, height: 400)), theme = TermTheme.for("harbor")
        pane.layer?.borderWidth = 1.5
        let window = MotionWindow(contentRect: pane.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = pane
        defer { window.simulatedVisible = false; window.close() }
        pane.configureAppearance(theme: theme, focused: true, membership: .target, single: false)
        pane.setDragSource(true); pane.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        let start = Theme.blue.color
        window.simulatedVisible = true; Theme.appThemeID = "warm-sand"
        let end = Theme.blue.color
        pane.configureAppearance(theme: theme, focused: true, membership: .none, single: false)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045))
        let alpha = try XCTUnwrap(NSColor(cgColor: try XCTUnwrap(inset(pane).strokeColor))).alphaComponent
        let progress = 1-alpha/0.18
        XCTAssertGreaterThan(progress, 0); XCTAssertLessThan(progress, 1)
        let actual = try channels(try XCTUnwrap(NSColor(cgColor: try XCTUnwrap(pane.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first { $0.name == "workspace-drag-source" }?.strokeColor))))
        let expected = try channels(ControlColorMotion.interpolate(start, end, fraction: progress, space: .sRGB))
        for (got, want) in zip(actual, expected) { XCTAssertEqual(got, want, accuracy: 0.00001) }
        XCTAssertTrue(pane.isDragSource)
        XCTAssertEqual(pane.layer?.borderColor, NSColor.clear.cgColor)
    }
}
