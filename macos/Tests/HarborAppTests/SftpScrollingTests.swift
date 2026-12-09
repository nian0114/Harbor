import AppKit
import HarborKit
import QuartzCore
import XCTest
@testable import Harbor

final class SftpScrollingTests: AppControllerTestCase {
    private final class ColorProbe: NSTextField {
        var reads = 0
        override var textColor: NSColor? {
            get { reads += 1; return super.textColor }
            set { super.textColor = newValue }
        }
    }

    func testLargeDirectoryScrollingDoesNotRefreshUnrelatedWindows() throws {
        let view = SftpView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { view.teardown(); window.close() }
        let pane = view.panes[0]
        pane.setState(.browse)
        pane.shown = (0..<4000).map {
            FsEntry(name: "file-\($0).txt", path: "/fixture/file-\($0).txt",
                    size: UInt64($0 * 1024), mtime: 1_700_000_000 + Int64($0),
                    mode: 0o644, isDir: false, isLink: false)
        }
        pane.table.reloadData()
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let scroll = try XCTUnwrap(pane.table.enclosingScrollView)
        let header = try XCTUnwrap(pane.table.headerView)
        let headerSize = header.frame.size
        // Stand in for retained fields in other tabs/windows. They must not be
        // visited at all when this browser recycles or selects its own rows.
        let probes = (0..<400).map { _ -> ColorProbe in
            let field = ColorProbe(labelWithString: "Other session")
            field.hbText = "inherit"
            return field
        }
        probes.forEach { $0.reads = 0 }
        let start = ProcessInfo.processInfo.systemUptime
        for step in 0..<80 {
            autoreleasepool {
                let row = step < 40 ? step * 3 : (79 - step) * 3
                scroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(row) * 32))
                scroll.reflectScrolledClipView(scroll.contentView)
                view.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                CATransaction.flush()
                XCTAssertEqual(header.frame.size, headerSize)
                XCTAssertEqual(header.convert(header.headerRect(ofColumn: 0), to: scroll).minX,
                               pane.table.convert(pane.table.rect(ofColumn: 0), to: scroll).minX, accuracy: 1)
            }
        }
        pane.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        pane.table.deselectAll(nil)
        let reads = probes.reduce(0) { $0 + $1.reads }
        print("SFTP scroll: 4000 entries, 80 steps, \(ProcessInfo.processInfo.systemUptime - start)s, unrelated color reads=\(reads)")
        XCTAssertEqual(reads, 0, "Row reuse/selection must not trigger application-wide color traversal")
        XCTAssertEqual(pane.table.numberOfRows, 4000)
        XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1)
        XCTAssertEqual((pane.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? SftpFileCell)?.l.stringValue, "file-0.txt")
    }
}
