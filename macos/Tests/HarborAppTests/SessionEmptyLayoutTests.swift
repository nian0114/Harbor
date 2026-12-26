import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SessionEmptyLayoutTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func settle(_ view: NSView) {
        for _ in 0..<5 { view.needsLayout = true; view.layoutSubtreeIfNeeded() }
    }
    func testSessionCommandsShareOneSeamAndKeepIndependentActions() throws {
        let page = SessionsPage(frame: NSRect(x: 0, y: 0, width: 1200, height: 848), owner: nil, entries: { [] })
        let buttons = page.subviews.compactMap { $0 as? HBtn }
        let local = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier() == "sessions-new-local" })
        let workspace = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier() == "sessions-new-workspace" })
        XCTAssertNotNil(local.onTap)
        XCTAssertNotNil(workspace.onTap)
        for width: CGFloat in [1200, 440, 1200] {
            page.setFrameSize(NSSize(width: width, height: 500))
            settle(page)
            XCTAssertEqual(local.frame.origin, NSPoint(x: 18, y: 12))
            XCTAssertEqual(local.frame.width, local.paddedContentSize.width, accuracy: 0.01)
            XCTAssertEqual(workspace.frame.minX, local.frame.maxX + 1, accuracy: 0.01)
            let seam = NSRect(x: local.frame.maxX, y: 12, width: 1, height: local.frame.height)
            XCTAssertTrue(page.subviews.contains { $0.frame == seam && $0.layer?.hbBg == "lineStrong" })
            XCTAssertEqual(workspace.frame.minY, local.frame.minY)
            XCTAssertEqual(workspace.frame.height, local.frame.height)
            let content = workspace.measuredTextSize.width + workspace.contentIconSize + 6
            XCTAssertEqual(workspace.frame.width, content + 16, accuracy: 0.02)
            XCTAssertLessThanOrEqual(workspace.frame.maxX, width - 18)
        }
        var taps: [String] = []
        local.onTap = { taps.append("local") }
        workspace.onTap = { taps.append("workspace") }
        local.performClick(nil)
        workspace.performClick(nil)
        XCTAssertEqual(taps, ["local", "workspace"])
    }

    func testActualSessionsEmptyUsesInlinePaddingAndKeepsAllContentInTheScrollDocument() throws {
        let page = SessionsPage(frame: NSRect(x: 0, y: 0, width: 1200, height: 848), owner: nil, entries: { [] })
        settle(page)
        let empty = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "sessions-empty" })
        let tile = try XCTUnwrap(descendants(empty).first { $0.accessibilityIdentifier() == "empty-state-tile" })
        let subtitle = try XCTUnwrap(descendants(empty).compactMap { $0 as? NSTextField }
            .first { $0.accessibilityIdentifier() == "empty-state-subtitle" })
        XCTAssertEqual(subtitle.stringValue, L("在主机页双击主机建立连接，或新建本地终端 / 工作区分屏。"))
        let scroll = try XCTUnwrap(empty.enclosingScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        // Stress actual wrapping without replacing the production label/view.
        subtitle.stringValue = String(repeating: "Connect from Hosts or create a Local terminal and Workspace. ", count: 12)
        for size in [NSSize(width: 1200, height: 848), NSSize(width: 440, height: 368), NSSize(width: 1200, height: 848)] {
            page.setFrameSize(size); settle(page)
            XCTAssertTrue(descendants(page).contains { $0 === empty })
            XCTAssertEqual(empty.frame.minY, 0, accuracy: 0.5)
            XCTAssertEqual(empty.frame.width, scroll.contentSize.width - 36, accuracy: 0.5)
            XCTAssertEqual(tile.frame.minY, 40, accuracy: 0.5)
            let text = subtitle.alignmentRect(forFrame: subtitle.frame)
            XCTAssertEqual(empty.bounds.height - text.maxY, 40, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(document.frame.height, empty.frame.maxY + 20 - 0.5)
            XCTAssertLessThanOrEqual(text.width, 380)
            XCTAssertTrue(subtitle.stringValue.hasPrefix("Connect from Hosts"))
        }
    }
}
