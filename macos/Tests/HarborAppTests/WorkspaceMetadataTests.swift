import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceMetadataTests: XCTestCase {
    private func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06)) }
    func testTitleBurstPublishesOneWorkspaceAndTabStripUpdateWithLatestModel() {
        let leaf = TermTab(title: "Shell", view: NSView())
        let tab = WsTab(leaf: leaf, metadataVisibility: { true })
        let strip = TabStrip(frame: NSRect(x: 0, y: 0, width: 900, height: 52))
        strip.tabs = [tab]; strip.layoutSubtreeIfNeeded()
        tab.onChange = { strip.scheduleMetadataRefresh() }
        let presentations = tab.ws.metadataPresentationCount
        let publications = strip.metadataPublicationCount
        for index in 0..<500 { leaf.title = "OSC title \(index)" }
        XCTAssertEqual(tab.title, "OSC title 499", "Model state must be available before the UI turn")
        XCTAssertEqual(tab.ws.metadataPresentationCount, presentations)
        XCTAssertEqual(strip.metadataPublicationCount, publications)
        settle()
        XCTAssertEqual(tab.ws.metadataPresentationCount, presentations + 1)
        XCTAssertEqual(strip.metadataPublicationCount, publications + 1)
        let current = tab.ws.metadataPresentationCount
        for _ in 0..<500 { leaf.title = "OSC title 499" }
        settle(); XCTAssertEqual(tab.ws.metadataPresentationCount, current)
        XCTAssertEqual(strip.metadataPublicationCount, publications + 1)
    }
    func testHiddenWorkspaceDefersPresentationButKeepsItsTitleCurrent() {
        var visible = true
        let leaf = TermTab(title: "Shell", view: NSView())
        let tab = WsTab(leaf: leaf, metadataVisibility: { visible })
        let presentations = tab.ws.metadataPresentationCount
        visible = false; tab.view.isHidden = true
        for index in 0..<500 { leaf.title = "background \(index)" }
        settle()
        XCTAssertEqual(tab.title, "background 499")
        XCTAssertEqual(tab.ws.metadataPresentationCount, presentations)
        visible = true; tab.view.isHidden = false
        settle(); XCTAssertEqual(tab.ws.metadataPresentationCount, presentations + 1)
    }
    func testBadgeAndBackgroundShareSummaryRemainSynchronousAndAggregateAllPanes() {
        let first = TermTab(title: "First", view: NSView()), second = TermTab(title: "Second", view: NSView())
        let tab = WsTab(leaf: first, metadataVisibility: { true })
        tab.ws.addPane(second, horizontal: true)
        tab.ws.focus(tab.ws.model.leaves.first!, grab: false)
        var publications = 0; tab.onChange = { publications += 1 }
        first.watchBadge = "pending"
        XCTAssertEqual(tab.badgeGlyph?.0, "●")
        let before = publications
        second.watchBadge = "err"
        XCTAssertEqual(tab.badgeGlyph?.0, "×"); XCTAssertEqual(publications, before + 1)
        second.shareOn = true
        XCTAssertTrue(tab.shareOn, "An unfocused shared pane still sets the Tab's aggregate dot")
        tab.syncFromWorkspace(); XCTAssertTrue(tab.shareOn)
        let shared = publications
        for _ in 0..<100 { second.shareOn = true; tab.syncFromWorkspace() }
        XCTAssertEqual(publications, shared)
        second.shareOn = false; XCTAssertFalse(tab.shareOn)
    }
    func testSessionAndTerminalIdentityAreSynchronizedBeforeDeferredRendering() {
        let leaf = TermTab(title: "Shell", view: NSView())
        let tab = WsTab(leaf: leaf, metadataVisibility: { false })
        let session = Session(shell: "/bin/cat", rows: 24, cols: 80, scrollback: 100)
        defer { leaf.session = nil; session.free_() }
        let terminal = TerminalView(); leaf.term = terminal
        leaf.session = session
        XCTAssertTrue(tab.session === session); XCTAssertTrue(tab.term === terminal)
        let revision = tab.sessionRevision
        for index in 0..<500 { leaf.title = "title \(index)" }
        XCTAssertEqual(tab.sessionRevision, revision)
        leaf.session = nil
        XCTAssertNil(tab.session); XCTAssertGreaterThan(tab.sessionRevision, revision)
    }
}
