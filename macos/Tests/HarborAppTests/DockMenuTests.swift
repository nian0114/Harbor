import AppKit
import XCTest
@testable import Harbor

final class DockMenuTests: XCTestCase {
    private final class TestWindow: NSWindow {
        var minimized = false
        var frontCount = 0
        var restoreCount = 0
        var testSheet: NSWindow?
        weak var testParent: NSWindow?
        override var isMiniaturized: Bool { minimized }
        override var attachedSheet: NSWindow? { testSheet }
        override var sheetParent: NSWindow? { testParent }
        override func deminiaturize(_ sender: Any?) { minimized = false; restoreCount += 1 }
        override func makeKeyAndOrderFront(_ sender: Any?) { frontCount += 1 }
    }
    private func window() -> TestWindow {
        _ = NSApplication.shared
        let window = TestWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        return window
    }
    private func invoke(_ item: NSMenuItem) throws {
        let target = try XCTUnwrap(item.target as? NSObject)
        let action = try XCTUnwrap(item.action)
        XCTAssertTrue(target.responds(to: action))
        _ = target.perform(action, with: item)
    }

    func testAppDelegateProvidesNewWindowEvenWithoutAnOpenWindow() throws {
        _ = NSApplication.shared
        let app = App()
        let menu = try XCTUnwrap(app.applicationDockMenu(NSApp))
        XCTAssertEqual(menu.items.count, 1)
        XCTAssertEqual(menu.items[0].identifier?.rawValue, "dock-new-window")
    }

    func testDockListsAndSelectsTabsInOneWindow() throws {
        let main = window()
        var ids = [UUID(), UUID()]
        var selected = 1
        var activations = 0
        let controller = DockMenuController(windows: {
            ids.enumerated().map { index, id in
                .init(window: main, title: "server", tabID: id, isSelected: index == selected,
                      selectTab: { selected = index })
            }
        }, newWindow: {}, activate: { _ in activations += 1 })
        NotificationCenter.default.post(name:NSWindow.didBecomeKeyNotification,object:main)
        let menu = controller.makeMenu()
        XCTAssertEqual(menu.items.prefix(2).map(\.title), ["server (1)", "server (2)"])
        XCTAssertEqual(menu.items.prefix(2).map(\.state), [.off, .on])
        ids.reverse()
        selected = 0
        try invoke(menu.items[0])
        XCTAssertEqual(selected, 1)
        ids.removeLast()
        try invoke(menu.items[0])
        XCTAssertEqual(activations, 1)
    }

    func testFreshTitlesDuplicateLabelsAndIdentityBasedSwitching() throws {
        let first = window(), second = window(), third = window()
        var entries = [DockMenuController.Entry(window: first, title: "server"),
                       .init(window: second, title: "server"), .init(window: third, title: "server (1)")]
        var activated: [NSWindow] = []
        let controller = DockMenuController(windows: { entries }, newWindow: {}, activate: { activated.append($0) })
        let menu = controller.makeMenu()
        XCTAssertEqual(Array(menu.items.prefix(3)).map(\.title), ["server (2)", "server (3)", "server (1)"])
        XCTAssertTrue(menu.items[3].isSeparatorItem)
        // Reordering or renaming while the menu is open cannot retarget an item.
        entries = [.init(window: second, title: "renamed"), .init(window: first, title: "local")]
        try invoke(menu.items[1])
        XCTAssertTrue(activated.first === second)
        XCTAssertEqual(Array(controller.makeMenu().items.prefix(2)).map(\.title), ["renamed", "local"])
    }

