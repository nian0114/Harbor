import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class SftpPickerHeaderSearchLayoutTests: AppControllerTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    func testSearchContentsExcludeTheBottomBorderAndCounterUsesTextWidth() throws {
        let picker=SftpHostPicker(side:0)
        for width:CGFloat in [699.5,319.5] {
            picker.frame=NSRect(x:0,y:0,width:width,height:600);picker.layoutSubtreeIfNeeded()
            let box=picker.searchBox
            XCTAssertEqual((CTFontCopyVariation(box.count.font!) as? [NSNumber:NSNumber])?[NSNumber(value:0x77676874)]?.doubleValue,600)
            let icon=try XCTUnwrap(box.subviews.first { $0 is NSImageView })
            let pill=try XCTUnwrap(box.count.superview)
            for text in ["1/1","10/10","999/1000"] {
                for clearHidden in [true,false] {
                    box.count.stringValue=text;box.clear.isHidden=clearHidden
                    box.needsLayout=true;box.layoutSubtreeIfNeeded()
                    let center=(box.bounds.height+1)/2 // the1pt border is at the native bottom
                    XCTAssertEqual(pill.frame.width,box.count.attributedStringValue.size().width+16,accuracy:0.01)
                    XCTAssertEqual(pill.frame.height,17)
                    XCTAssertEqual(pill.frame.midY,center)
                    XCTAssertEqual(icon.frame.midY,center)
                    XCTAssertEqual(box.clear.frame.midY,center)
                    let entry=picker.search.alignmentRect(forFrame:picker.search.frame)
                    XCTAssertEqual(entry.midY,center,accuracy:0.5,"Native editor edges align to backing pixels")
                    XCTAssertEqual(entry.minX,42)
                    XCTAssertEqual(pill.frame.minX-entry.maxX,8,accuracy:0.01)
                    XCTAssertEqual(pill.frame.maxX,clearHidden ? width-16 : box.clear.frame.minX-8,accuracy:0.01)
                    XCTAssertGreaterThan(entry.width,0)
                }
            }
        }
    }
    func testColumnLineHasSixPointTopInsetAndCompactPlusDoesNotGrow() throws {
        let old=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        Theme.appThemeID="harbor-light";Theme.mode = .light;Theme.reapply()
        let picker=SftpHostPicker(side:0);picker.frame=NSRect(x:0,y:0,width:699.5,height:600);picker.layoutSubtreeIfNeeded()
        let columns=try XCTUnwrap(all(picker).first { $0.accessibilityIdentifier()=="sftp-picker-columns-0" })
        for label in columns.subviews.compactMap({ $0 as? NSTextField }) {
            let text=picker.convert(label.alignmentRect(forFrame:label.frame),from:columns)
            XCTAssertEqual(text.midY,columns.frame.minY+6+7)
            XCTAssertEqual(label.font?.pointSize,11)
            let axis=NSNumber(value:0x77676874)
            let font=try XCTUnwrap(label.font)
            XCTAssertEqual((CTFontCopyVariation(font) as? [NSNumber:NSNumber])?[axis]?.doubleValue,650,"The font API must not round650 up to700")
            let line=CTLineCreateWithAttributedString(label.attributedStringValue)
            for value in CTLineGetGlyphRuns(line) as NSArray {
                let attributes=CTRunGetAttributes(value as! CTRun) as NSDictionary
                let shaped=attributes[kCTFontAttributeName] as! CTFont
                let fallbackWeight=(CTFontCopyVariation(shaped) as? [NSNumber:NSNumber])?[axis]?.doubleValue
                if let fallbackWeight {
                    XCTAssertGreaterThanOrEqual(fallbackWeight,600,"CJK fallback must retain the requested weight too")
                } else {
                    // Public PingFang caps its wght axis at Semibold (600); the
                    // shaped fallback may be a static face without a variation
                    // dictionary, so check its OS/2 weight class instead.
                    let table=try XCTUnwrap(CTFontCopyTable(shaped,CTFontTableTag(kCTFontTableOS2),[])) as Data
                    XCTAssertGreaterThan(table.count,5)
                    XCTAssertGreaterThanOrEqual((Int(table[4])<<8)|Int(table[5]),600,
                        "CJK fallback must retain the requested weight too")
                }
            }
        }
        let slot=try XCTUnwrap(picker.subviews.first { String(describing:type(of:$0))=="SftpPickerSlot" })
        let context=try XCTUnwrap(CGContext(data:nil,width:30,height:30,bitsPerComponent:8,bytesPerRow:120,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:slot.isFlipped)
        slot.draw(slot.bounds);NSGraphicsContext.restoreGraphicsState()
        let data=try XCTUnwrap(context.data).assumingMemoryBound(to:UInt8.self)
        let fg=Theme.c("text3"),bg=Theme.c("tableHead")
        let vector=[bg.r-fg.r,bg.g-fg.g,bg.b-fg.b],energy=vector.reduce(0) { $0+$1*$1 }
        var xs:[Int]=[]
        for y in 8..<22 { for x in 8..<22 {
            let rgb=(0..<3).map { Double(data[(y*30+x)*4+$0])/255 }
            let base=[bg.r,bg.g,bg.b]
            let coverage=(0..<3).reduce(0.0) { $0+(base[$1]-rgb[$1])*vector[$1] }/energy
            if coverage>0.35 { xs.append(x) }
        } }
        XCTAssertFalse(xs.isEmpty)
        XCTAssertLessThanOrEqual((xs.max() ?? 30)-(xs.min() ?? 0)+1,8,"13pt small plus, rather than the previous16pt glyph")
    }
}
