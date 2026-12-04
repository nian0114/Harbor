import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class NotificationHeaderTypographyTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func fixture(_ locale: String, _ body: (NotifyPanel, NotifyCenter, NSWindow, NSTextField, [HBtn]) throws -> Void) throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        // Catalog keys are fixture data, independent of the previously active language.
        Lang.apply(locale == "zh" ? "zh_CN" : "en", enTable: [
            "\u{901a}\u{77e5}\u{4e2d}\u{5fc3}": "Notification center",
            "\u{5168}\u{90e8}\u{5df2}\u{8bfb}": "Mark all read",
            "\u{6e05}\u{7a7a}": "Clear"])
        let center = NotifyCenter(system: NoopSystemNotifier())
        for index in 0..<3 { center.post(kind: "info", title: "Notice \(index)", body: "Retained body", targetID: nil) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.alphaValue = 0; window.orderBack(nil)
        defer { window.close() }
        let panel = NotifyPanel(center: center); window.contentView!.addSubview(panel)
        panel.frame.size = panel.fittedSize(width: 380, maximumHeight: 480)
        for _ in 0..<3 { panel.layoutSubtreeIfNeeded() }
        let title = try XCTUnwrap(all(panel).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "notif-title" })
        let buttons = all(panel).compactMap { $0 as? HBtn }.sorted { $0.frame.minX < $1.frame.minX }
        XCTAssertEqual(buttons.count, 2)
        try body(panel, center, window, title, buttons)
    }
    func testHeaderUsesReferenceFontsLineBoxesAndInlineButtonSpacing() throws {
        for locale in ["zh", "en"] {
            try fixture(locale) { panel, _, _, title, buttons in
                let head = try XCTUnwrap(title.superview)
                XCTAssertEqual(head.bounds.height, locale == "zh" ? 43 : 40)
                let tr = title.alignmentRect(forFrame: title.frame)
                XCTAssertEqual(tr.height, locale == "zh" ? 19 : 16)
                XCTAssertEqual(tr.width, locale == "zh" ? 54 : 125.125, accuracy: 1.0 / 64)
                let advance = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(title.attributedStringValue), nil, nil, nil)
                XCTAssertEqual(advance, locale == "zh" ? 54 : 125.1156005859375, accuracy: 1.0 / 32)
                let expected: [NSSize] = locale == "zh" ? [NSSize(width: 68, height: 27), NSSize(width: 44, height: 27)]
                    : [NSSize(width: 89.359375, height: 24), NSSize(width: 48.6875, height: 24)]
                for (button, size) in zip(buttons, expected) {
                    XCTAssertEqual(button.contentFont.fontName, "ArialMT")
                    XCTAssertEqual(button.contentFont.pointSize, 12)
                    XCTAssertEqual(button.frame.width, size.width, accuracy: 1.0 / 64)
                    XCTAssertEqual(button.frame.height, size.height)
                    XCTAssertEqual(button.frame.midY, head.bounds.midY)
                }
                XCTAssertEqual(buttons[1].frame.minX - buttons[0].frame.maxX, 3.375, accuracy: 1.0 / 64)
                XCTAssertEqual(panel.bounds.maxX - panel.convert(buttons[1].bounds, from: buttons[1]).maxX, 19)
            }
        }
    }
    func testHeaderTextAndPaddingClicksPreserveReadAllAndClearActions() throws {
        for locale in ["zh", "en"] {
            try fixture(locale) { panel, center, window, _, buttons in
                let ids = center.items.map(\.id)
                for (index, button) in buttons.enumerated() {
                    let point = button.convert(NSPoint(x: index == 0 ? button.bounds.midX : 3, y: button.bounds.midY), to: nil)
                    func event(_ type: NSEvent.EventType) throws -> NSEvent {
                        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 1,
                            windowNumber: window.windowNumber, context: nil, eventNumber: 112, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                    }
                    NSApp.postEvent(try event(.leftMouseUp), atStart: true)
                    window.sendEvent(try event(.leftMouseDown))
                    while let up = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) { window.sendEvent(up) }
                    XCTAssertEqual(center.unread, 0)
                    XCTAssertEqual(center.items.map(\.id), index == 0 ? ids : [])
                }
                XCTAssertLessThan(panel.bounds.height, 180)
            }
        }
    }
}
