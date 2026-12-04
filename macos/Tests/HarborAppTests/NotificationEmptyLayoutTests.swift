import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class NotificationEmptyLayoutTests: AppControllerTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    private func fixture(_ body:(NotifyPanel,NotifyCenter) throws -> Void) throws {
        let center=NotifyCenter(system:NoopSystemNotifier()),panel=NotifyPanel(center:center)
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:700,height:500),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;defer { window.close() }
        window.contentView!.addSubview(panel);size(panel,380)
        try body(panel,center)
    }
    private func size(_ panel:NotifyPanel,_ width:CGFloat) {
        panel.frame.size=panel.fittedSize(width:width,maximumHeight:480)
        for _ in 0..<3 { panel.needsLayout=true;panel.layoutSubtreeIfNeeded() }
    }
    private func title(_ panel:NotifyPanel) throws -> NSTextField {
        try XCTUnwrap(all(panel).compactMap { $0 as? NSTextField }.first { $0.stringValue==L("暂无通知") })
    }
    private func subtitle(_ panel:NotifyPanel) throws -> NSTextField {
        try XCTUnwrap(all(panel).compactMap { $0 as? NSTextField }.first { $0.stringValue.contains("FR-13") })
    }
    private func rect(_ v:NSView,in panel:NotifyPanel)->NSRect {
        let r=panel.convert(v.alignmentRect(forFrame:v.frame),from:v.superview)
        return NSRect(x:r.minX,y:panel.bounds.maxY-r.maxY,width:r.width,height:r.height)
    }
    func testEmptyLineBoxesAndPaddingFitTheActualPublicFonts() throws {
        try fixture { panel,_ in
            XCTAssertEqual(panel.bounds.height,146)
            XCTAssertEqual(rect(try title(panel),in:panel),NSRect(x:165,y:78,width:50,height:17))
            XCTAssertEqual(rect(try subtitle(panel),in:panel),NSRect(x:35,y:95,width:310,height:16))
            for field in [try title(panel),try subtitle(panel)] {
                let line=CTLineCreateWithAttributedString(field.attributedStringValue)
                let names=(CTLineGetGlyphRuns(line) as! [CTRun]).map { r -> String in
                    let a=CTRunGetAttributes(r) as NSDictionary;return CTFontCopyPostScriptName(a[kCTFontAttributeName] as! CTFont) as String
                }
                XCTAssertTrue(names.contains("PingFangSC-Regular"))
            }
        }
    }
    func testClearingAnOverflowListRestoresTheSameEmptyGeometryAndScrollOrigin() throws {
        try fixture { panel,center in
            for n in 0..<12 { center.post(kind:"info",title:"Notice \(n)",body:"Message body",targetID:nil) }
            size(panel,380)
            let scroll=try XCTUnwrap(all(panel).compactMap { $0 as? NSScrollView }.first)
            scroll.contentView.scroll(to:NSPoint(x:0,y:400))
            try XCTUnwrap(all(panel).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier()=="notif-clear" }).performClick(nil)
            size(panel,380)
            XCTAssertEqual(panel.bounds.height,146);XCTAssertEqual(scroll.contentView.bounds.minY,0)
            XCTAssertTrue(center.items.isEmpty)
            XCTAssertEqual(rect(try subtitle(panel),in:panel).minY,95)
        }
    }
    func testNarrowCaptionFitsItsClosingPunctuationBeforeAddingAnotherLine() throws {
        try fixture { panel,_ in
            size(panel,260)
            XCTAssertEqual(panel.bounds.height,146)
            XCTAssertEqual(rect(try title(panel),in:panel),NSRect(x:105,y:78,width:50,height:17))
            XCTAssertEqual(rect(try subtitle(panel),in:panel),NSRect(x:35,y:95,width:190,height:16))
            size(panel,255)
            XCTAssertEqual(panel.bounds.height,162)
            XCTAssertEqual(rect(try subtitle(panel),in:panel).height,32)
            size(panel,380)
            XCTAssertEqual(panel.bounds.height,146)
            XCTAssertEqual(rect(try subtitle(panel),in:panel).height,16)
        }
    }
    func testCaptionSpacingAndEnglishInlineStrutUseActualShapedAdvances() throws {
        let label=NotificationTextLabel(L("会话完成提醒会出现在这里（FR-13）"),role:.emptySubtitle)
        func advance(_ line:NotificationTextLayout.Line)->CGFloat { ceil(CTLineGetTypographicBounds(line.value,nil,nil,nil)*64)/64 }
        let wide=label.textLayout(width:310),narrow=label.textLayout(width:190),wrapped=label.textLayout(width:185)
        XCTAssertEqual(wide.lines.count,1);XCTAssertEqual(advance(wide.lines[0]),193.234375)
        XCTAssertEqual(narrow.lines.count,1);XCTAssertEqual(advance(narrow.lines[0]),187.484375)
        XCTAssertEqual(narrow.height,16);XCTAssertEqual(narrow.lines[0].baseline,12)
        XCTAssertEqual(wrapped.lines.count,2)
        let first=wrapped.lines[0].range,last=wrapped.lines[1].range
        XCTAssertTrue((wrapped.text as NSString).substring(with:NSRange(location:first.location,length:first.length)).hasSuffix("FR-"))
        XCTAssertEqual((wrapped.text as NSString).substring(with:NSRange(location:last.location,length:last.length)),"13\u{ff09}")
        XCTAssertEqual(advance(label.textLayout(width:310).lines[0]),193.234375,"Width changes must not retain the temporary punctuation feature")
        let english=NotificationTextLabel("Session completion reminders appear here (FR-13)",role:.emptySubtitle)
        for width:CGFloat in [310,190] {
            let layout=english.textLayout(width:width)
            XCTAssertFalse(layout.lines.isEmpty)
            for line in layout.lines { XCTAssertEqual(line.height,15);XCTAssertEqual(line.baseline,12) }
        }
    }
    func testEmptyTextAndThemeRolesSurviveResizingWithoutTruncation() throws {
        let skin=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=skin;Theme.mode=mode;Theme.reapply() }
        try fixture { panel,center in
            for theme in AppTheme.all {
                Theme.appThemeID=theme.id;Theme.mode=theme.isDark ? .dark:.light;Theme.reapply()
                for width:CGFloat in [380,260,255,380] {
                    size(panel,width)
                    XCTAssertEqual(try title(panel).stringValue,L("暂无通知"))
                    XCTAssertEqual(try subtitle(panel).stringValue,L("会话完成提醒会出现在这里（FR-13）"))
                    XCTAssertEqual(try title(panel).font?.pointSize,12.5)
                    XCTAssertEqual(try subtitle(panel).font?.pointSize,11.5)
                    XCTAssertEqual(try title(panel).textColor,Theme.text3.color)
                    XCTAssertEqual(try subtitle(panel).textColor,Theme.text3.color)
                    XCTAssertEqual(try subtitle(panel).lineBreakMode,.byWordWrapping)
                    XCTAssertEqual(try subtitle(panel).maximumNumberOfLines,0)
                    XCTAssertTrue(center.items.isEmpty)
                }
            }
        }
    }
}
