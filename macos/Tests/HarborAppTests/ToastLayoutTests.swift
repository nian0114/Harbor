import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class ToastLayoutTests: AppControllerTestCase {
    private let title = "\u{6587}\u{4ef6}\u{4f20}\u{8f93}\u{5b8c}\u{6210}"
    private let body = "\u{5df2}\u{4e0a}\u{4f20} 3 \u{4e2a}\u{6587}\u{4ef6}\u{ff0c}\u{53ef}\u{7ee7}\u{7eed}\u{6d4f}\u{89c8}\u{8fdc}\u{7a0b}\u{76ee}\u{5f55}\u{3002}"
    private let undo = "\u{64a4}\u{9500}"
    private func field(_ id: String, in card: SftpToast) throws -> NSTextField {
        try XCTUnwrap(card.subviews.compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier()==id })
    }
    private func size(_ card: SftpToast, width: CGFloat = 340) {
        card.frame.size=NSSize(width:width,height:card.cardHeight(width:width))
        card.needsLayout=true;card.layoutSubtreeIfNeeded()
    }
    func testLatinToastIncludesItsBorderAndKeepsFractionalBodyLineHeight() throws {
        let card=SftpToast(text:"Message body",title:"Fixture notice",reduceMotion:{true})
        size(card)
        XCTAssertEqual(card.bounds.size,NSSize(width:340,height:59.796875))
        XCTAssertEqual(try field("toast-title",in:card).frame,NSRect(x:56,y:13,width:192.90625,height:15))
        XCTAssertEqual(try field("toast-body",in:card).frame,NSRect(x:56,y:30,width:192.90625,height:16.796875))
        let tile=try XCTUnwrap(card.subviews.first { $0.accessibilityIdentifier()=="toast-icon" })
        XCTAssertEqual(tile.frame,NSRect(x:15,y:13,width:30,height:30))
        XCTAssertEqual(try field("toast-source",in:card).frame,NSRect(x:259.90625,y:13,width:65.09375,height:33.796875))
        let font=try XCTUnwrap(try field("toast-title",in:card).attributedStringValue.attribute(.font,at:0,effectiveRange:nil) as? NSFont)
        XCTAssertEqual((CTFontCopyVariation(font) as? [NSNumber:NSNumber])?[NSNumber(value:0x77676874)]?.intValue,700)
    }
    func testCJKActionUsesItsMeasuredFontBoxAndPreservesItsDeadlineAndCallback() throws {
        var now:TimeInterval=100,actions=0
        let card=SftpToast(text:body,title:title,action:undo,onAction:{ actions+=1 },reduceMotion:{true},clock:{now})
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;defer { OperationFeedback.dismissAll(in:window);window.close() }
        OperationFeedback.show(card,from:window.contentView!)
        size(card)
        XCTAssertEqual(card.bounds.height,112.59375)
        XCTAssertEqual(try field("toast-title",in:card).frame,NSRect(x:56,y:13,width:192.90625,height:17))
        XCTAssertEqual(try field("toast-body",in:card).frame,NSRect(x:56,y:32,width:192.90625,height:33.59375))
        XCTAssertEqual(card.actionButton?.frame,NSRect(x:56,y:72.59375,width:44,height:27))
        XCTAssertEqual(card.ttl,9);XCTAssertEqual(actions,0)
        now=108.999;card.actionButton?.performClick(nil)
        card.actionButton?.performClick(nil)
        XCTAssertEqual(actions,1);XCTAssertEqual(card.phase,.removed)
    }
    func testEmptyTextHasNoPhantomLineBoxesAndKeepsTheOriginalAccessibleStrings() throws {
        let card=SftpToast(text:"",title:"",reduceMotion:{true});size(card)
        XCTAssertEqual(card.bounds.height,56)
        XCTAssertEqual(try field("toast-title",in:card).frame.height,0)
        XCTAssertEqual(try field("toast-body",in:card).frame.height,0)
        XCTAssertEqual(try field("toast-body",in:card).frame.minY,15)
        let source=try field("toast-source",in:card)
        let line=CTLineCreateWithAttributedString(source.attributedStringValue)
        let names=(CTLineGetGlyphRuns(line) as! [CTRun]).map { run -> String in
            let a=CTRunGetAttributes(run) as NSDictionary
            return CTFontCopyPostScriptName(a[kCTFontAttributeName] as! CTFont) as String
        }
        XCTAssertTrue(names.contains("PingFangSC-Regular"))
        XCTAssertFalse(names.contains { $0.contains("CJKSymbolsFallback") || $0.contains("PingFangUIText") })
        let whitespace="  Original\n\tmessage  "
        let original=SftpToast(text:whitespace,title:"Original title",reduceMotion:{true});size(original)
        XCTAssertEqual(try field("toast-body",in:original).stringValue,whitespace)
        XCTAssertEqual(original.accessibilityLabel(),"Original title: "+whitespace)
    }
    func testChangingWidthReflowsTheTextWithoutOverlappingTheSourceOrAction() throws {
        let card=SftpToast(text:String(repeating:body,count:3),title:title,action:undo,onAction:{},reduceMotion:{true})
        size(card);let initial=card.bounds.height
        for width:CGFloat in [280,340] {
            size(card,width:width)
            let title=try field("toast-title",in:card),body=try field("toast-body",in:card),source=try field("toast-source",in:card)
            XCTAssertEqual(source.frame.maxX,width-15)
            XCTAssertEqual(body.frame.maxX+11,source.frame.minX)
            XCTAssertEqual(title.frame.width,body.frame.width)
            XCTAssertEqual(card.actionButton?.frame.minX,title.frame.minX)
            XCTAssertEqual(card.actionButton!.frame.maxY+13,card.bounds.height)
            if width==280 { XCTAssertGreaterThan(card.bounds.height,initial) }
            else { XCTAssertEqual(card.bounds.height,initial) }
        }
    }
    func testDecorativeTextAndIconStayOneCardTargetWhileUndoKeepsItsOwnHitRegion() throws {
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;defer { OperationFeedback.dismissAll(in:window);window.close() }
        window.alphaValue=0;window.orderBack(nil)
        var bodyCalls=0,actions=0
        let card=SftpToast(text:body,title:title,action:undo,onAction:{actions+=1},onBody:{bodyCalls+=1},reduceMotion:{true})
        OperationFeedback.show(card,from:window.contentView!)
        window.contentView!.layoutSubtreeIfNeeded();card.layoutSubtreeIfNeeded()
        let parent=try XCTUnwrap(card.superview)
        for id in ["toast-title","toast-body","toast-source","toast-icon"] {
            let child=try XCTUnwrap(card.subviews.first { $0.accessibilityIdentifier()==id })
            let point=child.convert(NSPoint(x:child.bounds.midX,y:child.bounds.midY),to:parent)
            XCTAssertTrue(card.hitTest(point) === card,id)
        }
        let button=try XCTUnwrap(card.actionButton)
        let point=button.convert(NSPoint(x:button.bounds.midX,y:button.bounds.midY),to:parent)
        let hit=try XCTUnwrap(card.hitTest(point))
        XCTAssertTrue(hit === button || hit.isDescendant(of:button))
        XCTAssertEqual(actions,0);XCTAssertEqual(bodyCalls,0)
        let location=card.convert(NSPoint(x:4,y:30),to:nil)
        let up=try XCTUnwrap(NSEvent.mouseEvent(with:.leftMouseUp,location:location,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:0))
        let e=try XCTUnwrap(NSEvent.mouseEvent(with:.leftMouseDown,location:location,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
        NSApp.postEvent(up,atStart:true)
        card.mouseDown(with:e);card.mouseDown(with:e)
        XCTAssertEqual(bodyCalls,1);XCTAssertEqual(actions,0)
    }
}
