import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceInsetSpreadTests: XCTestCase {
    private final class MotionWindow: NSWindow {
        var simulatedVisible = false
        override var isVisible: Bool { simulatedVisible }
    }
    private func inset(_ pane: WorkspacePaneView) throws -> CAShapeLayer {
        try XCTUnwrap(pane.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first {
            $0.name == "workspace-broadcast-inset" || $0.name == nil
        })
    }
    private func check(_ pane: WorkspacePaneView, intermediate: Bool,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let stroke = try inset(pane)
        let alpha = try XCTUnwrap(NSColor(cgColor: try XCTUnwrap(stroke.strokeColor))).alphaComponent
        // Browser CSS: none <-> 1px spread / 18% green. Both properties
        // use the same180ms ease, so spread = alpha / .18 at every phase.
        let spread = alpha/0.18
        if intermediate { XCTAssertGreaterThan(spread, 0, file: file, line: line); XCTAssertLessThan(spread, 1, file: file, line: line) }
        XCTAssertEqual(stroke.lineWidth, spread, accuracy: 0.000001, file: file, line: line)
        let rect = try XCTUnwrap(stroke.path).boundingBoxOfPath
        let border = try XCTUnwrap(pane.layer).borderWidth
        XCTAssertEqual(rect.minX-stroke.lineWidth/2, border, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(rect.minX+stroke.lineWidth/2, border+spread, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(rect.maxX+stroke.lineWidth/2, pane.bounds.width-border, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(stroke.frame, pane.bounds, file: file, line: line)
    }
    private func fixture(_ body: (MotionWindow, WorkspacePaneView) throws -> Void) throws {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))
        let pane = WorkspacePaneView(frame: NSRect(x: 40, y: 40, width: 600, height: 400))
        pane.layer?.borderWidth = 1.5; pane.layer?.cornerRadius = 8; root.addSubview(pane)
        let window = MotionWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = root
        defer { window.simulatedVisible = false; window.close() }
        pane.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        try body(window, pane)
    }
    func testSpreadFollowsEntryExitResizeAndReducedMotionWithoutChangingPaneFrames() throws {
        let saved = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = saved }
        try fixture { window, pane in
            let theme = TermTheme.for("harbor"), frame = pane.frame
            pane.configureAppearance(theme: theme, focused: true, membership: .none, single: false)
            window.simulatedVisible = true
            pane.configureAppearance(theme: theme, focused: true, membership: .target, single: false)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
            try check(pane, intermediate: true); XCTAssertEqual(pane.frame, frame)
            pane.frame.size = NSSize(width: 800, height: 500); pane.layoutSubtreeIfNeeded()
            try check(pane, intermediate: true)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.16))
            try check(pane, intermediate: false); XCTAssertEqual(try inset(pane).lineWidth, 1)
            pane.configureAppearance(theme: theme, focused: true, membership: .none, single: false)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
            try check(pane, intermediate: true)
            ViewEntrance.devReduceMotion = true
            pane.configureAppearance(theme: theme, focused: true, membership: .none, single: false)
            try check(pane, intermediate: false); XCTAssertEqual(try inset(pane).lineWidth, 0)
            pane.configureAppearance(theme: theme, focused: true, membership: .target, single: false)
            try check(pane, intermediate: false); XCTAssertEqual(try inset(pane).lineWidth, 1)
            pane.configureAppearance(theme: theme, focused: true, membership: .target, single: true)
            XCTAssertEqual(try inset(pane).lineWidth, 0)
            pane.frame.size = .zero; pane.layout()
            XCTAssertNil(try inset(pane).path)
        }
    }
    func testAnExistingBroadcastInsetKeepsOnePointSpreadDuringThemeAndDragChanges() throws {
        let saved = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        defer { ViewEntrance.devReduceMotion = saved }
        try fixture { window, pane in
            pane.configureAppearance(theme: TermTheme.for("harbor"), focused: true, membership: .target, single: false)
            pane.setDragSource(true)
            try check(pane, intermediate: false); XCTAssertEqual(try inset(pane).lineWidth, 1)
            ViewEntrance.devReduceMotion = false; window.simulatedVisible = true
            pane.configureAppearance(theme: TermTheme.for("paper-warm"), focused: true, membership: .target, single: false)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
            try check(pane, intermediate: false); XCTAssertEqual(try inset(pane).lineWidth, 1)
            pane.configureAppearance(theme: TermTheme.for("paper-warm"), focused: true, membership: .none, single: false)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
            try check(pane, intermediate: true)
            XCTAssertTrue(pane.isDragSource); XCTAssertEqual(pane.layer?.borderColor, NSColor.clear.cgColor)
        }
    }
}
