import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceEntranceTests: XCTestCase {
    private final class IdleLeaf: TermTab { override func startSession() {} }
    private func leaves(_ count: Int) -> [TermTab] {
        (0..<count).map { IdleLeaf(title: "fixture-\($0)", view: NSView()) }
    }
    private func mount(_ tab: WsTab) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = tab.view
        window.alphaValue=0;window.orderBack(nil);tab.ws.layoutNow();return window
    }
    func testExplicitWorkspaceEntranceUsesEveryPaneIndexWithoutChangingModelGeometry() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("System Reduce Motion disables scene animation") }
        let reduced = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = reduced }
        let tab = WsTab(leaves: leaves(6)), window = mount(tab)
        defer { tab.ws.killAll(); window.close() }
        let panes = try tab.ws.leavesList.map { try XCTUnwrap($0.view.superview as? WorkspacePaneView) }
        let frames = panes.map(\.frame)
        tab.ws.startPaneEntrance()
        for (index, pane) in panes.enumerated() {
            let outer = try XCTUnwrap(pane.layer?.animation(forKey: "harbor-entrance") as? CAAnimationGroup)
            let delay = Double(index) * 0.07
            let phase = index == 0 ? outer : try XCTUnwrap(outer.animations?.first as? CAAnimationGroup)
            XCTAssertEqual(outer.duration, 0.38 + delay, accuracy: 0.000001)
            XCTAssertEqual(phase.beginTime, delay, accuracy: 0.000001)
            XCTAssertEqual(phase.duration, 0.38)
            let opacity = try XCTUnwrap(phase.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == "opacity" })
            XCTAssertEqual(opacity.fromValue as? Float, 0); XCTAssertEqual(opacity.toValue as? Int, 1)
            let movement = try XCTUnwrap(phase.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == "transform" })
            let transform = try XCTUnwrap(movement.fromValue as? NSValue).caTransform3DValue
            XCTAssertEqual(transform.m11, 0.995); XCTAssertEqual(transform.m22, 0.995)
            let compensation = (0.5 - (pane.layer?.anchorPoint.y ?? 0)) * pane.bounds.height * (1 - 0.995)
            XCTAssertEqual(transform.m42, compensation + (pane.isFlipped ? 8 : -8), accuracy: 0.000001)
            var first: [Float] = [0,0], second: [Float] = [0,0]
            phase.timingFunction?.getControlPoint(at: 1, values: &first); phase.timingFunction?.getControlPoint(at: 2, values: &second)
            XCTAssertEqual(first, [0.22,1]); XCTAssertEqual(second, [0.36,1])
            XCTAssertEqual(pane.frame, frames[index]); XCTAssertEqual(pane.layer?.opacity, 1)
        }
    }

    func testOrdinarySplitGridDockReplacementAndRemovalDoNotReplayPaneEntrance() throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { throw XCTSkip("System Reduce Motion disables scene animation") }
        let reduced = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = reduced }
        let tab = WsTab(leaves: leaves(2)), window = mount(tab), workspace = tab.ws
        defer { workspace.killAll(); window.close() }
        workspace.startPaneEntrance(); ViewEntrance.cancel(in: tab.view)
        func check(_ operation: String, file: StaticString = #filePath, line: UInt = #line) {
            workspace.layoutNow()
            for leaf in workspace.leavesList {
                XCTAssertNil(leaf.view.superview?.layer?.animation(forKey: "harbor-entrance"), operation, file: file, line: line)
            }
        }
        let retained = workspace.leavesList.map { ($0, $0.view.superview) }
        XCTAssertTrue(workspace.splitFocused(horizontal: true)); check("split")
        for (leaf, pane) in retained { XCTAssertTrue(leaf.view.superview === pane) }
        workspace.gridPreset(); XCTAssertEqual(workspace.paneCount, 4); check("grid")
        let first = try XCTUnwrap(workspace.leavesList.first?.wsLeafId), last = try XCTUnwrap(workspace.leavesList.last?.wsLeafId)
        XCTAssertTrue(workspace.dockPane(first, beside: last, zone: .right)); check("dock")
        XCTAssertTrue(workspace.closeLeaf(last)); check("close")
        let moved = try XCTUnwrap(workspace.takePane(first)); check("take")
        XCTAssertTrue(workspace.insertPane(moved, beside: try XCTUnwrap(workspace.leavesList.first?.wsLeafId), zone: .bottom)); check("insert")
        let picker = try XCTUnwrap(workspace.leavesList.compactMap { $0 as? WorkspacePickerTab }.first)
        workspace.replacePicker(picker, with: IdleLeaf(title: "replacement", view: NSView())); check("replace")
    }
}
