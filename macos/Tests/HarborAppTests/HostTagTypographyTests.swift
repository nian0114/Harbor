import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class HostTagTypographyTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func settle(_ view: NSView) {
        for _ in 0..<5 { view.needsLayout=true;view.layoutSubtreeIfNeeded() }
    }
    private func chinese(_ body: () throws -> Void) rethrows {
        let choice=Lang.appliedChoice,code=Lang.activeCode,table=Lang.table;Lang.apply("zh_CN")
        defer { Lang.apply(choice.rawValue,preferredLanguages:[code],enTable:table) }
        try body()
    }
    func testNaturalLineBoxesDependOnActualFallbackAndUpdateWithText() {
        chinese {
            let tag=hbTagLabel("local")
            for (text,width,height):(String,CGFloat,CGFloat) in [
                ("local",38.90625,16),(L("本地"),35,19),
                (L("SSH 隧道"),60.15625,19),(L("E2EE 已同步"),74.6875,19),("local",38.90625,16)
            ] {
                tag.stringValue=text
                XCTAssertEqual(tag.intrinsicContentSize.width,width,accuracy:0.01,text)
                XCTAssertEqual(tag.intrinsicContentSize.height,height,accuracy:0.01,text)
                XCTAssertEqual(tag.layer?.cornerRadius,6)
                XCTAssertEqual(tag.font?.pointSize,10.5)
                let insets=tag.alignmentRectInsets
                XCTAssertEqual([insets.top,insets.left,insets.bottom,insets.right],[0,0,0,0])
            }
        }
    }
    func testDrawerStretchesEachWrappedRowAndRestoresWithoutReplacingTags() throws {
        try chinese {
            var host=HostRec(id:"tag-wrap");host.name="Tag wrap";host.proto="local";host.group="local"
            let drawer=HostDrawer(host:host,store:HostStore(),frame:NSRect(x:0,y:0,width:400,height:700))
            let tags=all(drawer).compactMap { $0 as? HostTagLabel }
            XCTAssertEqual(tags.count,3)
            for width:CGFloat in [400,110,400] {
                drawer.setFrameSize(NSSize(width:width,height:700));settle(drawer)
                let current=all(drawer).compactMap { $0 as? HostTagLabel }
                for (before,after) in zip(tags,current) { XCTAssertTrue(before === after) }
                for tag in tags {
                    let peers=tags.filter { abs($0.frame.minY-tag.frame.minY)<0.01 }
                    XCTAssertEqual(tag.frame.height,peers.map { $0.intrinsicContentSize.height }.max())
                    XCTAssertLessThanOrEqual(tag.frame.maxX,tag.superview!.bounds.width-22+0.01)
                    XCTAssertGreaterThanOrEqual(tag.frame.minX,22)
                }
                if width==400 {
                    XCTAssertEqual(Set(tags.map { $0.frame.minY }).count,1)
                    XCTAssertTrue(tags.allSatisfy { $0.frame.height==19 })
                    XCTAssertEqual(tags[1].frame.minX-tags[0].frame.maxX,6,accuracy:0.01)
                } else {
                    XCTAssertGreaterThan(Set(tags.map { $0.frame.minY }).count,1)
                    XCTAssertEqual(tags[0].frame.height,16,accuracy:0.01)
                }
            }
        }
    }
    func testCardCentersNaturalChineseTagsAndKeepsConnectAreaFree() throws {
        try chinese {
            let card=HostCard(frame:NSRect(x:0,y:0,width:380,height:66))
            var host=HostRec(id:"tag-card");host.proto="local";host.os="local";host.tunnel="ssh";host.name=String(repeating:"Long ",count:20)
            card.host=host
            let name=try XCTUnwrap(card.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue==host.name })
            let connect=try XCTUnwrap(card.subviews.compactMap { $0 as? NSButton }.first)
            for width:CGFloat in [300,640,300] {
                card.setFrameSize(NSSize(width:width,height:66));settle(card)
                for tag in card.subviews.compactMap({ $0 as? HostTagLabel }).filter({ !$0.isHidden }) {
                    XCTAssertEqual(tag.frame.height,19,accuracy:0.01)
                    XCTAssertEqual(tag.frame.midY,name.frame.midY,accuracy:0.01)
                    XCTAssertGreaterThanOrEqual(tag.frame.minX,name.frame.maxX+7)
                    XCTAssertLessThanOrEqual(tag.frame.maxX,connect.frame.minX-12)
                }
            }
        }
    }
    func testDrawingUsesPublicCJKRunsWhileInlineBoxesKeepThePrimaryStrut() throws {
        try chinese {
            let tag=hbTagLabel(L("SSH 隧道"))
            let names=(CTLineGetGlyphRuns(CTLineCreateWithAttributedString(tag.displayText)) as! [CTRun]).map {
                let attributes=CTRunGetAttributes($0) as NSDictionary
                return CTFontCopyPostScriptName(attributes[kCTFontAttributeName] as! CTFont) as String
            }
            XCTAssertTrue(names.contains("PingFangSC-Semibold"))
            XCTAssertTrue(names.contains { $0.hasPrefix(".SFNS-") })
            let axes=try XCTUnwrap(CTFontCopyVariation(HostTagLabel.contentFont) as? [NSNumber:NSNumber])
            XCTAssertEqual(axes[NSNumber(value:0x77676874)]?.doubleValue,600)
            let inline=hbTagLabel(L("当前"),inline:true)
            XCTAssertEqual(inline.intrinsicContentSize,NSSize(width:35,height:16))
            inline.isInline=false;XCTAssertEqual(inline.intrinsicContentSize.height,19)
            inline.stringValue="";XCTAssertTrue(inline.intrinsicContentSize.height.isFinite)
            let device=try XCTUnwrap(SyncKit.parseDevices("{\"devices\":[{\"id\":\"current\",\"name\":\"Current device\",\"current\":true}]}").first)
            let row=AccountDeviceRow(device:device,last:true,onRevoke:{})
            row.frame=NSRect(x:0,y:0,width:280,height:54);settle(row)
            let current=try XCTUnwrap(row.currentTag)
            XCTAssertEqual(current.bounds.height,16,accuracy:0.01)
            XCTAssertEqual(row.nameLabel.alignmentRect(forFrame:row.nameLabel.frame).maxY,current.frame.maxY,accuracy:0.01)
        }
    }
}
