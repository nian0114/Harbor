import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class MenuClickLifecycleTests: AppControllerTestCase {
    private final class ClickArea: NSView {
        var downs = 0, ups = 0
        var onDown: (() -> Void)?
        override func mouseDown(with event: NSEvent) { downs += 1; onDown?() }
        override func mouseUp(with event: NSEvent) { ups += 1 }
        override func rightMouseDown(with event: NSEvent) { downs += 1 }
        override func rightMouseUp(with event: NSEvent) { ups += 1 }
    }
    private struct Fixture {
        let window: NSWindow, root: NSView, panel: NSView
        let disabled: NSButton, enabled: NSButton, other: NSButton
        let separator: NSView, outside: ClickArea
        let isOpen: () -> Bool, calls: () -> Int, selected: () -> Int
        func center(_ view: NSView) -> NSPoint { root.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), from: view) }
    }
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func settle(_ root: NSView, until condition: () -> Bool = { true }) {
        let end = Date(timeIntervalSinceNow: 4)
        repeat { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)); root.layoutSubtreeIfNeeded() } while !condition() && Date() < end
    }
    private func fixture(sftp: Bool, _ body: (Fixture) throws -> Void) throws {
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.isMovableByWindowBackground = false
        window.alphaValue = 0; window.contentView = root; window.orderBack(nil)
        let reduce = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: directory.appendingPathComponent("notes.md"))
        var browser: SftpView?, count = 0
        defer { VMenu.close(); browser?.closeMenus(); browser?.teardown(); window.close(); ViewEntrance.devReduceMotion = reduce; try? FileManager.default.removeItem(at: directory) }
        let panel: NSView, disabled: NSButton, enabled: NSButton, other: NSButton
        let isOpen: () -> Bool, selected: () -> Int
        if sftp {
            let view = SftpView(frame: root.bounds); browser = view; root.addSubview(view)
            let pane = view.panes[0]; pane.pick(nil); settle(root) { pane.state == .browse }
            pane.browseTo(directory.path, nav: true); settle(root) { pane.shown.count == 1 }; pane.devSelect([])
            try XCTUnwrap(all(view).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "sftp-actions-0" }).performClick(nil); settle(root)
            panel = try XCTUnwrap(root.subviews.first { $0.accessibilityIdentifier() == "sftp-menu-0" })
            func item(_ i: Int) throws -> NSButton { try XCTUnwrap(all(panel).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "sftp-menuitem-0-\(i)" }) }
            disabled = try item(0); enabled = try item(9); other = try item(5)
            isOpen = { pane.isMenuOpen }; selected = { pane.selItems().count }
        } else {
            let anchor = NSView(frame: NSRect(x: 400, y: 144, width: 32, height: 32)); root.addSubview(anchor)
            VMenu.show(anchor: anchor, entries: [VMenuEntry("Disabled", enabled: false), .separator,
                VMenuEntry("First", fire: { count += 1 }), VMenuEntry("Last", fire: { count += 10 })]); settle(root)
            panel = try XCTUnwrap(root.subviews.compactMap { $0 as? VMenuPanel }.first)
            let rows = all(panel).compactMap { $0 as? VMenuItem }
            disabled = try XCTUnwrap(rows.first); enabled = rows[1]; other = rows[2]
            isOpen = { VMenu.isOpen(in: window) }; selected = { -1 }
        }
        let separator = try XCTUnwrap(all(panel).first { $0.bounds.height == 11 && $0.subviews.contains { $0.bounds.height == 1 } })
        let outside = ClickArea(frame: NSRect(x: 800, y: 500, width: 100, height: 60)); root.addSubview(outside, positioned: .below, relativeTo: panel)
        try body(Fixture(window: window, root: root, panel: panel, disabled: disabled, enabled: enabled, other: other,
                         separator: separator, outside: outside, isOpen: isOpen, calls: { count }, selected: selected))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("notes.md").path))
    }
    private func event(_ type: NSEvent.EventType, _ point: NSPoint, _ f: Fixture) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: f.root.convert(point, to: nil), modifierFlags: [],
            timestamp: 1, windowNumber: f.window.windowNumber, context: nil,
            eventNumber: 107, clickCount: 1, pressure: type == .leftMouseDown || type == .rightMouseDown || type == .leftMouseDragged ? 1 : 0))
    }
    private func send(_ type: NSEvent.EventType, _ point: NSPoint, _ f: Fixture) throws {
        NSApp.postEvent(try event(type, point, f), atStart: true)
        let mask: NSEvent.EventTypeMask = type == .leftMouseDown ? .leftMouseDown : type == .leftMouseUp ? .leftMouseUp : type == .rightMouseDown ? .rightMouseDown : .rightMouseUp
        NSApp.sendEvent(try XCTUnwrap(NSApp.nextEvent(matching: mask, until: Date(timeIntervalSinceNow: 1), inMode: .default, dequeue: true)))
    }
    func testPlainLeftClicksCloseOnlyAfterReleaseExceptOnTheSameDisabledItem() throws {
        for sftp in [false, true] {
            for kind in ["outside", "separator", "padding", "disabled"] {
                try fixture(sftp: sftp) { f in
                    let point = kind == "outside" ? f.center(f.outside) : kind == "separator" ? f.center(f.separator) : kind == "disabled" ? f.center(f.disabled) : NSPoint(x: f.panel.frame.minX + 2, y: f.panel.frame.minY + 12)
                    if kind == "outside" {
                        try send(.leftMouseDown, point, f)
                        XCTAssertTrue(f.isOpen(), "\(sftp)/\(kind) closes too early on press")
                        try send(.leftMouseUp, point, f)
                    } else {
                        // Queue a complete click for controls and blank menu views;
                        // AppKit may consume the release in native tracking.
                        NSApp.postEvent(try event(.leftMouseUp, point, f), atStart: true)
                        try send(.leftMouseDown, point, f)
                        while let up = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) { NSApp.sendEvent(up) }
                    }
                    XCTAssertEqual(f.isOpen(), kind == "disabled", "\(sftp)/\(kind) release result")
                    XCTAssertEqual(f.calls(), 0)
                    if kind == "outside" { XCTAssertEqual(f.outside.downs, 1); XCTAssertEqual(f.outside.ups, 1) }
                }
            }
        }
    }
    func testRightClickAloneKeepsBothCustomMenusOpen() throws {
        for sftp in [false, true] {
            try fixture(sftp: sftp) { f in
                try send(.rightMouseDown, f.center(f.outside), f); XCTAssertTrue(f.isOpen())
                try send(.rightMouseUp, f.center(f.outside), f); XCTAssertTrue(f.isOpen())
                XCTAssertEqual(f.outside.downs, 1); XCTAssertEqual(f.outside.ups, 1); XCTAssertEqual(f.calls(), 0)
            }
        }
    }
    func testCrossTargetReleasesCancelActionsAndCloseBothMenus() throws {
        for sftp in [false, true] {
            for pair in [("outside", "disabled"), ("disabled", "outside"), ("enabled", "other"), ("enabled", "outside"), ("enabled", "disabled")] {
                try fixture(sftp: sftp) { f in
                    func point(_ key: String) -> NSPoint { f.center(key == "outside" ? f.outside : key == "disabled" ? f.disabled : key == "enabled" ? f.enabled : f.other) }
                    // Native buttons can consume their queued release while tracking.
                    NSApp.postEvent(try event(.leftMouseUp, point(pair.1), f), atStart: true)
                    if pair.0 == "enabled" { NSApp.postEvent(try event(.leftMouseDragged, point(pair.1), f), atStart: true) }
                    try send(.leftMouseDown, point(pair.0), f)
                    while let pending = NSApp.nextEvent(matching: [.leftMouseUp, .leftMouseDragged], until: Date(), inMode: .default, dequeue: true) { NSApp.sendEvent(pending) }
                    XCTAssertFalse(f.isOpen(), "\(sftp)/\(pair) must dismiss")
                    XCTAssertEqual(f.calls(), 0)
                    if sftp { XCTAssertEqual(f.selected(), 0) }
                }
            }
        }
    }
    func testValidReleaseRunsTheOriginalButtonAction() throws {
        for sftp in [false, true] {
            try fixture(sftp: sftp) { f in
                NSApp.postEvent(try event(.leftMouseUp, f.center(f.enabled), f), atStart: true)
                try send(.leftMouseDown, f.center(f.enabled), f)
                while let up = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) { NSApp.sendEvent(up) }
                XCTAssertFalse(f.isOpen())
                if sftp { XCTAssertEqual(f.selected(), 1) } else { XCTAssertEqual(f.calls(), 1) }
            }
        }
    }
    func testAnUnpairedReleaseCannotCloseAReplacementMenu() throws {
        try fixture(sftp: false) { f in
            f.outside.onDown = { VMenu.show(anchor: f.outside, entries: [VMenuEntry("Replacement")]) }
            try send(.leftMouseDown, f.center(f.outside), f)
            try send(.leftMouseUp, f.center(f.outside), f)
            XCTAssertTrue(VMenu.isOpen(in: f.window))
            XCTAssertEqual(all(f.root).compactMap { $0 as? VMenuItem }.first?.label.stringValue, "Replacement")
            XCTAssertEqual(f.calls(), 0)
        }
    }
}
