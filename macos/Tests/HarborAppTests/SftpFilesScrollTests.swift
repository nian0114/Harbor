import AppKit
import XCTest
@testable import Harbor

final class SftpFilesScrollTests: AppControllerTestCase {
    func testPreferredStyleChangesKeepLastColumnReachable() throws {
        let view = SftpView(frame: NSRect(x: 0, y: 0, width: 1400, height: 600))
        let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { view.teardown(); window.close() }
        view.panes[0].pick(nil)
        func findScroll(_ node: NSView) -> SftpFilesScroll? {
            if node.accessibilityIdentifier() == "sftp-files-scroll-0" { return node as? SftpFilesScroll }
            return node.subviews.lazy.compactMap(findScroll).first
        }
        let scroll = try XCTUnwrap(findScroll(view))
        let table = try XCTUnwrap(scroll.documentView as? SftpTable)
        for width: CGFloat in [640, 1400, 640, 1400] {
            scroll.scrollerStyle = .legacy
            window.setContentSize(NSSize(width: width, height: 600))
            window.layoutIfNeeded()
            XCTAssertEqual(scroll.scrollerStyle, .overlay)
            XCTAssertEqual(scroll.contentSize.width, scroll.bounds.width, accuracy: 0.5)
            if width == 640 {
                XCTAssertGreaterThan(table.frame.width, scroll.contentSize.width)
                table.scrollColumnToVisible(table.numberOfColumns - 1)
                XCTAssertEqual(scroll.contentView.bounds.maxX, table.frame.maxX, accuracy: 0.5)
            } else {
                XCTAssertEqual(table.frame.width, scroll.contentSize.width, accuracy: 0.5)
            }
        }
    }
}
