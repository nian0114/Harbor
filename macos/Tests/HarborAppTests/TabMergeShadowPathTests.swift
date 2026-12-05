import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TabMergeShadowPathTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture() throws -> (NSWindow, TabStrip, WsTab, TabCell) {
        let strip = TabStrip(frame: NSRect(x: 0, y: 0, width: 900, height: 52))
        let source = WsTab(leaf: TermTab(title: "Source", view: NSView()))
        let target = WsTab(leaf: TermTab(title: "Target", view: NSView()))
        let window = NSWindow(contentRect: strip.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = strip
        strip.tabs = [source, target]; strip.selected = 0; strip.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(all(strip).compactMap { $0 as? TabCell }.first {
            $0.accessibilityIdentifier() == "tab-"+target.id.uuidString
        })
        strip.setTerminalDragSource(source.id); strip.setTerminalMergeTarget(target.id)
        return (window, strip, target, cell)
    }
    private func checkShape(_ cell: TabCell, file: StaticString = #filePath, line: UInt = #line) {
        let expected = CGPath(roundedRect: cell.bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 8, cornerHeight: 8, transform: nil)
        XCTAssertEqual(cell.layer?.shadowPath, expected, file: file, line: line)
    }
    func testExitRetainsTheBorderBoxSilhouetteWhileContentFadesAndResizesAcrossSkins() throws {
        let skin = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = false
        defer { Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        for theme in AppTheme.all {
            Theme.appThemeID = theme.id; Theme.mode = theme.isDark ? .dark : .light
            let (window, strip, _, cell) = try fixture()
            defer { strip.cancelDragTracking(); window.close() }
            window.orderFront(nil); CATransaction.flush()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06)); checkShape(cell)
            let frame = cell.frame
            strip.setTerminalMergeTarget(nil); checkShape(cell)
            CATransaction.flush(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045))
            let shown = try XCTUnwrap(cell.layer?.presentation())
            XCTAssertNotNil(shown.shadowPath); XCTAssertGreaterThan(shown.shadowOpacity, 0)
            XCTAssertGreaterThan(shown.shadowRadius, 0); XCTAssertLessThan(shown.shadowRadius, 6)
            XCTAssertEqual(cell.frame, frame); XCTAssertEqual(strip.selected, 0)
            cell.frame.size = NSSize(width: 133, height: 38); cell.layoutSubtreeIfNeeded(); checkShape(cell)
            CATransaction.flush(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            let resized = try XCTUnwrap(cell.layer?.presentation()?.shadowPath)
            XCTAssertEqual(resized.boundingBoxOfPath, cell.bounds.insetBy(dx: 0.5, dy: 0.5))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            XCTAssertEqual(cell.layer?.shadowOpacity, 0); XCTAssertNil(cell.layer?.animation(forKey: "tab-merge-shadow"))
            XCTAssertNil(cell.shadow); checkShape(cell)
        }
    }
    func testIdleCancelledSelectedAndEmptyTabsKeepVisibilityIndependentOfTheSilhouette() throws {
        let skin = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        Theme.appThemeID = "harbor-light"; Theme.mode = .light; ViewEntrance.devReduceMotion = true
        defer { Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        let (window, strip, _, cell) = try fixture()
        defer { strip.cancelDragTracking(); window.close() }
        checkShape(cell); strip.cancelDragTracking(); checkShape(cell)
        XCTAssertNil(cell.shadow); XCTAssertEqual(cell.layer?.shadowOpacity, 0)
        XCTAssertNil(cell.layer?.animation(forKey: "tab-merge-shadow"))
        strip.selected = 1; strip.reloadMetadata(); strip.layoutSubtreeIfNeeded(); checkShape(cell)
        XCTAssertEqual(cell.layer?.shadowOpacity, Float(Theme.c("titlebar-tab-shadow-color").a))
        strip.selected = 0; strip.reloadMetadata(); strip.layoutSubtreeIfNeeded(); checkShape(cell)
        XCTAssertNil(cell.shadow); XCTAssertEqual(cell.layer?.shadowOpacity, 0)
        for size in [NSSize.zero, NSSize(width: 1, height: 1)] {
            cell.frame.size = size; cell.layoutSubtreeIfNeeded(); XCTAssertNil(cell.layer?.shadowPath)
        }
        cell.frame.size = NSSize(width: 200, height: 34); cell.layoutSubtreeIfNeeded(); checkShape(cell)
        XCTAssertEqual(cell.layer?.shadowOpacity, 0); XCTAssertNil(strip.terminalMergeTarget)
    }
}
