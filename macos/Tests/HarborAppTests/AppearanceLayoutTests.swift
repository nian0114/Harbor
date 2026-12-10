import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class AppearanceLayoutTests: XCTestCase {
    private var saved: OpaquePointer?
    override func setUpWithError() throws {
        XCTAssertEqual(hb_vault_settings(Vault.shared.vault, &saved), HB_OK)
        XCTAssertTrue(TerminalPreferences.reset(in: Vault.shared.vault))
    }
    override func tearDown() {
        if let saved { _ = hb_vault_put(Vault.shared.vault, saved); hb_obj_free(saved) }
        saved = nil
    }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func fixture() -> (NSWindow, AppearancePanel) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let panel = AppearancePanel(); panel.frame = window.contentView!.bounds
        window.contentView!.addSubview(panel)
        for _ in 0..<4 { window.contentView!.layoutSubtreeIfNeeded() }
        return (window, panel)
    }
    func testThemeSelectionHasAnExternalThreePointHaloAndRemainsSingle() throws {
        let (window, panel) = fixture(); defer { window.close() }
        let buttons = descendants(panel).compactMap { $0 as? AppearanceThemeButton }
        XCTAssertEqual(buttons.count, 8)
        XCTAssertEqual(buttons.map { $0.theme.name }.last, L("晨雾浅灰"))
        for (index, button) in buttons.enumerated() {
            XCTAssertEqual(button.frame.height, buttons[index ^ 1].frame.height, accuracy: 1)
            XCTAssertGreaterThanOrEqual(button.frame.height - button.previewRect.maxY, 7 + 13 + 1 + 9.5)
            XCTAssertEqual(button.previewRect.height, 71.675, accuracy: 0.05)
            XCTAssertEqual(button.previewRect.minX, 9.5)
            let halo = try XCTUnwrap(button.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
            XCTAssertEqual(halo.lineWidth, 3)
            XCTAssertEqual(halo.strokeColor, Theme.c("accent-ring").color.cgColor)
            XCTAssertEqual(button.layer?.masksToBounds, false)
        }
        for button in buttons + [buttons[3]] {
            button.performClick(nil)
            XCTAssertEqual(buttons.filter { $0.state == .on }.count, 1)
            XCTAssertEqual(button.state, .on)
            XCTAssertEqual(Vault.shared.setting("theme"), button.theme.id)
        }
    }
    func testPreviewUsesActualReadOnlyVTAtThreeHundredPoints() throws {
        let (window, panel) = fixture(); defer { window.close() }
        let preview = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier() == "appearance-preview" })
        let terminal = try XCTUnwrap(descendants(preview).compactMap { $0 as? TerminalView }.first)
        XCTAssertEqual(preview.bounds.height, 300, accuracy: 0.5)
        let watch = try XCTUnwrap(descendants(preview).first { $0.accessibilityIdentifier() == "appearance-preview-watch" } as? TBtn)
        let toolbar = try XCTUnwrap(watch.superview?.superview)
        XCTAssertEqual(toolbar.frame.height, watch.intrinsicContentSize.height + 17, accuracy: 0.5)
        XCTAssertEqual(terminal.bounds.height, 300 - toolbar.frame.height - 27, accuracy: 0.5)
        XCTAssertTrue(terminal.isPreview)
        XCTAssertEqual(terminal.cursorBlinkPeriod, 1.1)
        XCTAssertNil(terminal.session)
        XCTAssertFalse(terminal.extWritable)
        let populated = expectation(for: NSPredicate { _, _ in
            (terminal.accessibilityValue() as? String)?.contains("3 files changed, tests green.") == true
        }, evaluatedWith: terminal)
        wait(for: [populated], timeout: 2)
        let text = try XCTUnwrap(terminal.accessibilityValue() as? String)
        XCTAssertTrue(text.contains("nian@10.88.2.11:~$ ai-task"))
        XCTAssertTrue(text.contains("src/server.c"))
        XCTAssertTrue(text.contains("3 files changed, tests green."))
    }
    func testNarrowThemeSamplesExpandAndRestoreInsteadOfTruncating() throws {
        let button = AppearanceThemeButton(theme: TermTheme.for("harbor"))
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 500))
        root.addSubview(button); button.translatesAutoresizingMaskIntoConstraints = false
        let width = button.widthAnchor.constraint(equalToConstant: 260)
        NSLayoutConstraint.activate([width, button.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                                     button.topAnchor.constraint(equalTo: root.topAnchor)])
        func measure(_ value: CGFloat) -> CGFloat {
            width.constant = value
            for _ in 0..<4 { root.layoutSubtreeIfNeeded(); button.needsLayout = true; button.layoutSubtreeIfNeeded() }
            return button.previewRect.height
        }
        let wide = measure(260), narrow = measure(139)
        let canvas = try XCTUnwrap(UICaptureBitmap(width: 139, height: Int(ceil(button.bounds.height))))
        canvas.paint(button, in: button.bounds)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.png)))
        func ink(in rows: Range<Int>, predicate: (Int,Int,Int) -> Bool) -> Int {
            var count = 0
            for y in rows { for x in 21..<118 {
                var pixel = [Int](repeating: 0, count: 4)
                bitmap.getPixel(&pixel, atX: x, y: y)
                if predicate(pixel[0],pixel[1],pixel[2]) { count += 1 }
            } }
            return count
        }
        // The wrapped last success line must actually draw near the bottom,
        // rather than merely increasing the height constraint.
        let tail = Int(button.previewRect.maxY-26)
        XCTAssertGreaterThan(ink(in: tail..<(tail+16)) { r,g,_ in g > 80 && Double(g) > Double(r)*1.5 }, 10)
        let restored = measure(260)
        XCTAssertEqual(wide, 71.675, accuracy: 0.05)
        XCTAssertGreaterThan(narrow, wide)
        XCTAssertEqual(restored, wide)
        XCTAssertTrue(button.toolTip?.contains("Task completed (6.1s)") == true)
    }
    func testSubtitleSpacingAndNativeSliderQuantization() throws {
        let (window, panel) = fixture(); defer { window.close() }
        let controls = descendants(panel).compactMap { $0 as? NSSlider }.filter {
            ["appearance-font-size", "appearance-line-height"].contains($0.accessibilityIdentifier())
        }
        XCTAssertEqual(controls.count, 2)
        XCTAssertTrue(controls.allSatisfy { !$0.isVertical })
        XCTAssertEqual(controls[0].numberOfTickMarks, 11)
        XCTAssertEqual(controls[1].numberOfTickMarks, 9)
        XCTAssertEqual(controls[1].minValue, 1.2)
        XCTAssertEqual(controls[1].maxValue, 2)
        XCTAssertEqual(controls[1].closestTickMarkValue(toValue: 1.76), 1.8, accuracy: 0.001)
        XCTAssertTrue(controls.allSatisfy { $0.isContinuous && $0.allowsTickMarkValuesOnly && $0.cell is AppearanceSliderCell })
        let card = try XCTUnwrap(descendants(panel).compactMap { $0 as? VPanel }.first)
        XCTAssertEqual(card.customSpacing(after: card.arrangedSubviews[0]), 4)
        XCTAssertEqual(card.customSpacing(after: card.arrangedSubviews[1]), 12)
    }
    func testSliderRightArrowIncreasesByOneDiscreteTick() throws {
        let (window, panel) = fixture(); defer { window.close() }
        let slider = try XCTUnwrap(descendants(panel).compactMap { $0 as? NSSlider }.first)
        slider.doubleValue = 17
        window.makeFirstResponder(slider)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\u{f703}", charactersIgnoringModifiers: "\u{f703}", isARepeat: false, keyCode: 124))
        slider.keyDown(with: event)
        XCTAssertEqual(slider.doubleValue, 18)
        XCTAssertEqual(Double(Vault.shared.setting("font_size") ?? ""), 18)
    }
    func testAssistAutocompleteLabelUsesForegroundAcrossThemes() throws {
        let panel = AssistPanel()
        let button = try XCTUnwrap(descendants(panel).compactMap { $0 as? TBtn }.first {
            $0.accessibilityIdentifier() == "assist-tab-auto" })
        button.performClick(nil)
        for theme in TermTheme.all {
            panel.applyTheme(theme)
            let label = try XCTUnwrap(descendants(panel).compactMap { $0 as? NSTextField }.first {
                $0.accessibilityIdentifier() == "assist-autocomplete-label" })
            XCTAssertEqual(label.textColor, theme.fg.color)
        }
    }
}
