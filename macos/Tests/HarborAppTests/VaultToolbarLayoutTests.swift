import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class VaultToolbarLayoutTests: XCTestCase {
    func testLogsToolbarUsesSharedSelectorAndPersistsRetentionChoice() throws {
        _ = NSApplication.shared
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["HARBOR_DATA_DIR"] != nil && env["HARBOR_DEK_FILE"] == "1",
                          "Requires an isolated test Vault")
        let previous = Vault.shared.settingsInt("log_retention_days", 90)
        defer { Vault.shared.setSettingsInt("log_retention_days", previous) }
        let page = LogsPage(frame: NSRect(x: 0, y: 0, width: 1200, height: 848))
        let selector = try XCTUnwrap(views(page).first {
            $0.accessibilityIdentifier() == "logs-retention"
        } as? SortSel)
        let buttons = try ["logs-saved", "logs-csv", "logs-json", "logs-clear"].map { id in
            try XCTUnwrap(views(page).first { $0.accessibilityIdentifier() == id } as? HBtn)
        }
        for button in buttons {
            XCTAssertEqual(button.style, .gray)
            XCTAssertNil(button.icon)
            XCTAssertEqual(button.frame.midY, selector.frame.midY, accuracy: 0.01)
        }
        buttons[0].performClick(nil)
        XCTAssertEqual(buttons[0].style, .primary)
        XCTAssertEqual(buttons[0].state, .on)
        buttons[0].performClick(nil)
        XCTAssertEqual(buttons[0].style, .gray)
        XCTAssertEqual(buttons[0].state, .off)
        // Choose permanent retention without deleting any test records.
        selector.selected = 4; selector.onPick?(4)
        XCTAssertEqual(Vault.shared.settingsInt("log_retention_days", 90), 0)
        let reopened = LogsPage(frame: page.frame)
        let restored = try XCTUnwrap(views(reopened).first {
            $0.accessibilityIdentifier() == "logs-retention"
        } as? SortSel)
        XCTAssertEqual(restored.selected, 4)
    }
    private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    private func settle(_ v: NSView) {
        for _ in 0..<5 { v.needsLayout = true; v.layoutSubtreeIfNeeded() }
    }
    func testToolbarFieldsUseTheBaselineHeightAndPaddingWithoutLosingNativeEditingOnResize() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 1200, height: 848)
        let knownState = KnownBrowserState(); knownState.searchOpen = true
        let pages: [NSView] = [KeychainPage(frame: frame), ForwardPage(frame: frame),
            LogsPage(frame: frame), SnippetsPage(frame: frame), KnownPage(frame: frame, browserState: knownState)]
        for page in pages {
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = page
            let field = try XCTUnwrap(page.subviews.compactMap { $0 as? VField }.first)
            let scroll = try XCTUnwrap(page.subviews.compactMap { $0 as? NSScrollView }.first)
            field.stringValue = "retained-query"
            XCTAssertTrue(window.makeFirstResponder(field.entry))
            let editor = try XCTUnwrap(field.entry.currentEditor() as? NSTextView)
            let selected = NSRange(location: 2, length: 3)
            editor.setSelectedRange(selected)
            for width: CGFloat in [1200, 600, 1200] {
                window.setContentSize(NSSize(width: width, height: 848)); settle(page)
                let name = String(describing: type(of: page))
                XCTAssertEqual(field.bounds.height, 36, accuracy: 0.01, name)
                XCTAssertEqual(page.bounds.maxY - field.frame.maxY, 12, accuracy: 0.01, name)
                XCTAssertEqual(page.bounds.maxY - scroll.frame.maxY, page is KnownPage ? 52 : 60,
                    accuracy: 0.01, name)
                for control in page.subviews where control is NSButton || control is VSplit || control is NSPopUpButton {
                    XCTAssertEqual(control.frame.midY, field.frame.midY, accuracy: 0.01, name)
                }
                XCTAssertTrue(window.firstResponder === editor, name)
                XCTAssertEqual(editor.selectedRange(), selected, name)
                XCTAssertEqual(field.stringValue, "retained-query", name)
            }
        }
    }

    func testKnownSearchExpansionUsesNaturalToolbarHeightAndTheTitleBottomMargin() throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 1200, height: 848)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let page = KnownPage(frame: frame); window.contentView = page
        let button = try XCTUnwrap(views(page).first { $0.accessibilityIdentifier() == "known-import" } as? HBtn)
        let scroll = try XCTUnwrap(page.subviews.compactMap { $0 as? NSScrollView }.first)
        let field = try XCTUnwrap(page.subviews.compactMap { $0 as? VField }.first)
        let title = try XCTUnwrap(views(page).first { $0.accessibilityIdentifier() == "known-title" })
        let empty = try XCTUnwrap(views(page).first { $0.accessibilityIdentifier() == "known-empty" })
        for open in [false, true, false] {
            if field.isHidden == open {
                XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("toggleSearch"), to: page, from: nil))
            }
            settle(page)
            let contentHeight = max(button.paddedContentSize.height, open ? 36 : 30)
            XCTAssertEqual(page.bounds.maxY - scroll.frame.maxY, 12 + contentHeight + 4, accuracy: 0.01)
            XCTAssertEqual(field.isHidden, !open)
            XCTAssertEqual(empty.frame.minY - title.frame.maxY, 16, accuracy: 0.01)
        }
    }
}
