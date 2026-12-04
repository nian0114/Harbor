import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class PanelHeadingTextTests:AppControllerTestCase {
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    private func runs(_ label:NSTextField)->[String] {
        let line=CTLineCreateWithAttributedString(label.attributedStringValue)
        return (CTLineGetGlyphRuns(line) as! [CTRun]).map { run in
            let attrs=CTRunGetAttributes(run) as NSDictionary
            return CTFontCopyPostScriptName(attrs[kCTFontAttributeName] as! CTFont) as String
        }
    }
    func testHeadingUsesPublicCJKFallbackWithoutChangingItsLatinRuns() throws {
        for title in ["软件外观主题","登录 Harbor 账号","Appearance"] {
            let heading=VPanelHeading(title,icon:"palette")
            let label=try XCTUnwrap(heading.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
            XCTAssertEqual(label.font?.pointSize,13.5)
            XCTAssertEqual(label.intrinsicContentSize.height,title=="Appearance" ? 16:19,accuracy:0.01)
            XCTAssertEqual(label.stringValue,title);XCTAssertEqual(label.lineBreakMode,.byTruncatingTail)
            let names=runs(label)
            if title != "Appearance" { XCTAssertTrue(names.contains("PingFangSC-Semibold"),names.description) }
            if title != "软件外观主题" { XCTAssertTrue(names.contains(".SFNS-Bold"),names.description) }
            XCTAssertFalse(names.contains { $0.contains("PingFangUIText") },names.description)
            XCTAssertTrue((label as? InheritingTextField)?.usesGrayscaleText == true)
        }
    }
    func testPublicPanelsKeepHeadingSubtitleGeometryAndDraftAcrossResizeAndSkin() throws {
        let old=Theme.appThemeID,mode=Theme.mode,reduce=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply();ViewEntrance.devReduceMotion=reduce }
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900))
        window.alphaValue=0;window.orderBack(nil);defer { window.close() }
        for section in ["account","appearance"] {
            window.showSectionByName(section)
            let root=try XCTUnwrap(window.contentView),panels=all(root).compactMap { $0 as? VPanel }
            let email=all(root).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier()=="account-email" }
            email?.stringValue="heading-draft@example.invalid"
            if let email { XCTAssertTrue(window.makeFirstResponder(email)) }
            let headingObjects=panels.flatMap { $0.arrangedSubviews.compactMap { $0 as? VPanelHeading } }
            for skin in ["harbor-light","midnight-slate"] {
                Theme.appThemeID=skin;Theme.mode=AppTheme.for(skin).isDark ? .dark:.light;Theme.reapply()
                for width:CGFloat in [1400,640,1400] {
                    window.setContentSize(NSSize(width:width,height:900))
                    for _ in 0..<4 { root.layoutSubtreeIfNeeded() }
                    XCTAssertEqual(root.bounds.size,NSSize(width:width,height:900))
                    for panel in panels {
                        guard let heading=panel.arrangedSubviews.first as? VPanelHeading else { continue }
                        XCTAssertTrue(headingObjects.contains { $0 === heading })
                        XCTAssertEqual(heading.frame.minY,19,accuracy:0.01)
                        XCTAssertEqual(heading.bounds.height,19,accuracy:0.01)
                        if let subtitle=panel.arrangedSubviews.dropFirst().first,subtitle.accessibilityIdentifier()=="panel-subtitle" {
                            XCTAssertEqual(subtitle.alignmentRect(forFrame:subtitle.frame).minY,42,accuracy:0.01)
                            XCTAssertEqual(panel.customSpacing(after:heading),4)
                        }
                        let label=try XCTUnwrap(heading.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
                        XCTAssertEqual(label.alignmentRect(forFrame:label.frame).midY,heading.bounds.midY,accuracy:0.01)
                    }
                    if let email {
                        XCTAssertEqual(email.stringValue,"heading-draft@example.invalid")
                        XCTAssertTrue((window.firstResponder as? NSTextView)?.delegate === email)
                    }
                }
            }
        }
    }
}
