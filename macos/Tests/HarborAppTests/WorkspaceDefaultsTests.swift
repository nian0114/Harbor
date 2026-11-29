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
        XCTAssertTrue(tab.ws.assistOn)
        tab.ws.setAssist(false)
        XCTAssertTrue(tab.ws.splitFocused(horizontal: false))
        XCTAssertFalse(tab.ws.focusedLeaf === first)
        XCTAssertFalse(tab.ws.focusedLeaf === second)
        XCTAssertFalse(tab.ws.assistOn)
        tab.ws.toggleFocusMode(); tab.ws.toggleFocusMode()
        XCTAssertFalse(tab.ws.assistOn)
    }
    func testAssistAndFocusActionsReturnKeyboardToCurrentPane() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let leaves = (0..<2).map { index -> TermTab in
            let terminal = TerminalView()
            let leaf = TermTab(title: "leaf-\(index)", view: terminal)
            leaf.term = terminal
            return leaf
        }
        let tab = WsTab(leaves: leaves), ws = tab.ws
        ws.view.frame = window.contentView!.bounds
        window.contentView!.addSubview(ws.view)
        ws.layoutNow()
        let searchCard = try XCTUnwrap(descendants(ws.view).first { $0.accessibilityIdentifier() == "assist-search" })
        XCTAssertEqual(searchCard.bounds.width, 225, accuracy: 0.1)
        ws.openFind()
        XCTAssertTrue(window.firstResponder is NSTextView)
        ws.toggleAssist()
        XCTAssertTrue(window.firstResponder === leaves[0].term)
        ws.toggleAssist()
        let theme = try XCTUnwrap(descendants(ws.view).compactMap { $0 as? TBtn }
            .first { $0.accessibilityIdentifier() == "assist-tab-theme" })
        ws.openFind(); theme.performClick(nil)
        XCTAssertTrue(window.firstResponder === leaves[0].term)
        ws.focus(ws.leafById(leaves[1].wsLeafId)!, grab: true)
        ws.openFind()
        ws.toggleFocusMode()
        XCTAssertTrue(window.firstResponder === leaves[1].term)
        ws.toggleFocusMode()
        let search = try XCTUnwrap(descendants(ws.view).first { $0.accessibilityIdentifier() == "assist-search" })
        XCTAssertFalse(search.isHidden)
        // Search intentionally owns text input until an explicit return action.
        ws.openFind()
        XCTAssertTrue(window.firstResponder is NSTextView)
        XCTAssertTrue(ws.isFindOpen)
        ws.closeFind()
        XCTAssertTrue(window.firstResponder === leaves[1].term)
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
        func checkInsets(_ expected: CGFloat) {
            workspace.layoutNow()
            for leaf in workspace.leavesList {
                let box = leaf.view.superview!, margin = box.superview!
                XCTAssertEqual(box.frame.minX, expected, accuracy: 0.1)
                XCTAssertEqual(box.frame.minY, expected, accuracy: 0.1)
                XCTAssertEqual(margin.bounds.width - box.frame.maxX, expected, accuracy: 0.1)
                XCTAssertEqual(margin.bounds.height - box.frame.maxY, expected, accuracy: 0.1)
            }
        }
        checkInsets(0)
        workspace.addPane(CloneLeaf(title: "two", view: NSView()))
        checkInsets(6)
        workspace.toggleFocusMode(); workspace.toggleFocusMode()
        window.setContentSize(NSSize(width: 1100, height: 700))
        checkInsets(6)
        let controls = descendants(workspace.view).compactMap { $0 as? TBtn }
        let reconnect = try XCTUnwrap(controls.first { $0.accessibilityIdentifier() == "pane-reconn" })
        XCTAssertTrue(reconnect.isHidden)
        XCTAssertTrue(reconnect.superview is NSStackView)
        XCTAssertTrue(workspace.closeLeaf(workspace.leavesList.last!.wsLeafId))
        checkInsets(0)
    }
}
