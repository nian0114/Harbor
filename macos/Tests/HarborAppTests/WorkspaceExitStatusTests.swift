import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceExitStatusTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
    private func awaitStatus(_ workspace: Workspace, containing text: String) {
        let rendered = expectation(for: NSPredicate { _, _ in
            self.descendants(workspace.view).compactMap { ($0 as? NSTextField)?.stringValue }
                .contains { $0.contains(text) }
        }, evaluatedWith: workspace.view)
        wait(for: [rendered], timeout: 2)
    }
    func testExitUsesWorkspaceStatusAndCallsCompletionOnce() {
        let terminal = TerminalView()
        let leaf = TermTab(title: "local", view: terminal)
        leaf.term = terminal
        let ws = Workspace(seed: leaf, metadataVisibility: { true })
        var completions: [Int32] = []
        leaf.onExit = { completions.append($0) }
        leaf.showExit(code: 7)
        leaf.showExit(code: 7)
        XCTAssertEqual(completions, [7])
        XCTAssertEqual(terminal.superview?.subviews.count, 2) // pane head + terminal, no exit overlay
        awaitStatus(ws, containing: L("● 会话已结束"))
        let labels = descendants(ws.view).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertTrue(labels.contains { $0.contains("7") })
        XCTAssertTrue(labels.contains(L("● 会话已结束")))
        XCTAssertTrue(leaf.wsDead)
    }
    func testSSHFailurePublishesItsFinalStateToWorkspace() {
        let leaf = SSHTab(hostId: nil, quickTarget: nil, window: nil, title: "failure fixture")
        let ws = Workspace(seed: leaf, metadataVisibility: { true })
        leaf.connFailed(leaf.conn, code: 0, title: "fixture failure", details: nil)
        awaitStatus(ws, containing: "● " + SessionListState.failed.label)
        let labels = descendants(ws.view).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertTrue(labels.contains("● " + SessionListState.failed.label))
    }
    func testPendingSessionIsNotReportedAsConnected() {
        let leaf = TermTab(title: "pending", view: NSView())
        let ws = Workspace(seed: leaf)
        let labels = descendants(ws.view).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertFalse(labels.contains(L("● 已连接")))
    }
}
