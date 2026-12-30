import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SftpConnectionPageTests: XCTestCase {
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    private func settle(_ view: NSView, until: () -> Bool = { true }) {
        let end = Date(timeIntervalSinceNow: 4)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            for _ in 0..<4 { view.layoutSubtreeIfNeeded() }
        } while !until() && Date() < end
    }
    private func mount(_ view: NSView, width: CGFloat = 1400, height: CGFloat = 700) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.frame = window.contentView!.bounds; view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(view); settle(view)
        return window
    }
    func testConnectionLogPlaceholderContentGrowthAndHideAreNotFixedHeight() throws {
        let page = SftpConnectionPage(); let window = mount(page, width: 700, height: 200); defer { window.close() }
        XCTAssertTrue(descendants(page.logCard).compactMap { $0 as? NSTextField }.contains { $0.stringValue == L("正在建立 SFTP 会话…") })
        page.append("resolve", error: false); page.append("TCP", error: false); page.append("handshake", error: false); settle(page)
        XCTAssertEqual(page.logCard.frame.width, page.contentSize.width)
        XCTAssertEqual(page.header.frame.width, page.contentSize.width)
        XCTAssertEqual(page.logCard.frame.minY - page.header.frame.maxY, 26)
        XCTAssertEqual(page.actions.frame.minY - page.logCard.frame.maxY, 18, accuracy: 0.01)
        XCTAssertEqual(page.actions.frame.width, 430)
        XCTAssertEqual(page.actions.frame.midX, page.contentSize.width / 2)
        XCTAssertEqual(page.logCard.frame.height, 30 + 3 * 22.8, accuracy: 0.01)
        XCTAssertEqual(page.header.frame.minY, 0); XCTAssertEqual(page.header.frame.height, 42)
        let original = page.actions.frame.minY
        page.setLogsHidden(true); settle(page); XCTAssertEqual(page.actions.frame.minY, 60)
        page.append(String(repeating: "long diagnostic ", count: 100), error: true)
        page.setLogsHidden(false); settle(page)
        XCTAssertGreaterThan(page.actions.frame.minY, original)
        page.content.scrollToVisible(page.actions.frame.integral)
        XCTAssertTrue(page.contentView.bounds.contains(page.actions.frame), "clip=\(page.contentView.bounds) actions=\(page.actions.frame)")
        let label = try XCTUnwrap(descendants(page.logCard).compactMap { $0 as? NSTextField }.last)
        XCTAssertEqual(label.font?.pointSize, 12); XCTAssertEqual(label.maximumNumberOfLines, 0)
        page.reset(); settle(page); XCTAssertEqual(page.lines, [])
    }
    func testConcurrentLocalOpensSinglePaneCloseRetryAndStaleCallbacksStayIndependent() throws {
        let view = SftpView(notifications:NotifyCenter(system:NoopSystemNotifier()))
        let window = mount(view); defer { view.teardown(); window.close() }
        let left = view.panes[0],right = view.panes[1]
        left.pick(nil); right.pick(nil)
        // Cancel before main-loop delivery of the left realpath callback.
        left.devCancel()
        settle(view) { right.state == .browse }
        XCTAssertEqual(left.state,.select); XCTAssertEqual(right.state,.browse)
        let rightFs = right.fs, generation = right.transferGeneration, directory = right.cwd
        left.pick(nil); settle(view) { left.state == .browse }
        XCTAssertTrue(right.fs === rightFs); XCTAssertEqual(right.transferGeneration,generation)
        let retry = try XCTUnwrap(descendants(left.container).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "sftp-retry-0" })
        retry.performClick(nil); settle(view) { left.state == .browse }
        XCTAssertTrue(left.isLocal); XCTAssertNil(left.connHostId)
        XCTAssertTrue(right.fs === rightFs); XCTAssertEqual(right.cwd,directory)
        let stale = ConnCtl(mode:.sftp,hostId:"stale-never-started",window:window)
        left.devCancel(); left.connFailed(stale,code:1,title:"late completion",details:nil)
        left.connDisconnected(stale)
        settle(view)
        XCTAssertEqual(left.state,.select); XCTAssertTrue(right.fs === rightFs)
        view.reset(); settle(view)
        XCTAssertTrue(view.panes.allSatisfy { $0.state == .select })
    }

}
