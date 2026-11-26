import XCTest
import AppKit
import CHarbor
@testable import Harbor

final class TerminalInputDeliveryTests: XCTestCase {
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
    func testChangedSelectionOrEndedPeerCancelsWholeDelivery() throws {
        let first = session(), second = session()
        defer { first.close(); second.close() }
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
