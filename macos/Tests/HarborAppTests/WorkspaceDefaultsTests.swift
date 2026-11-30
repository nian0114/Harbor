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
        XCTAssertFalse(ws.assistOn); XCTAssertFalse(ws.isFindOpen); XCTAssertFalse(ws.focusMode)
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
