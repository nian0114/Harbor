import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class SftpCompactRowLayoutTests: AppControllerTestCase {
    /// A pill can have the right bounds while its cell silently drops glyphs.
    /// Compare its rendered ink against the same cell given ample extra width.
    private func inkPixels(_ label: NSTextField, extraWidth: CGFloat = 0) throws -> Int {
        let saved = label.frame
        defer { label.frame = saved }
        label.frame.size.width += extraWidth
        let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,
            pixelsWide:Int(ceil(label.bounds.width * 2)),pixelsHigh:Int(ceil(label.bounds.height * 2)),
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
            colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep:image))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x:2,y:2)
        label.cell?.drawInterior(withFrame:label.bounds,in:label)
        NSGraphicsContext.restoreGraphicsState()
        return (0..<image.pixelsHigh).reduce(0) { count,y in
            count + (0..<image.pixelsWide).filter { (image.colorAt(x:$0,y:y)?.alphaComponent ?? 0) > 0.1 }.count
        }
    }
    private func parts(_ row: SftpHostRow) throws -> (NSView, NSView, NSTextField) {
        let tile = try XCTUnwrap(row.subviews.first { $0.layer?.cornerRadius == 5 })
        let tag = try XCTUnwrap(row.subviews.first { $0.layer?.cornerRadius == 6 })
        let label = try XCTUnwrap(tag.subviews.first as? NSTextField)
        return (tile, tag, label)
    }
    func testBorderPaddingNaturalTextAndGroupLineBoxes() throws {
        for (group, height) in [("prod", CGFloat(16)), ("\u{751f}\u{4ea7}", 19), ("prod-\u{751f}\u{4ea7}", 19), ("production-east-region-databases", 16)] {
            let row = SftpHostRow(.init(id: "fixture", name: "dev.example.com", subtitle: "ssh · tester@dev.example.com:22", group: group, os: "ubuntu"))
            row.frame = NSRect(x: 0, y: 0, width: 687.5, height: 30); row.layoutSubtreeIfNeeded()
            let (tile,tag,label) = try parts(row)
            let axis=NSNumber(value:0x77676874)
            XCTAssertEqual((CTFontCopyVariation(row.name.font!) as? [NSNumber:NSNumber])?[axis]?.doubleValue,600)
            for value in CTLineGetGlyphRuns(CTLineCreateWithAttributedString(label.attributedStringValue)) as NSArray {
                let attributes=CTRunGetAttributes(value as! CTRun) as NSDictionary
                let font=attributes[kCTFontAttributeName] as! CTFont
                if let weight=(CTFontCopyVariation(font) as? [NSNumber:NSNumber])?[axis]?.doubleValue {
                    XCTAssertEqual(weight,600)
                } else {
                    // Public PingFang Semibold is a static600 face, so it has
                    // no variation dictionary. Check its actual OS/2 weight.
                    let table=try XCTUnwrap(CTFontCopyTable(font,CTFontTableTag(kCTFontTableOS2),[])) as Data
                    XCTAssertGreaterThan(table.count,5)
                    XCTAssertEqual((Int(table[4])<<8)|Int(table[5]),600)
                }
            }
            XCTAssertEqual(tile.frame.minX, 9, "1pt border plus8pt padding")
            XCTAssertEqual(tile.frame.size, NSSize(width: 18,height: 18))
            XCTAssertEqual(tile.subviews.first?.frame,NSRect(x:-1,y:-1,width:20,height:20),"Effective later os-ico rule overrides11pt")
            let name = row.name.alignmentRect(forFrame: row.name.frame)
            let subtitle = row.subtitle.alignmentRect(forFrame: row.subtitle.frame)
            XCTAssertEqual(name.minX, 35)
            XCTAssertEqual(name.width, row.name.attributedStringValue.size().width, accuracy: 0.01)
            XCTAssertEqual(subtitle.minX-name.maxX, 8, accuracy: 0.01)
            XCTAssertEqual(tag.frame.width, label.attributedStringValue.size().width+14, accuracy: 0.01)
            XCTAssertEqual(tag.frame.height, height)
            XCTAssertEqual(tag.frame.midY, 15)
            XCTAssertEqual(row.bounds.maxX-tag.frame.maxX, 30, "Border+padding+13pt arrow+8pt gap")
            let actual = try inkPixels(label), expanded = try inkPixels(label,extraWidth:40)
            XCTAssertGreaterThan(actual,0)
            XCTAssertEqual(actual,expanded,accuracy:2,"A naturally fitting group must render every glyph: \(group)")
        }
    }
    func testNarrowRowsPreserveGroupsThatFitAndBoundExtremeLabels() throws {
        let group = "production-east-region-databases"
        let row = SftpHostRow(.init(id:"fixture",name:String(repeating:"long-host-",count:8),subtitle:"ssh · tester@dev.example.com:22",group:group,os:"ubuntu"))
        for width: CGFloat in [687.5,307.5,500] {
            row.frame.size = NSSize(width:width,height:30);row.layoutSubtreeIfNeeded()
            let (_,tag,label) = try parts(row)
            XCTAssertEqual(tag.frame.width,label.attributedStringValue.size().width+14,accuracy:0.01)
            let name = row.name.alignmentRect(forFrame:row.name.frame)
            XCTAssertLessThanOrEqual(name.width,max(0,tag.frame.minX-8-35)*0.62+0.01)
            XCTAssertLessThanOrEqual(name.maxX,tag.frame.minX)
            XCTAssertEqual(row.name.lineBreakMode,.byTruncatingTail)
            XCTAssertEqual(row.subtitle.lineBreakMode,.byTruncatingTail)
        }
        let extreme=String(repeating:"group-",count:80)
        let guarded=SftpHostRow(.init(id:"fixture",name:"dev",subtitle:"ssh",group:extreme,os:"ubuntu"))
        guarded.frame=NSRect(x:0,y:0,width:307.5,height:30);guarded.layoutSubtreeIfNeeded()
        let (_,tag,label)=try parts(guarded)
        XCTAssertGreaterThanOrEqual(tag.frame.minX,35)
        XCTAssertLessThanOrEqual(tag.frame.maxX,guarded.bounds.width-30)
        XCTAssertEqual(label.toolTip,extreme)
    }
}
