import AppKit
import XCTest
@testable import Harbor

final class AssistViewportTests: XCTestCase {
    func testResizeKeepsAssistIntentSelectedTabAndLeafIdentities() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        let first = TermTab(title: "one", view: NSView())
        let second = TermTab(title: "two", view: NSView())
        let workspace = Workspace(seed: first)
        workspace.addPane(second)
        workspace.view.frame = window.contentView!.bounds
        workspace.view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(workspace.view)
        workspace.setAssist(true)
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(descendants)
        }
        let panel = try XCTUnwrap(descendants(workspace.view).compactMap { $0 as? AssistPanel }.first)
        let tab = try XCTUnwrap(descendants(panel).compactMap { $0 as? TBtn }
            .first { $0.accessibilityIdentifier() == "assist-tab-theme" })
        tab.performClick(nil)
        // AppKit can lazily create private button subviews on first layout;
        // compare the actual application controls that reload() would replace.
        func contentControls() -> [ObjectIdentifier] {
            descendants(panel).compactMap { $0 as? TBtn }.map(ObjectIdentifier.init)
        }
        let selectedContent = contentControls()
        let focusedLeaf = workspace.focusedLeaf
        for width: CGFloat in [900, 901, 640, 900, 1400] {
            window.setContentSize(NSSize(width: width, height: 480))
            for _ in 0..<4 { workspace.view.needsLayout = true; window.contentView!.layoutSubtreeIfNeeded() }
            XCTAssertEqual(window.contentView!.bounds.width, width, accuracy: 0.5)
            XCTAssertTrue(workspace.assistOn)
            XCTAssertEqual(workspace.assistVisible, width > 900)
            XCTAssertEqual(panel.isHidden, width <= 900)
            XCTAssertEqual(panel.superview!.bounds.width, width > 900 ? 250 : 0, accuracy: 0.5)
            XCTAssertEqual(contentControls(), selectedContent)
            XCTAssertTrue(workspace.pages[first.wsLeafId] === first)
            XCTAssertTrue(workspace.pages[second.wsLeafId] === second)
            XCTAssertTrue(workspace.focusedLeaf === focusedLeaf)
        }
        window.setContentSize(NSSize(width: 900, height: 480))
        workspace.setAssist(false)
        window.setContentSize(NSSize(width: 1400, height: 480))
        window.contentView!.layoutSubtreeIfNeeded()
        XCTAssertFalse(workspace.assistOn)
        XCTAssertFalse(workspace.assistVisible)
        XCTAssertTrue(panel.isHidden)
        withExtendedLifetime(window) {}
    }
}
