import AppKit
import XCTest
@testable import Harbor

final class VaultPageScrollLayoutTests: XCTestCase {
    func testActualVaultPagesDoNotReserveAnEmptyScrollbarGutter() throws {
        let frame = NSRect(x: 0, y: 0, width: 1200, height: 848)
        let pages: [NSView] = [KeychainPage(frame: frame), LogsPage(frame: frame),
            SnippetsPage(frame: frame), SharePage(frame: frame), ForwardPage(frame: frame),
            KnownPage(frame: frame), SessionsPage(frame: frame, owner: nil, entries: { [] })]
        for page in pages {
            let scroll = try XCTUnwrap(page.subviews.compactMap { $0 as? NSScrollView }.first)
            for width: CGFloat in [1200, 600, 1200] {
                page.setFrameSize(NSSize(width: width, height: 848))
                for _ in 0..<5 { page.needsLayout = true; page.layoutSubtreeIfNeeded() }
                XCTAssertEqual(scroll.contentSize.width, scroll.bounds.width, accuracy: 0.5,
                    "\(type(of: page)) should keep its complete content width")
                XCTAssertEqual(scroll.scrollerStyle, .overlay, "\(type(of: page)) must also avoid a gutter when content overflows")
                XCTAssertTrue(scroll.autohidesScrollers)
            }
        }
    }
}
