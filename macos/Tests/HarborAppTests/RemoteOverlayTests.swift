import AppKit
import XCTest
@testable import Harbor

final class RemoteOverlayTests: XCTestCase {
    func testLongFloatingToolbarKeepsOneContentViewAndScrollableActionsOnResize() {
        let content = NSView(frame:NSRect(x:0,y:0,width:1100,height:40))
        let toolbar = RdFloatingToolbar(content:content)
        for width:CGFloat in [1400,640,320,1400] {
            let available = NSRect(x:0,y:0,width:width,height:900)
            toolbar.fit(in:available,preferredWidth:1100)
            XCTAssertTrue(toolbar.scroll.documentView === content)
            XCTAssertEqual(toolbar.frame.midX,available.midX,accuracy:0.5)
            XCTAssertGreaterThanOrEqual(toolbar.frame.minX,12)
            XCTAssertLessThanOrEqual(toolbar.frame.maxX,width-12)
            XCTAssertEqual(toolbar.frame.maxY,890)
            XCTAssertEqual(content.frame.width,1100)
            XCTAssertTrue(toolbar.scroll.hasHorizontalScroller)
        }
        toolbar.detachContent(); XCTAssertNil(toolbar.scroll.documentView)
    }
    func testBadgeTruncatesWithinTheLocalViewportAndPassesClicksThrough() {
        let badge = RdStatusBadge()
        badge.fit(in:NSRect(x:0,y:0,width:320,height:200),text:String(repeating:"1920×1080 ",count:40))
        badge.layoutSubtreeIfNeeded()
        XCTAssertEqual(badge.frame.maxX,308)
        XCTAssertEqual(badge.frame.maxY,190)
        XCTAssertGreaterThanOrEqual(badge.frame.minX,12)
        XCTAssertNil(badge.hitTest(NSPoint(x:badge.bounds.midX,y:badge.bounds.midY)))
        XCTAssertEqual(badge.label.toolTip,badge.label.stringValue)
    }
}
