import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TactileRootHitTests: AppControllerTestCase {
    private func fixture(flipped: Bool, _ body: (NSWindow, NSView) throws -> Void) throws {
        let root = flipped ? FlippedView() : NSView()
        root.frame = NSRect(x: 0, y: 0, width: 1400, height: 900)
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.alphaValue = 0; window.contentView = root
        window.acceptsMouseMovedEvents = true; window.orderBack(nil)
        TactileFeedback.install()
        defer { TactileFeedback.finishAll(); window.close() }
        try body(window, root)
    }
    private func move(to view: NSView, in window: NSWindow) throws {
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        NSApp.postEvent(event, atStart: true)
        NSApp.sendEvent(try XCTUnwrap(NSApp.nextEvent(matching: .mouseMoved,
            until: Date(timeIntervalSinceNow: 1), inMode: .default, dequeue: true)))
    }
    func testQueuedMouseMovementLiftsTheActualThemeCardForBothRootOrientations() throws {
        for flipped in [false, true] {
            try fixture(flipped: flipped) { window, root in
                let card = AppearanceThemeButton(theme: TermTheme.for("harbor"))
                let other = AppearanceAppThemeButton(skin: AppTheme.all[0])
                root.addSubview(card); root.addSubview(other)
                for button in [card as NSButton, other] { button.translatesAutoresizingMaskIntoConstraints = true }
                card.frame = NSRect(x: 40, y: 80, width: 280, height: 120)
                other.frame = NSRect(x: 40, y: 700, width: 280, height: 120)
                root.layoutSubtreeIfNeeded()
                try move(to: card, in: window)
                XCTAssertTrue(try XCTUnwrap(TactileFeedback.forView(card)).hovered, "root flipped=\(flipped)")
                XCTAssertFalse(try XCTUnwrap(TactileFeedback.forView(other)).hovered)
                XCTAssertEqual(card.layer?.transform.m42 ?? 0, -1, accuracy: 0.001)
                try move(to: other, in: window)
                XCTAssertFalse(try XCTUnwrap(TactileFeedback.forView(card)).hovered)
                XCTAssertTrue(try XCTUnwrap(TactileFeedback.forView(other)).hovered)
                XCTAssertEqual(other.layer?.transform.m42 ?? 0, -1, accuracy: 0.001)
                XCTAssertEqual(card.state, .off); XCTAssertEqual(other.state, .off)
            }
        }
    }
    func testQueuedMovesUseRealOverlayHitsAndExcludeEditableText() throws {
        try fixture(flipped: true) { window, root in
            let card = AppearanceThemeButton(theme: TermTheme.for("harbor"))
            root.addSubview(card); card.translatesAutoresizingMaskIntoConstraints = true
            card.frame = NSRect(x: 40, y: 80, width: 280, height: 120)
            root.layoutSubtreeIfNeeded()
            let cover = NSView(frame: root.convert(card.bounds, from: card))
            WindowOverlay.attach(cover, to: root, order: .modal)
            try move(to: card, in: window)
            XCTAssertFalse(try XCTUnwrap(TactileFeedback.forView(card)).hovered)
            cover.removeFromSuperview()
            try move(to: card, in: window)
            XCTAssertTrue(try XCTUnwrap(TactileFeedback.forView(card)).hovered)
            let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 180, height: 60))
            field.stringValue = "Retained editable text"; card.addSubview(field)
            try move(to: field, in: window)
            XCTAssertFalse(try XCTUnwrap(TactileFeedback.forView(card)).hovered)
            XCTAssertEqual(field.stringValue, "Retained editable text")
            XCTAssertEqual(card.state, .off)
        }
    }
}
