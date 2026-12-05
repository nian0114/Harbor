import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TabMergeInsetSpreadTests: XCTestCase {
    private final class MotionWindow: NSWindow {
        var simulatedVisible = false
        override var isVisible: Bool { simulatedVisible }
    }
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture() throws -> (MotionWindow, TabStrip, WsTab, WsTab, TabCell) {
        let strip = TabStrip(frame: NSRect(x: 0, y: 0, width: 900, height: 52))
        let source = WsTab(leaf: TermTab(title: "Source", view: NSView()))
        let target = WsTab(leaf: TermTab(title: "Target", view: NSView()))
        let window = MotionWindow(contentRect: strip.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = strip
        strip.tabs = [source, target]; strip.selected = 0; strip.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(all(strip).compactMap { $0 as? TabCell }.first {
            $0.accessibilityIdentifier() == "tab-"+target.id.uuidString
        })
        strip.setTerminalDragSource(source.id)
        return (window, strip, source, target, cell)
    }
    private func check(_ cell: TabCell, file: StaticString = #filePath, line: UInt = #line) {
        let style = cell.displayedMergeInsetPresentation
        let spread = 1.5 * style.color.alphaComponent
        XCTAssertEqual(style.spread, spread, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(style.rect.minX-style.spread/2, cell.bounds.minX+1, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(style.rect.minY-style.spread/2, cell.bounds.minY+1, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(style.rect.maxX+style.spread/2, cell.bounds.maxX-1, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(style.rect.maxY+style.spread/2, cell.bounds.maxY-1, accuracy: 0.000001, file: file, line: line)
        XCTAssertEqual(style.radius+style.spread/2, 7, accuracy: 0.000001, file: file, line: line)
    }
    func testInactiveEntryAndExitGrowAndShrinkInsideTheExistingBorderAcrossSkins() throws {
        let skin = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = false
        defer { Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        for theme in AppTheme.all { for entering in [true, false] {
            Theme.appThemeID = theme.id; Theme.mode = theme.isDark ? .dark : .light
            let (window, strip, source, target, cell) = try fixture()
            defer { window.simulatedVisible = false; strip.cancelDragTracking(); window.close() }
            strip.setTerminalMergeTarget(entering ? nil : target.id); check(cell)
            let frame = cell.frame
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)); window.simulatedVisible = true
            strip.setTerminalMergeTarget(entering ? target.id : nil)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045))
            let alpha = cell.displayedMergeInset.alphaComponent
            XCTAssertGreaterThan(alpha, 0); XCTAssertLessThan(alpha, 1); check(cell)
            XCTAssertEqual(cell.frame, frame); XCTAssertEqual(strip.selected, 0)
            XCTAssertEqual(strip.tabs.map(\.id), [source.id, target.id])
            XCTAssertEqual(source.ws.model.leaves.count, 1); XCTAssertEqual(target.ws.model.leaves.count, 1)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2)); check(cell)
            XCTAssertEqual(cell.displayedMergeInsetPresentation.spread, entering ? 1.5 : 0)
        } }
    }
    func testReversalAndResizeUseTheCurrentSpreadWithoutMovingThePaddingEdge() throws {
        let reduced = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = reduced }
        let (window, strip, _, target, cell) = try fixture()
        defer { window.simulatedVisible = false; strip.cancelDragTracking(); window.close() }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)); window.simulatedVisible = true
        strip.setTerminalMergeTarget(target.id)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let before = cell.displayedMergeInsetPresentation
        strip.setTerminalMergeTarget(nil)
        let reverse = cell.displayedMergeInsetPresentation
        XCTAssertEqual(reverse.spread, before.spread, accuracy: 0.04)
        XCTAssertGreaterThan(reverse.color.alphaComponent, 0); XCTAssertLessThan(reverse.color.alphaComponent, 1)
        cell.frame.size = NSSize(width: 133, height: 38); cell.layoutSubtreeIfNeeded(); check(cell)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.22)); check(cell)
        XCTAssertEqual(cell.displayedMergeInsetPresentation.spread, 0)
    }
    func testReducedMotionAndSelectedTerminalPriorityHaveNoInvisibleFixedRing() throws {
        let reduced = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        defer { ViewEntrance.devReduceMotion = reduced }
        let (window, strip, _, target, cell) = try fixture()
        defer { strip.cancelDragTracking(); window.close() }
        window.simulatedVisible = true; strip.setTerminalMergeTarget(target.id); check(cell)
        XCTAssertEqual(cell.displayedMergeInsetPresentation.spread, 1.5)
        strip.selected = 1; strip.reloadMetadata(); strip.layoutSubtreeIfNeeded(); check(cell)
        XCTAssertTrue(cell.isMergeTarget); XCTAssertEqual(cell.displayedMergeInsetPresentation.spread, 0)
        strip.selected = 0; strip.reloadMetadata(); strip.layoutSubtreeIfNeeded(); check(cell)
        XCTAssertEqual(cell.displayedMergeInsetPresentation.spread, 1.5)
        strip.cancelDragTracking(); check(cell)
        XCTAssertEqual(cell.displayedMergeInsetPresentation.spread, 0)
    }
    func testHideDetachAndEmptyBoundsClearOrSafelyClampTheRing() throws {
        let (window, strip, source, target, cell) = try fixture()
        defer { window.close() }
        strip.setTerminalMergeTarget(target.id); strip.isHidden = true; check(cell)
        XCTAssertNil(strip.terminalMergeTarget); XCTAssertEqual(cell.displayedMergeInsetPresentation.spread, 0)
        strip.isHidden = false; strip.setTerminalDragSource(source.id); strip.setTerminalMergeTarget(target.id)
        strip.removeFromSuperview(); check(cell)
        XCTAssertNil(strip.terminalMergeTarget); XCTAssertEqual(cell.displayedMergeInsetPresentation.spread, 0)
        for size in [NSSize.zero, NSSize(width: 1, height: 1)] {
            cell.frame.size = size
            let style = cell.displayedMergeInsetPresentation
            XCTAssertGreaterThanOrEqual(style.rect.width, 0); XCTAssertGreaterThanOrEqual(style.rect.height, 0)
            XCTAssertTrue(style.rect.minX.isFinite); XCTAssertTrue(style.radius.isFinite)
        }
    }
}
