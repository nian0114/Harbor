import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceDefaultsTests: XCTestCase {
    private final class CloneLeaf: TermTab {
        override func wsClone() -> TermTab? { CloneLeaf(title: "clone", view: NSView()) }
    }
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
    func testPickerDefaultsFirstLeafAndManualSplitFocusesNewLeaf() throws {
        let first = CloneLeaf(title: "one", view: NSView())
        let second = CloneLeaf(title: "two", view: NSView())
        let tab = WsTab(leaves: [first, second])
        XCTAssertEqual(tab.title, L("工作区"))
        XCTAssertTrue(tab.ws.focusedLeaf === first)
        XCTAssertFalse(tab.ws.assistOn)
        tab.ws.setAssist(false)
        XCTAssertTrue(tab.ws.splitFocused(horizontal: false))
        XCTAssertFalse(tab.ws.focusedLeaf === first)
        XCTAssertFalse(tab.ws.focusedLeaf === second)
        XCTAssertFalse(tab.ws.assistOn)
        tab.ws.toggleFocusMode(); tab.ws.toggleFocusMode()
        XCTAssertFalse(tab.ws.assistOn)
    }
    func testRetiredChromeCannotAttachControlsOrChangeTheFocusedPane() {
        let first = CloneLeaf(title:"first",view:TerminalView())
        let second = CloneLeaf(title:"second",view:TerminalView())
        let tab = WsTab(leaves:[first,second]), ws = tab.ws
        let focused = ws.focusedLeaf
        ws.setAssist(true); ws.openFind(); ws.toggleFocusMode()
        XCTAssertTrue(ws.assistOn); XCTAssertFalse(ws.isFindOpen); XCTAssertFalse(ws.focusMode)
        XCTAssertTrue(descendants(ws.view).contains { $0.accessibilityIdentifier() == "assist-search" })
        ws.setAssist(false)
        XCTAssertTrue(ws.focusedLeaf === focused)
        XCTAssertFalse(descendants(ws.view).contains { ["ws-assist","ws-focus","ws-find","assist-search"].contains($0.accessibilityIdentifier()) })
    }
    func testRebuildMaintainsAllFourInsetsAndCollapsesHiddenReconnect() throws {
        let first = CloneLeaf(title: "one", view: NSView())
        let workspace = Workspace(seed: first)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        workspace.view.frame = window.contentView!.bounds
        workspace.view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(workspace.view)
        func checkInsets(_ expectedRootInset: CGFloat) {
            workspace.layoutNow()
            for leaf in workspace.leavesList {
                let box = leaf.view.superview!, margin = box.superview!
                XCTAssertEqual(box.frame.minX, 0, accuracy: 0.1)
                XCTAssertEqual(box.frame.minY, 0, accuracy: 0.1)
                XCTAssertEqual(margin.bounds.width - box.frame.maxX, 0, accuracy: 0.1)
                XCTAssertEqual(margin.bounds.height - box.frame.maxY, 0, accuracy: 0.1)
            }
            // The current layout puts6pt padding around the tree, not each
            // leaf; per-leaf6pt margins would recreate a12pt inner gap.
            if let tree = descendants(workspace.view).compactMap({ $0 as? NSSplitView }).first,
               let parent = tree.superview {
                XCTAssertEqual(tree.frame.minX,expectedRootInset,accuracy:0.1)
                XCTAssertEqual(tree.frame.minY,expectedRootInset,accuracy:0.1)
                XCTAssertEqual(parent.bounds.width-tree.frame.maxX,expectedRootInset,accuracy:0.1)
                XCTAssertEqual(parent.bounds.height-tree.frame.maxY,expectedRootInset,accuracy:0.1)
            } else { XCTAssertEqual(expectedRootInset,0) }
        }
        checkInsets(0)
        workspace.addPane(CloneLeaf(title: "two", view: NSView()))
        checkInsets(6)
        workspace.toggleFocusMode(); workspace.toggleFocusMode()
        window.setContentSize(NSSize(width: 1100, height: 700))
        checkInsets(6)
        let controls = descendants(workspace.view).compactMap { $0 as? WorkspacePaneAction }
        let reconnect = try XCTUnwrap(controls.first { $0.accessibilityIdentifier() == "pane-reconn" })
        XCTAssertTrue(reconnect.isHidden)
        XCTAssertTrue(reconnect.superview is NSStackView)
        XCTAssertTrue(workspace.closeLeaf(workspace.leavesList.last!.wsLeafId))
        checkInsets(0)
    }
}
