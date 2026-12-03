import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class HostGroupChipsTests: XCTestCase {
    func testSelectedGroupBecomesADropTargetAndReducedMotionKeepsTheHotStyle() throws {
        let chip = HostGroupChip(title:"Lab",target:nil,action:nil)
        chip.wantsLayer = true
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:100,height:32),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = chip; window.orderFrontRegardless()
        let prior = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = prior; window.close() }
        chip.setHostDrop(valid:true,dragging:true,hot:false,selected:true); chip.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.2))
        let layer = try XCTUnwrap(chip.layer)
        let outline = try XCTUnwrap(layer.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        XCTAssertEqual(outline.lineWidth,1.5); XCTAssertNotNil(outline.lineDashPattern)
        XCTAssertEqual(NSColor(cgColor:try XCTUnwrap(layer.backgroundColor))?.usingColorSpace(.sRGB)?.redComponent ?? 0,Theme.bluePillBg.r,accuracy:0.001)
        chip.setHostDrop(valid:true,dragging:true,hot:true,selected:true)
        XCTAssertNil(outline.lineDashPattern)
        XCTAssertEqual(layer.animation(forKey:"host-drop-scale")?.duration,0.22)
        XCTAssertEqual(layer.animation(forKey:"host-drop-shadow")?.duration,0.18)
        ViewEntrance.devReduceMotion = true
        XCTAssertNil(layer.animation(forKey:"host-drop-scale")); XCTAssertNil(layer.animation(forKey:"host-drop-shadow"))
        XCTAssertEqual(layer.transform.m11,1.06,accuracy:0.001); XCTAssertEqual(layer.shadowOpacity,Float(Theme.c("accent-glow").a),accuracy:0.001)
        chip.setHostDrop(valid:true,dragging:true,hot:false,selected:true)
        XCTAssertEqual(layer.transform.m11,1,accuracy:0.001); XCTAssertEqual(layer.shadowOpacity,0)
        XCTAssertNotNil(outline.lineDashPattern)
    }
    func testWrapMovesLaterChipsBelowWithoutHorizontalOverflow() {
        let frames = HostGroupChips.frames(width: 200, widths: [80, 80, 80, 500])
        XCTAssertEqual(frames.map(\.minY), [0, 0, 36, 72])
        XCTAssertTrue(frames.allSatisfy { $0.minX >= 0 && $0.maxX <= 200 })
        for i in frames.indices {
            for j in frames.indices where i != j { XCTAssertFalse(frames[i].intersects(frames[j])) }
        }
    }
    func testWideningRestoresOneRowAndZeroWidthIsSafe() {
        XCTAssertTrue(HostGroupChips.frames(width: 1000, widths: [80, 80, 80])
            .allSatisfy { $0.minY == 0 })
        XCTAssertTrue(HostGroupChips.frames(width: 0, widths: [80, 80])
            .allSatisfy { $0.width == 0 })
    }
    func testNativeChipCornersDoNotOverlapAtShortTextHeight() throws {
        let page=HostsPage(frame: NSRect(x: 0,y: 0,width: 1000,height: 800))
        for _ in 0..<4 { page.needsLayout=true;page.layoutSubtreeIfNeeded() }
        func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
        let chips=all(page).compactMap { $0 as? HostGroupChip }
        XCTAssertFalse(chips.isEmpty)
        for chip in chips { XCTAssertLessThanOrEqual(chip.layer?.cornerRadius ?? 0,chip.bounds.height/2) }
    }

    func testNativeGlyphMetricsDoNotShrinkTheCSSChipLineBoxOrWrapPitch() {
        let row = HostGroupChips(frame: NSRect(x: 0, y: 0, width: 80, height: 100))
        for title in [L("全部"), L("SSH 隧道")] {
            let chip = HostGroupChip(title: title, target: nil, action: nil)
            chip.setHostDrop(valid: false, dragging: false, hot: false, selected: false)
            row.addSubview(chip)
        }
        row.needsLayout = true; row.layoutSubtreeIfNeeded()
        XCTAssertEqual(row.subviews.map(\.frame.height), [29, 29])
        XCTAssertEqual(row.subviews.map(\.frame.minY), [0, 36])
        XCTAssertEqual(row.height(for: 80), 65)
        row.frame.size.width = 500; row.needsLayout = true; row.layoutSubtreeIfNeeded()
        XCTAssertEqual(row.subviews.map(\.frame.height), [29, 29])
        XCTAssertEqual(row.subviews.map(\.frame.minY), [0, 0])
        XCTAssertEqual(row.height(for: 500), 29)
    }

    func testMeasuredBordersParticipateInTheActualWrapBoundary() {
        let row = HostGroupChips(frame:NSRect(x:0,y:0,width:300,height:100))
        let chips = ["全部", "production"].map { title -> HostGroupChip in
            let chip = HostGroupChip(title:title,target:nil,action:nil)
            chip.attributedTitle = NSAttributedString(string:title,attributes:[.font:NSFont.systemFont(ofSize:12,weight:.semibold)])
            chip.wantsLayer = true; chip.layer?.borderWidth = 1
            row.addSubview(chip); return chip
        }
        let expected = chips.map { ceil($0.attributedTitle.size().width)+26 }
        let threshold = expected[0]+7+expected[1]
        row.frame.size.width = threshold-1; row.needsLayout = true; row.layoutSubtreeIfNeeded()
        XCTAssertEqual(chips[0].frame.width,expected[0])
        XCTAssertGreaterThan(chips[1].frame.minY,chips[0].frame.maxY)
        XCTAssertEqual(row.height(for:threshold-1),chips[1].frame.maxY)
        row.frame.size.width = threshold; row.needsLayout = true; row.layoutSubtreeIfNeeded()
        XCTAssertEqual(chips[1].frame.minY,0)
        XCTAssertEqual(chips[1].frame.minX,chips[0].frame.maxX+7)
        XCTAssertEqual(chips[1].frame.maxX,threshold)
        row.frame.size.width = 20; row.needsLayout = true; row.layoutSubtreeIfNeeded()
        XCTAssertTrue(chips.allSatisfy { $0.frame.width == 20 && $0.frame.minX == 0 })
    }

}
