import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class PaletteEmptyLayoutTests:AppControllerTestCase {
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture(language:String,_ body:(MainWindow,Palette,NSTextField,NSView,NSScrollView)throws->Void) throws {
        let choice=Lang.appliedChoice,code=Lang.activeCode,table=Lang.table
        Lang.apply("zh_CN")
        Lang.apply(language,enTable:[L("无匹配结果 — 试试主机名或「日志」"):"No matches — try a hostname or \"Logs\""])
        defer { Lang.apply(choice.rawValue,preferredLanguages:[code],enTable:table) }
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
    func testEmptyCaptionUsesItsActualLanguageLineBoxAndTwentySixPointPadding() throws {
        for language in ["zh_CN","en"] {
            try fixture(language:language) { window,palette,field,panel,list in
                Palette.devType("__palette_empty_no_match__");palette.layoutSubtreeIfNeeded()
                let label=try XCTUnwrap(all(palette).first { $0.accessibilityIdentifier()=="pal-empty" } as? NSTextField)
                let box=try XCTUnwrap(label.superview),lineHeight:CGFloat=language=="zh_CN" ? 17:15
                let focus=window.firstResponder
                for size in [NSSize(width:1400,height:900),NSSize(width:640,height:420),NSSize(width:1400,height:900)] {
                    window.setContentSize(size);window.contentView!.layoutSubtreeIfNeeded()
                    XCTAssertEqual(window.contentView!.bounds.size,size)
                    XCTAssertEqual(panel.bounds.height,lineHeight+113,accuracy:0.01)
                    XCTAssertEqual(list.bounds.height,lineHeight+64,accuracy:0.01)
                    XCTAssertEqual(box.bounds.height,lineHeight+52,accuracy:0.01)
                    let rect=label.alignmentRect(forFrame:label.frame)
                    XCTAssertEqual(rect.minX,26,accuracy:0.01)
                    XCTAssertEqual(box.bounds.maxX-rect.maxX,26,accuracy:0.01)
                    XCTAssertEqual(box.isFlipped ? rect.minY:box.bounds.maxY-rect.maxY,26,accuracy:0.01)
                    XCTAssertEqual(rect.height,lineHeight,accuracy:0.01)
                    XCTAssertEqual(label.font?.pointSize,12.5);XCTAssertEqual(label.alignment,.center)
                    XCTAssertEqual(field.stringValue,"__palette_empty_no_match__");XCTAssertTrue(window.firstResponder === focus)
                    XCTAssertEqual(label.accessibilityValue() as? String,label.stringValue)
                }
                if language=="zh_CN" {
                    let line=CTLineCreateWithAttributedString(label.attributedStringValue)
                    let names=(CTLineGetGlyphRuns(line) as! [CTRun]).map { run -> String in
                        let values=CTRunGetAttributes(run) as NSDictionary
                        return CTFontCopyPostScriptName(values[kCTFontAttributeName] as! CTFont) as String
                    }
                    XCTAssertTrue(names.contains("PingFangSC-Regular"),names.description)
                }
            }
        }
    }
    func testEmptyAndRestoredResultsKeepTheSearchFocusAndResetOldScrollState() throws {
        try fixture(language:"zh_CN") { window,palette,field,panel,list in
            let focus=window.firstResponder
            for _ in 0..<8 { XCTAssertTrue(palette.control(field,textView:NSTextView(),doCommandBy:#selector(NSResponder.moveDown(_:)))) }
            palette.layoutSubtreeIfNeeded();XCTAssertGreaterThan(list.contentView.bounds.minY,0)
            for _ in 0..<2 {
                Palette.devType("__palette_empty_no_match__");palette.layoutSubtreeIfNeeded()
                XCTAssertTrue(Palette.devItems.isEmpty);XCTAssertEqual(Palette.devSel,0)
                XCTAssertTrue(all(palette).compactMap { $0 as? PalRow }.isEmpty)
                XCTAssertEqual(list.contentView.bounds.minY,0);XCTAssertEqual(panel.bounds.height,130)
                let label=try XCTUnwrap(all(palette).first { $0.accessibilityIdentifier()=="pal-empty" } as? NSTextField)
                XCTAssertFalse(label.isEditable);XCTAssertFalse(label.isSelectable)
                Palette.devType(L("代码片段"));palette.layoutSubtreeIfNeeded()
                XCTAssertEqual(Palette.devItems.count,1);XCTAssertEqual(panel.bounds.height,105)
                XCTAssertNil(all(palette).first { $0.accessibilityIdentifier()=="pal-empty" })
                XCTAssertTrue(window.firstResponder === focus)
            }
        }
    }
}
