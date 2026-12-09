import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class ShareViewportTests:AppControllerTestCase {
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testViewerViewportKeepsTheOwnerGridReachableWhenWindowShrinks() {
        let viewport = ShareTerminalViewport(terminal:TerminalView())
        viewport.terminalSize = NSSize(width:1000,height:600)
        for size in [NSSize(width:1200,height:800),NSSize(width:300,height:200)] {
            viewport.frame = NSRect(origin:.zero,size:size); viewport.layoutSubtreeIfNeeded()
            XCTAssertEqual(viewport.terminal.frame.size,NSSize(width:1000,height:600))
            XCTAssertGreaterThanOrEqual(viewport.documentView!.frame.width,1000)
            XCTAssertGreaterThanOrEqual(viewport.documentView!.frame.height,600)
        }
        viewport.contentView.scroll(to:NSPoint(x:700,y:400))
        XCTAssertGreaterThan(viewport.contentView.bounds.minX,0)
    }

}
