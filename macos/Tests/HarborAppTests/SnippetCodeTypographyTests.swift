import AppKit
import XCTest
@testable import Harbor
final class SnippetCodeTypographyTests:XCTestCase {
    func testCodeUsesTheActualFallbackStrutPerLineAndKeepsItsPaddingAcrossResize() throws {
        // Frozen Chrome normal Menlo12: Latin14, public PingFang fallback17.
        let cases:[(String,CGFloat)]=[("echo    first\n  echo last",28),("echo    \u{4f60}\u{597d}\u{4e16}\u{754c}\n  echo \u{5b8c}\u{6210}",34),("echo first\n  echo \u{5b8c}\u{6210}",31)]
        func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
        for (body,height) in cases {
            let root=NSView(frame:NSRect(x:0,y:0,width:700,height:1200)),card=SnippetCard(title:"Code",body:body,scope:"Global")
            root.addSubview(card);card.translatesAutoresizingMaskIntoConstraints=false
            let width=card.widthAnchor.constraint(equalToConstant:620)
            NSLayoutConstraint.activate([width,card.leadingAnchor.constraint(equalTo:root.leadingAnchor),card.topAnchor.constraint(equalTo:root.topAnchor)])
            let label=try XCTUnwrap(all(card).first {$0.accessibilityIdentifier()=="snippet-code"} as? VWrappingLabel),code=try XCTUnwrap(label.superview)
            for value:CGFloat in [620,330,620] {
                width.constant=value;for _ in 0..<5 { root.layoutSubtreeIfNeeded();card.layoutSubtreeIfNeeded() }
                XCTAssertEqual(label.stringValue,body)
                let frame=label.alignmentRect(forFrame:label.frame)
                XCTAssertEqual(frame.height,height,accuracy:0.01,body)
                XCTAssertEqual(code.frame.height,height+16,accuracy:0.01)
                XCTAssertEqual(frame.minX,11,accuracy:0.01);XCTAssertEqual(frame.minY,8,accuracy:0.01)
                XCTAssertEqual(code.bounds.width-frame.maxX,11,accuracy:0.01)
                XCTAssertEqual(code.layer?.cornerRadius,7)
                XCTAssertEqual(label.attributedStringValue.attribute(.font,at:0,effectiveRange:nil) as? NSFont,NSFont(name:"Menlo",size:12))
                if let range=body.range(of:"\u{5b8c}") {
                    let offset=NSRange(range,in:body).location
                    XCTAssertEqual((label.attributedStringValue.attribute(.font,at:offset,effectiveRange:nil) as? NSFont)?.fontName,"PingFangSC-Regular")
                }
            }
        }
    }
}
