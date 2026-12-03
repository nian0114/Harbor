import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SftpPaneFlexTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    func testPanesShareContentWidthAndReserveOnlyOneDividerAcrossStatesAndSizes() throws {
        let view = SftpView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view
        defer { view.teardown(); window.close() }
        let dividers = all(view).filter { $0.accessibilityIdentifier() == "sftp-divider" }
        let divider = try XCTUnwrap(dividers.first)
        XCTAssertEqual(dividers.count, 1)
        let states: [(SftpPane.State, SftpPane.State)] = [(.select, .select), (.conn, .select), (.select, .conn), (.browse, .browse)]
        for (left, right) in states {
            view.panes[0].setState(left); view.panes[1].setState(right)
            for size in [NSSize(width: 1400, height: 900), NSSize(width: 640, height: 300), NSSize(width: 901, height: 480)] {
                window.setContentSize(size)
                for _ in 0..<6 { view.layoutSubtreeIfNeeded() }
                let a = view.panes[0].container.convert(view.panes[0].container.bounds, to: view)
                let b = view.panes[1].container.convert(view.panes[1].container.bounds, to: view)
                let line = divider.convert(divider.bounds, to: view)
                let expected = (size.width - 1) / 2
                XCTAssertEqual(a.width, expected, accuracy: 0.001)
                XCTAssertEqual(b.width, expected, accuracy: 0.001)
                XCTAssertEqual(a.minX, 0); XCTAssertEqual(a.maxX, line.minX)
                XCTAssertEqual(line.width, 1); XCTAssertEqual(line.maxX, b.minX)
                XCTAssertEqual(b.maxX, size.width)
                XCTAssertEqual(a.height, size.height); XCTAssertEqual(b.height, size.height)
                XCTAssertEqual(view.bounds.size, size)
            }
        }
    }
}
