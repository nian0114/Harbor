import AppKit
import CoreText
import XCTest
@testable import Harbor
final class CodeBoxTypographyTests:XCTestCase {
    func testLongFingerprintUsesTheBrowserMonospaceAdvanceAcrossResizeAndTrailingControls() throws {
        let text="SHA256:PUBLIC0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
        for trailing in [false,true] {
            let root=NSView(frame:NSRect(x:0,y:0,width:700,height:900)),control=NSView()
            if trailing { NSLayoutConstraint.activate([control.widthAnchor.constraint(equalToConstant:70),control.heightAnchor.constraint(equalToConstant:27)]) }
            let box=vCodeBox(text,trailing:trailing ? control:nil)
            root.addSubview(box);box.translatesAutoresizingMaskIntoConstraints=false
            let width=box.widthAnchor.constraint(equalToConstant:476)
            NSLayoutConstraint.activate([width,box.leadingAnchor.constraint(equalTo:root.leadingAnchor),box.topAnchor.constraint(equalTo:root.topAnchor)])
            let field=try XCTUnwrap(box.subviews.compactMap {$0 as? VWrappingLabel}.first)
            for size:CGFloat in [476,280,476] {
                width.constant=size;for _ in 0..<8 { root.layoutSubtreeIfNeeded() }
                XCTAssertEqual(field.stringValue,text);XCTAssertTrue(field.isSelectable)
                let actual=field.alignmentRect(forFrame:field.frame).width
                let typesetter=CTTypesetterCreateWithAttributedString(field.attributedStringValue)
                let prefix=CTTypesetterSuggestClusterBreak(typesetter,0,Double(actual))
                // Independent frozen Chrome Range samples:59/33 characters
                // without a trailing control and49/23 with a70px control.
                let expected = trailing ? (size == 476 ? 49:23):(size == 476 ? 59:33)
                XCTAssertEqual(prefix,expected,"The system UI monospace is wider than the CSS font fallback")
                XCTAssertTrue(box.subviews.contains {$0 === field})
            }
        }
    }
}
