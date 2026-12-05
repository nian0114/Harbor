import AppKit
import XCTest
@testable import Harbor

final class SnippetBodyEditorTests: XCTestCase {
    func testZeroSizeAccessoryEditorLaysOutRealTextAndReflowsWithoutLosingDraft() throws {
        let scroll=SnippetBodyEditor()
        let original="printf retained-draft\n  https://example.invalid/"+String(repeating:"abcdefgh/",count:30)
        scroll.editor.string=original
        func measure(_ width: CGFloat) throws -> CGFloat {
            scroll.frame=NSRect(x:0,y:0,width:width,height:120)
            for _ in 0..<4 { scroll.needsLayout=true;scroll.layoutSubtreeIfNeeded() }
            let container=try XCTUnwrap(scroll.editor.textContainer)
            let manager=try XCTUnwrap(scroll.editor.layoutManager);manager.ensureLayout(for:container)
            let used=manager.usedRect(for:container)
            XCTAssertGreaterThan(used.width,100);XCTAssertGreaterThan(used.height,12)
            XCTAssertEqual(scroll.editor.frame.width,scroll.contentSize.width,accuracy:0.5)
            XCTAssertGreaterThanOrEqual(scroll.editor.frame.height,used.height+16)
            XCTAssertEqual(scroll.editor.string,original)
            XCTAssertLessThanOrEqual(container.containerSize.width,scroll.editor.frame.width)
            return used.height
        }
        let wide=try measure(380),narrow=try measure(180),restored=try measure(380)
        XCTAssertGreaterThan(narrow,wide);XCTAssertEqual(wide,restored,accuracy:0.5)
    }
    func testToolTextCellKeepsMonoTextCenteredWithFourteenPointGutters() throws {
        let label=vToolLabel("SHA256:real-fingerprint",mono:true)
        let rect=try XCTUnwrap(label.cell).drawingRect(forBounds:NSRect(x:0,y:0,width:200,height:40))
        XCTAssertEqual(label.font?.pointSize,12.5);XCTAssertEqual(label.font?.familyName,"Menlo")
        XCTAssertEqual(rect.midY,20,accuracy:1);XCTAssertGreaterThanOrEqual(rect.minX,14)
        XCTAssertLessThanOrEqual(rect.maxX,186)
        let cell = try XCTUnwrap(label.cell)
        label.lineBreakMode = .byTruncatingMiddle
        label.stringValue = "SHA256:服务器指纹"
        XCTAssertTrue(label.cell === cell)
        XCTAssertEqual(label.toolTip, label.stringValue)
        let paragraph = try XCTUnwrap(label.attributedStringValue.attribute(.paragraphStyle, at: 0,
            effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(paragraph.lineBreakMode, .byTruncatingMiddle)
        let updated = cell.drawingRect(forBounds: NSRect(x: 0, y: 0, width: 200, height: 52))
        XCTAssertEqual(updated.height,17);XCTAssertEqual(updated.midY,26)
    }
}
