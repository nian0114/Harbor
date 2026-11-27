import AppKit
import XCTest
@testable import Harbor

final class WorkspaceExitStatusTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
    func testExitUsesWorkspaceStatusAndCallsCompletionOnce() {
        let terminal = TerminalView()
        let leaf = TermTab(title: "local", view: terminal)
        leaf.term = terminal
        let ws = Workspace(seed: leaf)
        var completions: [Int32] = []
        leaf.onExit = { completions.append($0) }
        leaf.showExit(code: 7)
        leaf.showExit(code: 7)
        XCTAssertEqual(completions, [7])
        XCTAssertEqual(terminal.superview?.subviews.count, 2) // pane head + terminal, no exit overlay
        let labels = descendants(ws.view).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertTrue(labels.contains { $0.contains("7") })
        XCTAssertTrue(labels.contains { $0.contains("会话已结束") })
        XCTAssertTrue(leaf.wsDead)
    }
    func testPendingSessionIsNotReportedAsConnected() {
        let leaf = TermTab(title: "pending", view: NSView())
        let ws = Workspace(seed: leaf)
        let labels = descendants(ws.view).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertFalse(labels.contains("● 已连接"))
    }
}
