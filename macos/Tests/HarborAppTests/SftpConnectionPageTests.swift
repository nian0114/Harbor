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
        XCTAssertEqual(page.logCard.frame.size, NSSize(width: 430, height: 110))
        XCTAssertEqual(page.header.frame.minY, 40); XCTAssertEqual(page.header.frame.height, 38)
        let original = page.actions.frame.minY
        page.setLogsHidden(true); settle(page); XCTAssertEqual(page.actions.frame.minY, 96)
        page.append(String(repeating: "long diagnostic ", count: 100), error: true)
        page.setLogsHidden(false); settle(page)
        XCTAssertGreaterThan(page.actions.frame.minY, original)
        page.content.scrollToVisible(page.actions.frame)
        XCTAssertTrue(page.contentView.bounds.contains(page.actions.frame))
        let label = try XCTUnwrap(descendants(page.logCard).compactMap { $0 as? NSTextField }.last)
        XCTAssertEqual(label.font?.pointSize, 13); XCTAssertEqual(label.maximumNumberOfLines, 0)
        page.reset(); settle(page); XCTAssertEqual(page.lines, [])
    }
}
