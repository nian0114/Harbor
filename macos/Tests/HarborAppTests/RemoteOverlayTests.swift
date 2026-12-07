import AppKit
import XCTest
import HarborKit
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
    func testAutohideRetainsContentAndProtectsAnOpenMenu() {
        let previous = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        defer { ViewEntrance.devReduceMotion = previous }
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:900,height:600),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let content = NSView()
        let floating = RdFloatingToolbar(content:content)
        window.contentView!.addSubview(floating); floating.fit(in:window.contentView!.bounds,preferredWidth:600)
        floating.setPinned(false); XCTAssertTrue(floating.isHidden)
        floating.handlePointer(y:16,overBar:false); XCTAssertFalse(floating.isHidden)
        floating.fit(in:window.contentView!.bounds,preferredWidth:620)
        XCTAssertFalse(floating.isHidden); XCTAssertTrue(floating.scroll.documentView === content)
        floating.setLocked(true); floating.handlePointer(y:400,overBar:false)
        RunLoop.current.run(until:Date().addingTimeInterval(0.30)); XCTAssertFalse(floating.isHidden)
        floating.setLocked(false)
        RunLoop.current.run(until:Date().addingTimeInterval(0.30)); XCTAssertTrue(floating.isHidden)
        XCTAssertNil(floating.hitTest(.zero))
        floating.handlePointer(y:8,overBar:false); XCTAssertFalse(floating.isHidden)
        floating.handlePointer(y:400,overBar:false); floating.detachContent()
        RunLoop.current.run(until:Date().addingTimeInterval(0.30))
        XCTAssertNil(floating.scroll.documentView)
        XCTAssertFalse(window.contentView!.subviews.contains { $0.accessibilityIdentifier() == "rd-fullscreen-notch" })
    }
}