    func testLastActiveAndMinimizedWindowIndicators() {
        let first = window(), second = window()
        let controller = DockMenuController(windows: {
            [.init(window: first, title: "local"), .init(window: second, title: "ssh")]
        }, newWindow: {})
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: second)
        XCTAssertEqual(controller.makeMenu().items.map(\.state), [.off, .on, .off, .off])
        second.minimized = true
        let minimized = controller.makeMenu().items[1]
        XCTAssertEqual(minimized.state, .mixed)
        XCTAssertNotNil(minimized.mixedStateImage)
        // Panels/internal windows do not replace the last owned active window.
        let unrelated = window()
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: unrelated)
        second.minimized = false
        XCTAssertEqual(controller.makeMenu().items[1].state, .on)
    }

    func testHiddenWindowsRemainButClosedAndStaleTargetsAreIgnored() throws {
        let first = window(), second = window()
        var entries = [DockMenuController.Entry(window: first, title: "hidden"), .init(window: second, title: "desktop")]
        var activated = 0
        let controller = DockMenuController(windows: { entries }, newWindow: {}, activate: { _ in activated += 1 })
        first.orderOut(nil)
        let menu = controller.makeMenu()
        XCTAssertEqual(menu.items.count, 4)
        try invoke(menu.items[0]); XCTAssertEqual(activated, 1)
        first.close() // Intentionally keep the closed window in its owner's array.
        XCTAssertFalse(controller.validateMenuItem(menu.items[0]))
        try invoke(menu.items[0]); XCTAssertEqual(activated, 1)
        XCTAssertEqual(controller.makeMenu().items.first?.title, "desktop")
        entries = [] // Desktop returned to a Tab while the Dock menu was open.
        XCTAssertFalse(controller.validateMenuItem(menu.items[1]))
        try invoke(menu.items[1]); XCTAssertEqual(activated, 1)
        XCTAssertEqual(controller.makeMenu().items.count, 1)
    }

    func testNewWindowActionRunsOnceAndDoesNotActivateAnExistingWindow() throws {
        let existing = window()
        var creates = 0, switches = 0
        let controller = DockMenuController(windows: { [.init(window: existing, title: "local")] },
            newWindow: { creates += 1 }, activate: { _ in switches += 1 })
        let item = try XCTUnwrap(controller.makeMenu().items.last)
        XCTAssertTrue(controller.validateMenuItem(item))
        XCTAssertEqual(item.keyEquivalent, "") // Dock actions do not intercept native menu shortcuts.
        try invoke(item)
        XCTAssertEqual(creates, 1); XCTAssertEqual(switches, 0)
    }

    func testProductionActivationRestoresTheOriginalWindowAndItsSheet() {
        let root = window(), sheet = window()
        let editor = NSTextView(frame: .zero)
        root.contentView = editor
        XCTAssertTrue(root.makeFirstResponder(editor))
        root.minimized = true; root.testSheet = sheet; sheet.testParent = root
        let controller = DockMenuController(windows: { [.init(window: root, title: "ssh")] }, newWindow: {})
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: sheet)
        XCTAssertEqual(controller.makeMenu().items[0].state, .mixed)
        DockMenuController.activateWindow(root)
        XCTAssertEqual(root.restoreCount, 1)
        XCTAssertEqual(root.frontCount, 1); XCTAssertEqual(sheet.frontCount, 1)
        XCTAssertTrue(root.firstResponder === editor)
        XCTAssertEqual(controller.makeMenu().items[0].state, .on)
        root.testSheet = nil; sheet.testParent = nil
    }

    func testDuplicateRegistryEntriesDoNotDuplicateWindowsAndMenuTargetsAreWeak() throws {
        var entries: [DockMenuController.Entry] = []
        weak var releasedWindow: NSWindow?
        let controller = DockMenuController(windows: { entries }, newWindow: {})
        var menu: NSMenu?
        autoreleasepool {
            let transient = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
            transient.isReleasedWhenClosed = false
            releasedWindow = transient
            entries = [.init(window: transient, title: ""), .init(window: transient, title: "duplicate")]
            menu = controller.makeMenu()
            XCTAssertEqual(menu?.items.count, 3)
            XCTAssertEqual(menu?.items[0].title, "Harbor")
            entries = []
            transient.close()
        }
        XCTAssertNil(releasedWindow)
        XCTAssertFalse(controller.validateMenuItem(try XCTUnwrap(menu?.items.first)))
    }
}
