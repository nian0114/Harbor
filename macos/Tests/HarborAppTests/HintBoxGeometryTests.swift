import AppKit
import HarborKit
import XCTest
@testable import Harbor
final class HintBoxGeometryTests:XCTestCase {
    private let latin="Private keys use Secure Enclave / Android Keystore. Encrypted sync keeps server data private."
    private func fixture(_ text:String,_ body:(NSView,VWrappingLabel,NSLayoutConstraint,NSView)throws->Void) throws {
        let root=NSView(frame:NSRect(x:0,y:0,width:700,height:900)),box=vHintBox(text)
        root.addSubview(box);box.translatesAutoresizingMaskIntoConstraints=false
        let width=box.widthAnchor.constraint(equalToConstant:476)
        NSLayoutConstraint.activate([width,box.leadingAnchor.constraint(equalTo:root.leadingAnchor),box.topAnchor.constraint(equalTo:root.topAnchor)])
        try body(box,try XCTUnwrap(box.subviews.first as? VWrappingLabel),width,root)
    }
    private func layout(_ root:NSView) { for _ in 0..<6 { root.layoutSubtreeIfNeeded() } }
    func testBorderIsOutsidePaddingAndMultilineHeightMatchesTheCSSLayoutGridAcrossResize() throws {
        try fixture(latin) { box,label,width,root in
            for (value,height):(CGFloat,CGFloat) in [(476,57.1875),(280,75.78125),(476,57.1875)] {
                width.constant=value;layout(root)
                let text=label.alignmentRect(forFrame:label.frame)
                XCTAssertEqual(text.minX,13,accuracy:0.001);XCTAssertEqual(text.minY,10,accuracy:0.001)
                XCTAssertEqual(text.width,value-26,accuracy:0.001)
                XCTAssertEqual(box.bounds.height-text.maxY,10,accuracy:0.001)
                // A never-windowed AppKit fixture allocates on a1pt grid.
                XCTAssertEqual(box.bounds.height,height.rounded(),accuracy:0.001)
                XCTAssertEqual(label.intrinsicContentSize.height+20,height,accuracy:0.001)
                XCTAssertEqual(box.layer?.cornerRadius,9);XCTAssertEqual(box.layer?.borderWidth,1)
                XCTAssertEqual(label.stringValue,latin)
            }
        }
    }
    func testUpdatingHintTextKeepsItsPublicCJKStyleAndDoesNotReplaceTheView() throws {
        let chinese="\u{79c1}\u{94a5}\u{7ecf} Secure Enclave / Android Keystore \u{5305}\u{88c5}\u{52a0}\u{5bc6}\u{5b58}\u{50a8}\u{ff0c}\u{540c}\u{6b65}\u{8d70}\u{7aef}\u{5230}\u{7aef}\u{52a0}\u{5bc6}\u{ff08}FR-11\u{ff09}\u{ff0c}\u{670d}\u{52a1}\u{7aef}\u{96f6}\u{660e}\u{6587}\u{3002}"
        try fixture(latin) { box,label,width,root in
            let color=label.textColor;label.stringValue=chinese
            for (value,height):(CGFloat,CGFloat) in [(476,57.1875),(280,75.78125),(476,57.1875)] {
                width.constant=value;layout(root);XCTAssertEqual(box.frame.height,height.rounded(),accuracy:0.001)
                XCTAssertEqual(label.intrinsicContentSize.height+20,height,accuracy:0.001)
                XCTAssertTrue(box.subviews.first === label);XCTAssertEqual(label.stringValue,chinese)
                XCTAssertEqual((label.attributedStringValue.attribute(.font,at:0,effectiveRange:nil) as? NSFont)?.fontName,"PingFangSC-Regular")
                XCTAssertEqual(label.textColor,color)
                let paragraph=try XCTUnwrap(label.attributedStringValue.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle)
                XCTAssertEqual(paragraph.minimumLineHeight,18.59375,accuracy:0.001)
            }
        }
    }
    func testEmptyAndSingleLineUpdatesCollapseAndRestoreNaturalHeightWithoutStalePadding() throws {
        try fixture(latin) { box,label,_,root in
            for (text,height) in [("",CGFloat(20)),("Private keys stay private.",CGFloat(38.59375)),(latin,CGFloat(57.1875))] {
                label.stringValue=text;layout(root)
                // A never-windowed AppKit fixture allocates on a1pt grid.
                XCTAssertEqual(box.bounds.height,height.rounded(),accuracy:0.001)
                XCTAssertEqual(label.intrinsicContentSize.height+20,height,accuracy:0.001);XCTAssertEqual(label.stringValue,text)
            }
        }
    }
    func testEveryMeasuredLineIsActuallyPaintedAtTheAllocatedFractionalCellHeight() throws {
        try fixture(latin) { _,label,width,root in
            for (text,value,lines):(String,CGFloat,Int) in [(latin,476,2),(latin,280,3),("Private keys stay private.",476,1)] {
                label.stringValue=text;width.constant=value;layout(root)
                let w=Int(ceil(label.bounds.width)),h=Int(ceil(label.bounds.height))
                let image=try XCTUnwrap(UICaptureBitmap(width:w,height:h));image.paint(label,in:NSRect(x:0,y:0,width:w,height:h))
                let bitmap=try XCTUnwrap(NSBitmapImageRep(data:try XCTUnwrap(image.png)))
                for line in 0..<lines {
                    let start=Int(floor(CGFloat(line)*18.59375)),end=min(h,Int(ceil(CGFloat(line+1)*18.59375)))
                    var ink=0,pixel=[Int](repeating:0,count:bitmap.samplesPerPixel)
                    for y in start..<end { for x in 0..<w { bitmap.getPixel(&pixel,atX:x,y:y);if pixel.last!>20 { ink += 1 } } }
                    XCTAssertGreaterThan(ink,10,"Measured line \(line+1) must not be clipped by the native text cell")
                }
            }
        }
    }

