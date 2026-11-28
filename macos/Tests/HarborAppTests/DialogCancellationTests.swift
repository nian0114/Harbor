import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class DialogCancellationTests: XCTestCase {
    func testEscapePrefersCancelOverDestructiveClose() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let alert = NSAlert()
        alert.messageText = "Cancellation regression fixture"
        alert.addButton(withTitle: L("关闭"))
        alert.addButton(withTitle: L("取消"))
        var accepted: Bool?
        DialogRegistry.shared.present(alert: alert, kind: "cancel-regression", in: window) { accepted = $0 }
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: alert.window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53))
        NSApp.postEvent(event, atStart: false)
        let deadline = Date(timeIntervalSinceNow: 2)
        while accepted == nil && Date() < deadline {
            if let pending = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.01), inMode: .default, dequeue: true) {
                NSApp.sendEvent(pending)
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertEqual(accepted, false)
        if alert.window.isVisible { window.endSheet(alert.window, returnCode: .alertSecondButtonReturn) }
    }
}
