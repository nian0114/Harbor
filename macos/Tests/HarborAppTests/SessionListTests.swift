import AppKit
import XCTest
@testable import Harbor

final class SessionListTests: XCTestCase {
    func testPinnedTabsAreExcludedAndDuplicateNamesKeepSeparateIdentities() {
        let pinned = TermTab(title: "Vault", view: NSView())
        pinned.closable = false
        let first = TermTab(title: "same", view: NSView())
        let second = TermTab(title: "same", view: NSView())
        let entries = SessionListItem.collect([pinned, first, second])
        XCTAssertEqual(entries.map(\.id), [first.id, second.id])
        XCTAssertNotEqual(entries[0].id, entries[1].id)
        XCTAssertEqual(entries.map(\.title), ["same", "same"])
    }
    func testReorderAndRenameKeepTheActualTabIdentity() {
        let first = TermTab(title: "first", view: NSView())
        let second = TermTab(title: "second", view: NSView())
        first.title = "renamed"
        let entries = SessionListItem.collect([second, first])
        XCTAssertEqual(entries.map(\.id), [second.id, first.id])
        XCTAssertEqual(entries[1].title, "renamed")
    }
    func testActualPtyBusyAndEndedStateAndSharingMetadata() {
        let tab = TermTab(title: "local", view: NSView())
        let session = Session(shell: "/bin/cat", rows: 24, cols: 80, scrollback: 100)
        defer { session.close(); tab.session = nil }
        tab.session = session
        var entry = SessionListItem.collect([tab])[0]
        XCTAssertEqual(entry.state, .busy)
        tab.shareOn = true
        entry = SessionListItem.collect([tab])[0]
        XCTAssertTrue(entry.shared)
        session.close()
        entry = SessionListItem.collect([tab])[0]
        XCTAssertEqual(entry.state, .ended)
    }
}