    func testPaintedFirstLineUsesTheBrowserBaselineForLatinAndPublicCJKRuns() throws {
        let chinese="\u{79c1}\u{94a5}\u{7ecf} Secure Enclave / Android Keystore \u{5305}\u{88c5}\u{52a0}\u{5bc6}\u{5b58}\u{50a8}\u{ff0c}\u{540c}\u{6b65}\u{8d70}\u{7aef}\u{5230}\u{7aef}\u{52a0}\u{5bc6}\u{ff08}FR-11\u{ff09}\u{ff0c}\u{670d}\u{52a1}\u{7aef}\u{96f6}\u{660e}\u{6587}\u{3002}"
        let skin=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=skin;Theme.mode=mode;Theme.reapply() }
        Theme.appThemeID="harbor-light";Theme.mode = .light;Theme.reapply()
        for text in [latin,chinese] {
            try fixture(text) { box,_,_,root in
                root.wantsLayer=true;root.layer?.hbBg="content";layout(root)
                let image=try XCTUnwrap(UICaptureBitmap(width:1400,height:900));image.paint(root,in:root.bounds)
                image.paint(box,in:NSRect(x:80,y:900-80-box.bounds.height,width:box.bounds.width,height:box.bounds.height))
                let bitmap=try XCTUnwrap(NSBitmapImageRep(data:try XCTUnwrap(image.png)))
                var background=[Int](repeating:0,count:bitmap.samplesPerPixel);bitmap.getPixel(&background,atX:300,y:84)
                var firstInk=111,pixel=background
                for y in 91..<111 { for x in 94..<528 {
                    bitmap.getPixel(&pixel,atX:x,y:y)
                    if zip(pixel.prefix(3),background.prefix(3)).map({abs($0-$1)}).max()!>35 { firstInk=min(firstInk,y) }
                } }
                // Independently read from frozen Chrome PNGs at the same box origin.
                XCTAssertEqual(firstInk,93,"Glyph baseline must not inherit NSTextField paragraph leading")
            }
        }
    }

}
