import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class ShortcutCaptureTests: XCTestCase {
    func testRestoringMarkdownShortcutResolvesReopenConflict() throws {
        let kit = ShortcutKit.shared
        for (index,row) in kit.rows.enumerated() {
            XCTAssertNil(ShortcutTable.conflict(kit.rows,skip:index,key:row.key,mods:row.mods),row.id)
        }
        let preview = try XCTUnwrap(kit.rows.firstIndex { $0.id == "markdown-preview" })
        let reopen = try XCTUnwrap(kit.rows.firstIndex { $0.id == "reopen-tab" })
        kit.commit(reopen,accel:"cmd+shift+m")
        XCTAssertEqual(kit.rows[preview].key,"")
        kit.apply(preview,accel:nil)
        kit.reload()
        XCTAssertEqual(kit.rows[preview].key,"m")
        XCTAssertEqual(kit.rows[reopen].key,"")
    }

    private var saved: [String] = []
    override func setUp() {
        _ = NSApplication.shared
        saved = WatchSettings.strv("shortcuts_macos")
        ShortcutKit.shared.resetAll()
    }
    override func tearDown() {
        WatchSettings.save("shortcuts_macos", strv: saved); ShortcutKit.shared.reload()
    }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func mount() -> (NSWindow, AppearancePanel, [ShortcutCapButton]) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let page = AppearancePanel(); window.contentView = page
        window.makeKeyAndOrderFront(nil)
        return (window, page, descendants(page).compactMap { $0 as? ShortcutCapButton })
    }
    private func begin(_ button: ShortcutCapButton) {
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("beginCapture"), to: button, from: nil))
    }
    private func key(_ code: UInt16, _ text: String, in window: NSWindow,
                     flags: NSEvent.ModifierFlags = []) throws {
        NSApp.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)))
    }
    func testEscapeAndConflictRefreshTheActualNestedRows() throws {
        let (window, page, buttons) = mount(); defer { window.close() }
        let palette = try XCTUnwrap(buttons.first { $0.idx == 0 })
        let newTab = try XCTUnwrap(buttons.first { $0.idx == 1 })
        begin(palette); try key(53, "\u{1b}", in: window)
        XCTAssertEqual(palette.title, "⌘K")
        begin(palette); try key(17, "t", in: window, flags: .command)
        XCTAssertEqual(palette.title, "⌘T")
        XCTAssertEqual(newTab.title, L("已禁用"))
        XCTAssertEqual(ShortcutKit.shared.rows[0].key, "t")
        XCTAssertEqual(ShortcutKit.shared.rows[1].key, "")
        XCTAssertTrue(descendants(page).compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains(L("新建标签页")) })
    }
    func testOnlyOneButtonCapturesAndHiddenControlsDoNotStealFurtherKeys() throws {
        let (window, _, buttons) = mount(); defer { window.close() }
        let first = buttons[0], second = buttons[1]
        begin(first); begin(second)
        XCTAssertEqual(first.title, "⌘K")
        try key(53, "\u{1b}", in: window)
        XCTAssertEqual(second.title, "⌘T")
        begin(first); first.isHidden = true
        try key(0, "a", in: window, flags: .command)
        XCTAssertEqual(ShortcutKit.shared.rows[0].key, "k")
        first.isHidden = false; XCTAssertEqual(first.title, "⌘K")
    }
    func testCaptureDoesNotApplyKeysFromAnotherWindow() throws {
        let (window, _, buttons) = mount(); defer { window.close() }
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false; defer { other.close() }
        begin(buttons[0]); try key(0, "a", in: other, flags: .command)
        XCTAssertEqual(ShortcutKit.shared.rows[0].key, "k")
        try key(53, "\u{1b}", in: window)
        XCTAssertEqual(buttons[0].title, "⌘K")
    }
    func testDisableRiskWarningAndTheSharedResetActionsReflectTheActualBindings() throws {
        let (window, page, buttons) = mount(); defer { window.close() }
        begin(buttons[0]); try key(4, "h", in: window)
        XCTAssertEqual(buttons[0].title, "H")
        let hint = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "appearance-shortcut-hint" } as? NSTextField)
        XCTAssertFalse(hint.isHidden); XCTAssertFalse(hint.stringValue.isEmpty)
        begin(buttons[0]); try key(51, "\u{8}", in: window)
        XCTAssertEqual(buttons[0].title, L("已禁用")); XCTAssertEqual(ShortcutKit.shared.rows[0].key, "")
        try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "shortcut-reset-0" } as? HBtn).performClick(nil)
        XCTAssertEqual(buttons[0].title, "⌘K"); XCTAssertTrue(hint.isHidden)
        begin(buttons[1]); try key(51, "\u{8}", in: window)
        try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "appearance-shortcuts-reset" } as? HBtn).performClick(nil)
        XCTAssertEqual(buttons[1].title, "⌘T"); XCTAssertTrue(WatchSettings.strv("shortcuts_macos").isEmpty)
    }
}
