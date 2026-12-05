import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TabMergeShadowColorTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture(merging: Bool) throws -> (NSWindow, TabStrip, WsTab, WsTab, TabCell) {
        let strip = TabStrip(frame: NSRect(x: 0, y: 0, width: 900, height: 52))
        let source = WsTab(leaf: TermTab(title: "Source", view: NSView()))
        let target = WsTab(leaf: TermTab(title: "Target", view: NSView()))
        let window = NSWindow(contentRect: strip.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = strip
        strip.tabs = [source, target]; strip.selected = 0; strip.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(all(strip).compactMap { $0 as? TabCell }.first {
            $0.accessibilityIdentifier() == "tab-"+target.id.uuidString
        })
        strip.setTerminalDragSource(source.id); strip.setTerminalMergeTarget(merging ? target.id : nil)
        window.orderFront(nil); CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))
        return (window, strip, source, target, cell)
    }
    private func checkHue(_ color: CGColor?, file: StaticString = #filePath, line: UInt = #line) throws {
        let actual = try XCTUnwrap(color.flatMap { NSColor(cgColor: $0) }?.usingColorSpace(.sRGB), file: file, line: line)
        let expected = Theme.c("accent-glow")
        XCTAssertEqual(actual.redComponent, expected.r, accuracy: 0.000002, file: file, line: line)
        XCTAssertEqual(actual.greenComponent, expected.g, accuracy: 0.000002, file: file, line: line)
        XCTAssertEqual(actual.blueComponent, expected.b, accuracy: 0.000002, file: file, line: line)
        XCTAssertEqual(actual.alphaComponent, 1, accuracy: 0.000002, file: file, line: line)
    }
    private func checkLiveGlow(_ cell: TabCell, file: StaticString = #filePath, line: UInt = #line) throws {
        let layer = try XCTUnwrap(cell.layer?.presentation(), file: file, line: line)
        try checkHue(layer.shadowColor, file: file, line: line)
        let progress = layer.shadowRadius/6
        XCTAssertGreaterThan(progress, 0, file: file, line: line)
        XCTAssertLessThan(progress, 1, file: file, line: line)
        XCTAssertEqual(CGFloat(layer.shadowOpacity), Theme.c("accent-glow").a*progress, accuracy: 0.000002, file: file, line: line)
        XCTAssertEqual(layer.shadowOffset, .zero, file: file, line: line)
    }
    func testRealEntryAndExitKeepTheGlowHueWhileOpacityAndBlurInterpolateAcrossSkins() throws {
        let skin = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = false
        defer { Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        for theme in AppTheme.all { for entering in [true, false] {
            Theme.appThemeID = theme.id; Theme.mode = theme.isDark ? .dark : .light
            let (window, strip, source, target, cell) = try fixture(merging: !entering)
            defer { strip.cancelDragTracking(); window.close() }
            let frame = cell.frame
            strip.setTerminalMergeTarget(entering ? target.id : nil)
            let group = try XCTUnwrap(cell.layer?.animation(forKey: "tab-merge-shadow") as? CAAnimationGroup)
            let colors = try XCTUnwrap(group.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == "shadowColor" })
            try checkHue(try XCTUnwrap(colors.fromValue) as! CGColor)
            try checkHue(try XCTUnwrap(colors.toValue) as! CGColor)
            XCTAssertEqual(group.duration, 0.18)
            var points = [Float](repeating: 0, count: 2)
            group.timingFunction?.getControlPoint(at: 1, values: &points); XCTAssertEqual(points, [0.25, 0.1])
            group.timingFunction?.getControlPoint(at: 2, values: &points); XCTAssertEqual(points, [0.25, 1])
            CATransaction.flush(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045))
            try checkLiveGlow(cell)
            XCTAssertEqual(cell.frame, frame); XCTAssertEqual(strip.selected, 0)
            XCTAssertEqual(strip.tabs.map(\.id), [source.id, target.id])
            XCTAssertEqual(source.ws.model.leaves.count, 1); XCTAssertEqual(target.ws.model.leaves.count, 1)
        } }
    }
    func testReversalReentryAndSelectedTerminalNeverFadeTheHueThroughBlack() throws {
        let skin = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        Theme.appThemeID = "harbor-light"; Theme.mode = .light; ViewEntrance.devReduceMotion = false
        defer { Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        let (window, strip, _, target, cell) = try fixture(merging: false)
        defer { strip.cancelDragTracking(); window.close() }
        strip.setTerminalMergeTarget(target.id); CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045)); try checkLiveGlow(cell)
        strip.setTerminalMergeTarget(nil); CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.035)); try checkLiveGlow(cell)
        strip.setTerminalMergeTarget(target.id); CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.035)); try checkLiveGlow(cell)
        strip.setTerminalMergeTarget(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.22))
        XCTAssertEqual(cell.layer?.shadowOpacity, 0)
        strip.setTerminalMergeTarget(target.id); CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045)); try checkLiveGlow(cell)
        ViewEntrance.devReduceMotion = true; strip.selected = 1; strip.reloadMetadata(); strip.layoutSubtreeIfNeeded()
        XCTAssertNil(cell.layer?.animation(forKey: "tab-merge-shadow")); XCTAssertEqual(cell.displayedMergeInset.alphaComponent, 0)
        XCTAssertEqual(cell.layer?.shadowColor, Theme.c("titlebar-tab-shadow-color").color.withAlphaComponent(1).cgColor)
        XCTAssertEqual(cell.layer?.shadowOpacity, Float(Theme.c("titlebar-tab-shadow-color").a))
    }
}
