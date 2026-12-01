import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SelectionColorTests: XCTestCase {
    func testPaletteSelectionColorReversesWhileKeepingItsRowAndCallback() throws {
        let reduced = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = reduced }
        let row = PalRow(item:PalItem(kind:.cmd,icon:"terminal",title:"Local",sub:"Command",id:"local",ord:0),on:false)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:500,height:44),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = row; window.orderFrontRegardless()
        defer { window.close() }; row.layoutSubtreeIfNeeded()
        let frame = row.frame
        var called = 0; row.onClick = { called += 1 }
        let start = try XCTUnwrap(row.displayedBackground.usingColorSpace(.sRGB))
        row.selected = true
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        let middle = try XCTUnwrap(row.displayedBackground.usingColorSpace(.sRGB))
        let target = try XCTUnwrap(Theme.bluePillBg.color.usingColorSpace(.sRGB))
        XCTAssertNotEqual(middle,start); XCTAssertNotEqual(middle,target)
        row.selected = false
        XCTAssertEqual(row.displayedBackground.usingColorSpace(.sRGB)?.redComponent ?? 0,middle.redComponent,accuracy:0.02)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.18))
        XCTAssertEqual(row.displayedBackground.usingColorSpace(.sRGB),start)
        XCTAssertEqual(row.frame,frame); row.onClick?(); XCTAssertEqual(called,1)
        row.selected = true; row.isHidden = true
        XCTAssertEqual(row.displayedBackground.usingColorSpace(.sRGB),target)
    }

    func testThemeSelectionUsesColorAndHaloMotionWithoutMovingItsPreview() throws {
        let reduced = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = reduced }
        let button = AppearanceThemeButton(theme:TermTheme.for("ubuntu"))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:250,height:96),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = button; window.orderFrontRegardless()
        defer { window.close() }; button.layoutSubtreeIfNeeded()
        let frame = button.frame, preview = button.previewRect
        let before = button.displayedColors
        button.state = .on
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))
        XCTAssertNotEqual(button.displayedColors,before)
        XCTAssertNotEqual(button.displayedColors[0].usingColorSpace(.sRGB),Theme.blue.color.usingColorSpace(.sRGB))
        let halo = try XCTUnwrap(button.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        XCTAssertEqual(halo.animation(forKey:"harbor-theme-halo")?.duration,0.2)
        XCTAssertEqual(button.frame,frame); XCTAssertEqual(button.previewRect,preview)
        ViewEntrance.devReduceMotion = true; button.state = .off
        XCTAssertNil(halo.animation(forKey:"harbor-theme-halo"))
        XCTAssertEqual(halo.opacity,0)
        XCTAssertEqual(button.displayedColors[0].usingColorSpace(.sRGB),Theme.line.color.usingColorSpace(.sRGB))
    }
}
