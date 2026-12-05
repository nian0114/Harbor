import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TabMergeColorSpaceTests: XCTestCase {
    private final class MotionWindow: NSWindow {
        var simulatedVisible = false
        override var isVisible: Bool { simulatedVisible }
    }
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func channels(_ color: NSColor) throws -> [CGFloat] {
        let c = try XCTUnwrap(color.usingColorSpace(.sRGB))
        return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
    }
    private func check(_ actual: [NSColor], from: [NSColor], to: [NSColor], modern: Bool,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let a = try channels(from[1]), b = try channels(to[1]), fg = try channels(actual[1])
        let axis = (0..<3).max { abs(b[$0]-a[$0]) < abs(b[$1]-a[$1]) }!
        XCTAssertGreaterThan(abs(b[axis]-a[axis]), 0.0001, file: file, line: line)
        let progress = (fg[axis]-a[axis])/(b[axis]-a[axis])
        XCTAssertGreaterThan(progress, 0, file: file, line: line)
        XCTAssertLessThan(progress, 1, file: file, line: line)
        for slot in 0..<3 {
            let expected = try channels(ControlColorMotion.interpolate(from[slot], to[slot], fraction: progress,
                space: modern && slot == 0 ? .oklab : .sRGB))
            for (got, want) in zip(try channels(actual[slot]), expected) {
                XCTAssertEqual(got, want, accuracy: 0.00001, "slot \(slot)", file: file, line: line)
            }
        }
    }
    func testActualTargetTransitionsUseModernBackgroundAndLegacyForegroundAndBorder() throws {
        let skin = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = false
        defer { Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        for theme in AppTheme.all {
            Theme.appThemeID = theme.id; Theme.mode = theme.isDark ? .dark : .light
            for selected in [false, true] { for entering in [true, false] {
                let strip = TabStrip(frame: NSRect(x: 0, y: 0, width: 900, height: 52))
                let source = WsTab(leaf: TermTab(title: "Source", view: NSView()))
                let target = WsTab(leaf: TermTab(title: "Target", view: NSView()))
                let window = MotionWindow(contentRect: strip.bounds, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false; window.contentView = strip
                defer { window.simulatedVisible = false; strip.cancelDragTracking(); window.close() }
                strip.tabs = [source, target]; strip.selected = selected ? 1 : 0; strip.layoutSubtreeIfNeeded()
                let cell = try XCTUnwrap(all(strip).compactMap { $0 as? TabCell }.first { $0.accessibilityIdentifier() == "tab-"+target.id.uuidString })
                strip.setTerminalDragSource(source.id)
                strip.setTerminalMergeTarget(entering ? target.id : nil)
                let to = cell.displayedColors
                strip.setTerminalMergeTarget(entering ? nil : target.id)
                let from = cell.displayedColors, frame = cell.frame
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
                window.simulatedVisible = true
                strip.setTerminalMergeTarget(entering ? target.id : nil)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045))
                try check(cell.displayedColors, from: from, to: to, modern: true)
                XCTAssertEqual(strip.selected, selected ? 1 : 0); XCTAssertEqual(cell.frame, frame)
                XCTAssertEqual(strip.tabs.map(\.id), [source.id, target.id])
                XCTAssertEqual(source.ws.model.leaves.count, 1); XCTAssertEqual(target.ws.model.leaves.count, 1)
                if selected { XCTAssertEqual(cell.displayedMergeInset.alphaComponent, 0) }
            } }
        }
    }
    func testOrdinarySelectionToHoveredTabRemainsLegacyWithoutMergeFeedback() throws {
        let skin = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = false
        defer { Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        for theme in ["harbor-light", "nordic-mist", "warm-sand"] {
            Theme.appThemeID = theme; Theme.mode = .light
            let strip = TabStrip(frame: NSRect(x: 0, y: 0, width: 900, height: 52))
            let source = WsTab(leaf: TermTab(title: "Source", view: NSView()))
            let target = WsTab(leaf: TermTab(title: "Target", view: NSView()))
            let window = MotionWindow(contentRect: strip.bounds, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = strip
            defer { window.simulatedVisible = false; window.close() }
            strip.tabs = [source, target]; strip.selected = 0; strip.layoutSubtreeIfNeeded()
            let cell = try XCTUnwrap(all(strip).compactMap { $0 as? TabCell }.first { $0.accessibilityIdentifier() == "tab-"+target.id.uuidString })
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
            cell.mouseEntered(with: event); strip.reloadMetadata(); strip.layoutSubtreeIfNeeded()
            let to = cell.displayedColors
            strip.selected = 1; strip.reloadMetadata(); strip.layoutSubtreeIfNeeded()
            let from = cell.displayedColors
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            window.simulatedVisible = true; strip.selected = 0; strip.reloadMetadata()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045))
            try check(cell.displayedColors, from: from, to: to, modern: false)
            XCTAssertFalse(cell.isMergeTarget); XCTAssertNil(strip.terminalMergeTarget)
        }
    }
}
