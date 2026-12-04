import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class PaletteContentBoxTests:AppControllerTestCase {
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture(_ body:(MainWindow,Palette,NSTextField,NSView,NSScrollView)throws->Void) throws {
        let reduce=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900))
        window.alphaValue=0;window.orderBack(nil);window.makeKey()
        defer { Palette.close(in:window);window.close();ViewEntrance.devReduceMotion=reduce }
        let root=try XCTUnwrap(window.contentView);window.showSectionByName("hosts");root.layoutSubtreeIfNeeded()
        try XCTUnwrap(all(root).first { $0.accessibilityIdentifier()=="hosts-palette" } as? NSButton).performClick(nil)
        root.layoutSubtreeIfNeeded()
        let palette=try XCTUnwrap(root.subviews.compactMap { $0 as? Palette }.first)
        let field=try XCTUnwrap(all(palette).first { $0.accessibilityIdentifier()=="pal-field" } as? NSTextField)
        let panel=try XCTUnwrap(all(palette).first { $0.accessibilityIdentifier()=="palette-panel" })
        let list=try XCTUnwrap(all(palette).first { $0.accessibilityIdentifier()=="palette-list" } as? NSScrollView)
        try body(window,palette,field,panel,list)
    }
    func testSingleResultUsesTheBorderBoxAcrossResizeAndKeepsTheQueryAndInputFocus() throws {
        try fixture { window,palette,field,panel,list in
            Palette.devType(L("代码片段"));palette.layoutSubtreeIfNeeded()
            let row=try XCTUnwrap(all(palette).compactMap { $0 as? PalRow }.first),focus=window.firstResponder
            XCTAssertEqual(Palette.devItems.count,1)
            for size in [NSSize(width:1400,height:900),NSSize(width:640,height:420),NSSize(width:1400,height:900)] {
                window.setContentSize(size);window.contentView!.layoutSubtreeIfNeeded()
                let input=panel.convert(try XCTUnwrap(field.superview).bounds,from:field.superview)
                let result=panel.convert(row.bounds,from:row)
                XCTAssertEqual(panel.bounds.width,560,accuracy:0.01);XCTAssertEqual(panel.bounds.height,105,accuracy:0.01)
                XCTAssertEqual(input.minX,1,accuracy:0.01);XCTAssertEqual(input.width,558,accuracy:0.01)
                XCTAssertEqual(panel.bounds.maxY-input.maxY,1,accuracy:0.01)
                XCTAssertEqual(result.minX,7,accuracy:0.01);XCTAssertEqual(panel.bounds.maxX-result.maxX,7,accuracy:0.01)
                XCTAssertEqual(panel.bounds.maxY-result.maxY,54,accuracy:0.01)
                XCTAssertEqual(result.width,546,accuracy:0.01);XCTAssertEqual(result.height,44,accuracy:0.01)
                let viewport=panel.convert(list.bounds,from:list)
                XCTAssertEqual(viewport.minY,1,accuracy:0.01);XCTAssertEqual(viewport.minX,1,accuracy:0.01)
                XCTAssertTrue(all(palette).contains { $0 === row });XCTAssertEqual(field.stringValue,L("代码片段"))
                XCTAssertTrue(window.firstResponder === focus)
            }
        }
    }
    func testLastResultRemainsFullyReachableAfterResizeAndKeyboardSelection() throws {
        try fixture { window,palette,field,panel,list in
            Palette.devType("");palette.layoutSubtreeIfNeeded()
            let rows=all(palette).compactMap { $0 as? PalRow };XCTAssertEqual(rows.count,9)
            let last=try XCTUnwrap(rows.last)
            for size in [NSSize(width:1400,height:900),NSSize(width:640,height:420),NSSize(width:1400,height:900)] {
                window.setContentSize(size);window.contentView!.layoutSubtreeIfNeeded()
                for _ in 0..<9 {
                    if Palette.devSel == 8 { break }
                    XCTAssertTrue(palette.control(field,textView:NSTextView(),doCommandBy:#selector(NSResponder.moveDown(_:))))
                }
                palette.layoutSubtreeIfNeeded()
                XCTAssertEqual(last.visibleRect.height,44,accuracy:0.1)
                XCTAssertEqual(last.bounds.width,546,accuracy:0.01)
                XCTAssertLessThanOrEqual(panel.frame.height,window.contentView!.bounds.height-130+0.1)
                let viewport=panel.convert(list.bounds,from:list)
                XCTAssertEqual(viewport.minX,1,accuracy:0.01);XCTAssertEqual(viewport.minY,1,accuracy:0.01)
                XCTAssertTrue(last.selected);XCTAssertTrue(all(palette).contains { $0 === last })
            }
        }
    }
}
