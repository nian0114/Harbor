import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TabSurfacePresentationTests:XCTestCase {
    private final class Surface:NSView {
        var moves=0
        override func viewWillMove(toSuperview newSuperview:NSView?) { moves += 1;super.viewWillMove(toSuperview:newSuperview) }
    }
    func testRapidSwitchKeepsDrawablesMountedAndIncomingPageFullyOpaque() throws {
        let host=NSView(frame:NSRect(x:0,y:0,width:800,height:600))
        let terminal=TerminalView(),page=Surface()
        page.wantsLayer=true
        TabSurfacePresentation.show(terminal,previous:nil,in:host,retaining:[terminal,page])
        for _ in 0..<8 {
            TabSurfacePresentation.show(page,previous:terminal,in:host,retaining:[terminal,page])
            XCTAssertTrue(terminal.isHidden);XCTAssertFalse(page.isHidden)
            XCTAssertEqual(page.layer?.opacity,1)
            TabSurfacePresentation.show(terminal,previous:page,in:host,retaining:[terminal,page])
            XCTAssertTrue(page.isHidden);XCTAssertFalse(terminal.isHidden)
            XCTAssertEqual(terminal.layer?.opacity,1)
            XCTAssertEqual(terminal.layer?.backgroundColor,terminal.theme.bg.color.cgColor)
            XCTAssertNil(terminal.layer?.animation(forKey:"harbor-tab-scene"))
            XCTAssertEqual(host.subviews.count,2)
        }
        XCTAssertEqual(page.moves,1,"Switching tabs must retain the presented layer hierarchy")
        TabSurfacePresentation.show(terminal,previous:terminal,in:host,retaining:[terminal])
        XCTAssertNil(page.superview)
        XCTAssertEqual(terminal.frame,host.bounds)
    }
}
