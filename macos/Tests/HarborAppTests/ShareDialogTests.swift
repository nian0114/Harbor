import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ShareDialogTests: XCTestCase {
    private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    func testOffDialogKeepsBlueHintHidesPermissionsAndOnlyClosesOnDone() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let session = Session(shell: "/bin/sh", rows: 24, cols: 80, scrollback: 100)
        defer { session.close(); session.free_(); window.close() }
        let dialog = ShareDialog.present(sess: session, title: "Local", host: "localhost", in: window)
        let root = try XCTUnwrap(dialog.modal)
        for _ in 0..<4 { root.layoutSubtreeIfNeeded() }
        let all = views(root)
        let toggle = try XCTUnwrap(all.first { $0.accessibilityIdentifier() == "share-enable" } as? VSwitch)
        XCTAssertFalse(toggle.isOn)
        XCTAssertFalse(toggle.isEnabled)
        XCTAssertFalse(toggle.accessibilityPerformPress())
        let hint = try XCTUnwrap(all.first { $0.accessibilityIdentifier() == "share-lifecycle-hint" })
        XCTAssertFalse(hint.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(hint.layer?.borderWidth, 1)
        XCTAssertTrue(all.first { $0.accessibilityIdentifier() == "share-mode-row" }!.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(all.first { $0.accessibilityIdentifier() == "share-stop" }!.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(all.contains { $0.accessibilityIdentifier() == "modal-close" })
        let done = try XCTUnwrap(all.first { $0.accessibilityIdentifier() == "share-done" } as? NSButton)
        XCTAssertEqual(done.keyEquivalent, "\r")
        XCTAssertNil(ShareService.shared.shareForSession(session))
        done.performClick(nil)
        XCTAssertNil(ShareService.shared.shareForSession(session))
        for _ in 0..<10 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        let dialogs = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(DialogRegistry.shared.json.utf8)) as? [[String: Any]])
        XCTAssertFalse(dialogs.contains { $0["kind"] as? String == "share" })
    }
}
