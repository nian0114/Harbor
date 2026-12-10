import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ModalHandoffTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func pump(timeout: TimeInterval = 2, until ready: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        repeat {
            while let event = NSApp.nextEvent(matching: .any, until: Date(), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
            NSApp.updateWindows()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
            if ready() { return true }
        } while Date() < deadline
        return ready()
    }
    private func closeSheets(in parent: NSWindow) {
        if let sheet = parent.attachedSheet {
            closeSheets(in: sheet)
            parent.endSheet(sheet, returnCode: .abort)
            sheet.orderOut(nil)
            DialogRegistry.shared.untrack(sheet)
        }
    }
    private func fixture(_ body: (NSWindow) throws -> Void) rethrows {
        let application = NSApplication.shared, policy = application.activationPolicy()
        application.setActivationPolicy(.accessory); application.finishLaunching()
        let parent = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 900, height: 700),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        parent.title = "Harbor isolated modal handoff check"; parent.isReleasedWhenClosed = false
        defer { closeSheets(in: parent); parent.close(); application.setActivationPolicy(policy) }
        parent.orderFrontRegardless()
        XCTAssertTrue(pump { parent.occlusionState.contains(.visible) })
        try body(parent)
    }
    private func button(_ title: String, in window: NSWindow) throws -> NSButton {
        try XCTUnwrap(descendants(try XCTUnwrap(window.contentView)).compactMap { $0 as? NSButton }.first { $0.title == title })
    }

    func testAccountServerCertificateIsVisibleOnTheAccountWindowAndCanReopen() throws {
        guard ProcessInfo.processInfo.environment["HARBOR_DATA_DIR"] != nil else { throw XCTSkip("Requires isolated account data") }
        let service = SyncService.shared, original = service.configuredServer
        guard service.state == .signedOut else { throw XCTSkip("Requires signed-out fixture") }
        // No network request or Keychain read is needed to exercise this route.
        XCTAssertTrue(service.configureServer("http://127.0.0.1:8787"))
        defer { _ = service.configureServer(original) }
        try fixture { parent in
            let page = AccountPage(frame: parent.contentView!.bounds); parent.contentView = page
            let email = try XCTUnwrap(descendants(page).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "account-email" })
            email.stringValue = "draft@example.invalid"
            for _ in 0..<2 {
                XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("openServerConfiguration"), to: page, from: nil))
                let configuration = try XCTUnwrap(parent.attachedSheet)
                defer { closeSheets(in: configuration); configuration.orderOut(nil) }
                try button(L("服务器证书"), in: configuration).performClick(nil)
                XCTAssertTrue(pump {
                    guard let next = parent.attachedSheet else { return false }
                    return next !== configuration && next.isVisible
                }, "The certificate must replace the old sheet on the account window")
                XCTAssertNil(configuration.sheetParent)
                XCTAssertNil(configuration.attachedSheet, "The certificate must never become a child of the closing configuration")
                let certificate = try XCTUnwrap(parent.attachedSheet)
                XCTAssertTrue(certificate !== configuration)
                XCTAssertTrue(certificate.sheetParent === parent)
                XCTAssertTrue(descendants(try XCTUnwrap(certificate.contentView)).compactMap { $0 as? NSTextField }.contains { $0.stringValue == L("服务器证书") })
                try button(L("完成"), in: certificate).performClick(nil)
                XCTAssertTrue(pump { parent.attachedSheet == nil })
                XCTAssertEqual(email.stringValue, "draft@example.invalid")
                XCTAssertEqual(service.configuredServer, "http://127.0.0.1:8787")
                XCTAssertFalse(service.isBusy)
            }
        }
    }

    func testFollowUpAlertWaitsForDetachAndCleanupAndIsPresentedOnlyOnce() throws {
        try fixture { parent in
            for accepted in [false, true] {
                let modal = HModal(title: "First sheet")
                modal.addFootBtn("Close", accept: false)
                var events: [String] = [], successors: [NSAlert] = []
                modal.present(kind: "handoff-source", in: parent) { value in
                    XCTAssertEqual(value, accepted); events.append("cleanup")
                }
                let original = try XCTUnwrap(parent.attachedSheet)
                defer { closeSheets(in: original); original.orderOut(nil) }
                modal.dismiss(accepted, afterDismiss: {
                    XCTAssertNil(original.sheetParent, "The after-dismiss callback must observe a detached sheet")
                    XCTAssertNil(parent.attachedSheet)
                    XCTAssertEqual(events, ["cleanup"])
                    events.append("follow-up")
                    let alert = NSAlert(); alert.messageText = "Follow-up fixture"; alert.addButton(withTitle: "Done")
                    successors.append(alert)
                    DialogRegistry.shared.present(alert: alert, kind: "handoff-successor", in: parent) { _ in events.append("closed") }
                })
                modal.dismiss(accepted, afterDismiss: { XCTFail("Duplicate dismissal must not run another continuation") })
                XCTAssertTrue(pump { successors.first?.window.sheetParent === parent && successors.first?.window.isVisible == true })
                XCTAssertEqual(events, ["cleanup", "follow-up"])
                let alert = try XCTUnwrap(successors.first)
                alert.buttons[0].performClick(nil)
                XCTAssertTrue(pump { parent.attachedSheet == nil && events.last == "closed" })
                XCTAssertNil(original.attachedSheet)
            }
        }
    }

    func testFollowUpCustomModalUsesTheSurvivingParentAfterAnApprovedDismissal() throws {
        try fixture { parent in
            let first = HModal(title: "First sheet"), next = HModal(title: "Second sheet")
            first.addFootBtn("Close", accept: false); next.addFootBtn("Close", accept: false)
            var allowed = false, replies = 0, handoffs = 0
            first.permitsDismissal = { _ in allowed }
            first.present(kind: "handoff-first", in: parent) { _ in replies += 1 }
            let original = try XCTUnwrap(parent.attachedSheet)
            defer { closeSheets(in: original); original.orderOut(nil) }
            first.dismiss(false, afterDismiss: { XCTFail("A rejected dismissal cannot launch another sheet") })
            XCTAssertTrue(parent.attachedSheet === original); XCTAssertEqual(replies, 0)
            allowed = true
            first.dismiss(false, afterDismiss: {
                handoffs += 1
                XCTAssertNil(original.sheetParent)
                next.present(kind: "handoff-next", in: parent) { _ in replies += 1 }
            })
            XCTAssertTrue(pump { next.window?.sheetParent === parent && next.window?.isVisible == true })
            XCTAssertEqual(replies, 1); XCTAssertEqual(handoffs, 1)
            next.cancelOperation(nil)
            XCTAssertTrue(pump { parent.attachedSheet == nil })
            XCTAssertEqual(replies, 2); XCTAssertNil(original.attachedSheet)
        }
    }
}
