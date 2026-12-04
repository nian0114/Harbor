import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class PaletteViewportTests:AppControllerTestCase {
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    func testOpenFilterAndResizePreserveTheWindowAndKeepTheLastResultReachable() throws {
        let reduce=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        let window=MainWindow();window.isReleasedWhenClosed=false;window.alphaValue=0;window.orderBack(nil);window.makeKey()
        defer { Palette.close(in:window);window.close();ViewEntrance.devReduceMotion=reduce }
        window.setContentSize(NSSize(width:640,height:420))
        let root=try XCTUnwrap(window.contentView);window.showSectionByName("hosts");root.layoutSubtreeIfNeeded()
        XCTAssertEqual(root.bounds.size,NSSize(width:640,height:420))
        try XCTUnwrap(all(root).first { $0.accessibilityIdentifier()=="hosts-palette" } as? NSButton).performClick(nil)
        root.layoutSubtreeIfNeeded();XCTAssertEqual(root.bounds.size,NSSize(width:640,height:420))
        for query in [L("代码片段"),"__palette_window_no_match__",""] {
            Palette.devType(query);root.layoutSubtreeIfNeeded()
            XCTAssertEqual(root.bounds.size,NSSize(width:640,height:420))
        }
        let palette=try XCTUnwrap(root.subviews.compactMap { $0 as? Palette }.first)
        let field=try XCTUnwrap(all(palette).first { $0.accessibilityIdentifier()=="pal-field" } as? NSTextField)
        let last=try XCTUnwrap(all(palette).compactMap { $0 as? PalRow }.last),focus=window.firstResponder
        for _ in 0..<8 { XCTAssertTrue(palette.control(field,textView:NSTextView(),doCommandBy:#selector(NSResponder.moveDown(_:)))) }
        root.layoutSubtreeIfNeeded();XCTAssertEqual(Palette.devSel,8)
        for size in [NSSize(width:1400,height:900),NSSize(width:640,height:420),NSSize(width:1400,height:900)] {
            window.setContentSize(size);root.layoutSubtreeIfNeeded()
            XCTAssertEqual(root.bounds.size,size)
            XCTAssertTrue(all(palette).contains { $0 === last });XCTAssertTrue(last.selected)
            XCTAssertEqual(last.visibleRect.height,44,accuracy:0.1)
            XCTAssertTrue(window.firstResponder === focus)
        }
    }
}
