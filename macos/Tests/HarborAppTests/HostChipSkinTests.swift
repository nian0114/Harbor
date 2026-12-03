import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostChipSkinTests: XCTestCase {
    private func outline(_ chip: HostGroupChip) -> CAShapeLayer? {
        chip.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }
            .first { $0.name == "host-group-drop" }
    }

    private func foreground(_ chip: HostGroupChip) -> NSColor? {
        chip.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    }

    func testRetainedSelectedAndOrdinaryChipsResolveEverySkinWithoutNewMouseEvents() throws {
        let old = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply() }
        Theme.appThemeID = "harbor-light"; Theme.mode = .light
        let page = HostsPage(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let selected = try XCTUnwrap(all(page).compactMap { $0 as? HostGroupChip }.first { $0.title == L("全部") })
        let idle = try XCTUnwrap(all(page).compactMap { $0 as? HostGroupChip }.first { $0.title == L("SSH 隧道") })
        let target = selected.target, action = selected.action
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            XCTAssertEqual(selected.layer?.backgroundColor, Theme.blue.color.cgColor, skin.id)
            XCTAssertEqual(outline(selected)?.strokeColor ?? selected.layer?.borderColor, Theme.blue.color.cgColor, skin.id)
            XCTAssertEqual(foreground(selected)?.usingColorSpace(.sRGB), Theme.onAccent.color.usingColorSpace(.sRGB))
            XCTAssertEqual(idle.layer?.backgroundColor, Theme.card.color.cgColor, skin.id)
            XCTAssertEqual(outline(idle)?.strokeColor ?? idle.layer?.borderColor, Theme.line.color.cgColor, skin.id)
            XCTAssertEqual(foreground(idle)?.usingColorSpace(.sRGB), Theme.text2.color.usingColorSpace(.sRGB))
            XCTAssertTrue(selected.target === target); XCTAssertEqual(selected.action, action)
        }
    }

    func testHoverInterpolatesBorderAndTextAndDropStateKeepsPriorityAcrossThemeRefresh() throws {
        let old = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        Theme.appThemeID = "harbor-light"; Theme.mode = .light; ViewEntrance.devReduceMotion = false
        let chip = HostGroupChip(title: "Lab", target: nil, action: nil)
        chip.frame = NSRect(x: 0, y: 0, width: 90, height: 28)
        let window = NSWindow(contentRect: chip.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = chip; window.orderFrontRegardless()
        defer { window.close() }
        chip.setHostDrop(valid: true, dragging: false, hot: false, selected: false)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.18))
        let event = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil))
        chip.mouseEntered(with: event)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.045))
        let middle = outline(chip)?.strokeColor ?? chip.layer?.borderColor
        XCTAssertNotEqual(middle, Theme.line.color.cgColor)
        XCTAssertNotEqual(middle, Theme.c("line-strong").color.cgColor)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        XCTAssertEqual(outline(chip)?.strokeColor ?? chip.layer?.borderColor, Theme.c("line-strong").color.cgColor)
        XCTAssertEqual(foreground(chip)?.usingColorSpace(.sRGB), Theme.text.color.usingColorSpace(.sRGB))
        chip.setHostDrop(valid: true, dragging: true, hot: false, selected: true)
        Theme.appThemeID = "forest-night"; Theme.mode = .dark; Theme.reapply()
        XCTAssertEqual(chip.layer?.backgroundColor, Theme.bluePillBg.color.cgColor)
        XCTAssertEqual(outline(chip)?.strokeColor, Theme.c("accent-border").color.cgColor)
        XCTAssertNotNil(outline(chip)?.lineDashPattern)
        XCTAssertEqual(foreground(chip)?.usingColorSpace(.sRGB), Theme.bluePillFg.color.usingColorSpace(.sRGB))
        chip.setHostDrop(valid: true, dragging: true, hot: true, selected: true)
        TactileFeedback.forView(chip)?.update(hovered: true, pressed: false)
        TactileFeedback.finishAll()
        Theme.appThemeID = "warm-sand"; Theme.mode = .light; Theme.reapply()
        XCTAssertEqual(chip.layer?.backgroundColor, Theme.blue.color.cgColor)
        XCTAssertNil(outline(chip)?.lineDashPattern)
        XCTAssertEqual(chip.layer?.transform.m11 ?? 0, 1.06, accuracy: 0.001)
        XCTAssertEqual(chip.layer?.shadowColor, Theme.c("accent-glow").color.withAlphaComponent(1).cgColor)
        XCTAssertEqual(chip.layer?.shadowOpacity, Float(Theme.c("accent-glow").a))
        chip.setHostDrop(valid: false, dragging: true, hot: true, selected: false)
        Theme.reapply()
        XCTAssertNil(outline(chip)?.lineDashPattern)
        XCTAssertEqual(outline(chip)?.strokeColor, Theme.c("line-strong").color.cgColor)
        XCTAssertEqual(chip.layer?.transform.m11 ?? 0, 1, accuracy: 0.001)
        var hits = 0; chip.onTap = { hits += 1 }
        chip.performClick(nil); XCTAssertEqual(hits, 1)
        chip.isHidden = true; chip.isHidden = false
        XCTAssertEqual(outline(chip)?.strokeColor, Theme.line.color.cgColor)
        ViewEntrance.devReduceMotion = true
        chip.mouseEntered(with: event)
        XCTAssertEqual(outline(chip)?.strokeColor, Theme.c("line-strong").color.cgColor)
        chip.isEnabled = false
        XCTAssertEqual(outline(chip)?.strokeColor, Theme.line.color.cgColor)
        chip.performClick(nil); XCTAssertEqual(hits, 1)
        chip.isEnabled = true
        for hot in [false, true] {
            chip.setHostDrop(valid: true, dragging: true, hot: hot, selected: true)
            for skin in AppTheme.all {
                Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
                XCTAssertEqual(chip.layer?.backgroundColor, (hot ? Theme.blue : Theme.bluePillBg).color.cgColor, skin.id)
                XCTAssertEqual(outline(chip)?.strokeColor, (hot ? Theme.blue : Theme.c("accent-border")).color.cgColor, skin.id)
                XCTAssertEqual(foreground(chip)?.usingColorSpace(.sRGB), (hot ? Theme.onAccent : Theme.bluePillFg).color.usingColorSpace(.sRGB), skin.id)
                XCTAssertEqual(chip.layer?.shadowOpacity, hot ? Float(Theme.c("accent-glow").a) : 0, skin.id)
            }
        }
        chip.setHostDrop(valid: false, dragging: false, hot: false, selected: false)
        chip.mouseEntered(with: event); chip.removeFromSuperview()
        XCTAssertEqual(outline(chip)?.strokeColor, Theme.line.color.cgColor)
    }
}
