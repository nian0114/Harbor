import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SessionEndingActionTests: XCTestCase {
    private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    private func window(_ view: NSView) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 400),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = view
        return w
    }
    func testPinnedTerminalExitActionFitsAndRestartsTheRealSession() throws {
        let tab = TermTab.local(rows: 24, cols: 80)
        let w = window(tab.view)
        defer { tab.kill(); w.close() }
        var exits = 0; tab.onExit = { _ in exits += 1 }
        tab.showExit(code: 7); tab.showExit(code: 7)
        for _ in 0..<4 { tab.view.layoutSubtreeIfNeeded() }
        XCTAssertEqual(exits, 1)
        let b = try XCTUnwrap(views(tab.view).first { $0.accessibilityIdentifier() == "term-restart" } as? HBtn)
        XCTAssertEqual(b.bounds.height, 32, accuracy: 0.5)
        let bar = try XCTUnwrap(b.superview)
        XCTAssertTrue(bar.bounds.insetBy(dx: 0, dy: 8).contains(b.frame))
        b.performClick(nil)
        XCTAssertNil(tab.terminalExitCode)
        XCTAssertFalse(views(tab.view).contains { $0.accessibilityIdentifier() == "term-restart" })
        XCTAssertTrue(tab.running)
    }
    func testSignedOutShareUsesSharedActionAndDismissesWithoutStartingShare() throws {
        let w = window(NSView())
        let session = Session(shell: "/bin/sh", rows: 24, cols: 80, scrollback: 100)
        defer { session.close(); session.free_(); w.close() }
        let d = ShareDialog.present(sess: session, title: "local", host: "localhost", in: w)
        defer { d.modal.dismiss(false) }
        for _ in 0..<4 { d.modal.layoutSubtreeIfNeeded() }
        let b = try XCTUnwrap(views(d.modal).first { $0.accessibilityIdentifier() == "share-goto-account" } as? HBtn)
        XCTAssertFalse(b.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(b.bounds.height, 32, accuracy: 0.5)
        b.performClick(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        XCTAssertNil(w.attachedSheet)
        XCTAssertNil(ShareService.shared.shareForSession(session))
    }
    func testDesktopFailureAndReconnectActionsUseSharedGeometry() throws {
        let tab = DesktopTab(hostId: UUID().uuidString, title: "Missing host")
        let w = window(tab.view)
        defer { tab.kill(); w.close() }
        for _ in 0..<4 { tab.view.layoutSubtreeIfNeeded() }
        for id in ["rd-retry", "rd-edit-host", "rd-close", "rd-reconnect", "rd-disc-close"] {
            let b = try XCTUnwrap(views(tab.view).first { $0.accessibilityIdentifier() == id } as? HBtn, id)
            XCTAssertEqual(b.bounds.height, 32, accuracy: 0.5, id)
            if id == "rd-reconnect" { XCTAssertEqual(b.keyEquivalent, "\r") }
        }
    }
    func testDesktopLongFailureRemainsScrollableWithoutTruncatingDetails() throws {
        let tab = DesktopTab(hostId: UUID().uuidString, title: "Missing host")
        let w = window(tab.view)
        defer { tab.kill(); w.close() }
        let fields = views(tab.view).compactMap { $0 as? NSTextField }
        let detail = try XCTUnwrap(fields.first { $0.accessibilityIdentifier() == "rd-err-details" })
        let log = try XCTUnwrap(fields.first { $0.accessibilityIdentifier() == "rd-stage-log" })
        let long = Array(repeating: "Connection diagnostic fixture", count: 24).joined(separator: "\n")
        detail.stringValue = long; log.stringValue = long
        for _ in 0..<6 { tab.view.layoutSubtreeIfNeeded() }
        let scroll = try XCTUnwrap(log.enclosingScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(document.bounds.height, scroll.contentSize.height)
        XCTAssertGreaterThan(detail.bounds.height, 300)
        let close = try XCTUnwrap(views(tab.view).first { $0.accessibilityIdentifier() == "rd-close" })
        close.scrollToVisible(close.bounds)
        for _ in 0..<3 { tab.view.layoutSubtreeIfNeeded() }
        XCTAssertTrue(close.visibleRect.height >= 31)
        XCTAssertLessThan(detail.convert(detail.bounds, to: document).maxY,
                          close.convert(close.bounds, to: document).minY)
    }
}
