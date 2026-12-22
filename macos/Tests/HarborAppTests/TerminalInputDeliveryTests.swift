import XCTest
import AppKit
import CHarbor
import HarborKit
@testable import Harbor

final class TerminalInputDeliveryTests: XCTestCase {
    func testSnippetsPageKeepsOnlyTheLastSelectedTerminalSession() throws {
        let window = MainWindow(startServices: false)
        window.isReleasedWhenClosed = false
        let first = session(), second = session()
        defer { window.close(); first.close(); second.close() }
        guard waitForReady([first, second]) else { return }
        window.showSectionByName("snippets")
        XCTAssertNil(window.captureSnippetDelivery())
        let a = TermTab(title: "A", view: NSView())
        let b = TermTab(title: "B", view: NSView())
        a.session = first
        b.session = second
        window.tabs.append(contentsOf: [a, b])
        window.strip.tabs = window.tabs
        window.select(window.tabs.count - 1)
        window.select(window.tabs.count - 2)
        window.showSectionByName("snippets")
        let delivery = try XCTUnwrap(window.captureSnippetDelivery())
        XCTAssertEqual(delivery.scope.contexts.map(\.pane), [a.wsLeafId])
        XCTAssertTrue(delivery.valid)
        window.select(window.tabs.count - 1)
        window.showSectionByName("snippets")
        XCTAssertFalse(delivery.valid)
        let next = try XCTUnwrap(window.captureSnippetDelivery())
        XCTAssertEqual(next.scope.contexts.map(\.pane), [b.wsLeafId])
        b.session = nil
        b.session = second
        XCTAssertFalse(next.valid)
        XCTAssertNil(window.captureSnippetDelivery())
    }

    func testSessionChangesNotifyWorkspaceObserverWithNewIdentity() {
        let leaf = TermTab(title: "fixture", view: NSView())
        let first = session(), second = session()
        defer { first.close(); second.close() }
        var observed: [UUID?] = []
        leaf.onChange = { observed.append(leaf.session?.inputIdentity) }
        leaf.session = first
        XCTAssertEqual(observed.last!, first.inputIdentity)
        let revision = leaf.sessionRevision
        leaf.session = second
        XCTAssertEqual(observed.last!, second.inputIdentity)
        XCTAssertGreaterThan(leaf.sessionRevision, revision)
        leaf.session = nil
        XCTAssertNil(observed.last!)
        leaf.onChange = nil
    }
    private func session() -> Session {
        Session(shell: "/bin/cat", rows: 24, cols: 80, scrollback: 100)
    }
    /// Authorization intentionally rejects a changing foreground/revision.
    /// Prove cat has read and echoed a complete line before capturing its scope.
    private func waitForReady(_ sessions: [Session]) -> Bool {
        let marker = "scope-fixture-ready"
        for session in sessions {
            let line = marker + "\n"
            line.withCString { hb_session_write(session.sess, $0, line.utf8.count) }
        }
        let panes = sessions.map { _ in UUID() }
        let ready = expectation(description: "cat fixtures have stable input contexts")
        let deadline = Date().addingTimeInterval(3)
        var previous: [TerminalInputContext] = []
        var samples = 0, success = false
        func poll() {
            let current = zip(sessions, panes).map { $0.inputContext(pane: $1) }
            let echoed = sessions.allSatisfy { screen($0).components(separatedBy: marker).count >= 3 }
            if echoed && current.allSatisfy({ $0.state == .busy }) && current == previous { samples += 1 }
            else { samples = 0 }
            previous = current
            if samples >= 2 { success = true; ready.fulfill() }
            else if Date() >= deadline { ready.fulfill() }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: poll) }
        }
        poll()
        wait(for: [ready], timeout: 4)
        XCTAssertTrue(success, "PTY fixtures never reached stable busy input contexts")
        return success
    }
    func testChangedSelectionOrEndedPeerCancelsWholeDelivery() throws {
        let first = session(), second = session()
        defer { first.close(); second.close() }
        guard waitForReady([first, second]) else { return }
        var current = true
        let delivery = try XCTUnwrap(TerminalInputDelivery(
            panes: [(UUID(), first), (UUID(), second)], isCurrent: { current }))
        XCTAssertTrue(delivery.valid)
        current = false
        XCTAssertFalse(delivery.deliver("must-not-send", run: false))
        current = true
        second.close()
        XCTAssertFalse(delivery.deliver("must-not-send", run: false))
        XCTAssertFalse(screen(first).contains("must-not-send"))
    }
    func testDeliveryUsesCapturedSessionsOnceAndPreservesPasteDefault() throws {
        let first = session(), second = session()
        defer { first.close(); second.close() }
        guard waitForReady([first, second]) else { return }
        let delivery = try XCTUnwrap(TerminalInputDelivery(
            panes: [(UUID(), first), (UUID(), second)], isCurrent: { true }))
        XCTAssertTrue(delivery.scope.needsConfirmation) // cat is a busy program
        XCTAssertTrue(delivery.deliver("paste-marker", run: false))
        XCTAssertFalse(delivery.deliver("duplicate-marker", run: true))
        for session in [first, second] {
            let received = expectation(description: "PTY receives paste without newline")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                XCTAssertTrue(self.screen(session).contains("paste-marker"))
                XCTAssertFalse(self.screen(session).contains("duplicate-marker"))
                received.fulfill()
            }
            wait(for: [received], timeout: 3)
        }
    }
    private func screen(_ session: Session) -> String {
        guard let vt = session.vt else { return "" }
        let text = hb_vt_get_text(vt, 0, 0, 23, 79, false)
        defer { free(text) }
        return text.map { String(cString: $0) } ?? ""
    }
}
