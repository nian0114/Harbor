import AppKit
import XCTest
@testable import Harbor

final class MenuContentInsetTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    func testTallMenuKeepsItsOwnPaddingInsideFullSizeWindowTitlebar() throws {
        let reduce = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = true
        defer { ViewEntrance.devReduceMotion = reduce }
        for size in [NSSize(width: 640, height: 420), NSSize(width: 1400, height: 900)] {
            let window = MainWindow(); window.isReleasedWhenClosed = false; window.setContentSize(size)
            defer { VMenu.close(); window.close() }
            let root = try XCTUnwrap(window.contentView)
            let anchor = NSView(frame: NSRect(x: 30, y: 24, width: 32, height: 32))
            root.addSubview(anchor)
            VMenu.show(anchor: anchor, entries: (0..<40).map { VMenuEntry("Entry \($0)") })
            root.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            root.layoutSubtreeIfNeeded()
            let panel = try XCTUnwrap(root.subviews.compactMap { $0 as? VMenuPanel }.first)
            let scroll = try XCTUnwrap(all(panel).compactMap { $0 as? NSScrollView }.first)
            let first = try XCTUnwrap(all(panel).compactMap { $0 as? VMenuItem }.first)
            XCTAssertEqual(scroll.contentInsets.top, 0)
            XCTAssertEqual(scroll.contentInsets.bottom, 0)
            XCTAssertEqual(scroll.contentView.bounds.minY, 0)
            let row = panel.convert(first.bounds, from: first)
            XCTAssertEqual(panel.bounds.maxY - row.maxY, 7)
            // Refit after a resize also clamps transient overscroll, without
            // introducing titlebar insets or losing the first row's padding.
            scroll.contentView.scroll(to: NSPoint(x: 0, y: -12))
            window.setContentSize(NSSize(width: size.width + 20, height: size.height + 20))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)); root.layoutSubtreeIfNeeded()
            XCTAssertEqual(scroll.contentView.bounds.minY, 0)
            XCTAssertEqual(scroll.contentInsets.top, 0)
            XCTAssertTrue(VMenu.isOpen(in: window))
        }
    }
}
