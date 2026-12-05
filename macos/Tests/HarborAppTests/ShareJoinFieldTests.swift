import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ShareJoinFieldTests: XCTestCase {
    private func all(_ v: NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
    func testActualJoinFieldsKeepNativeDraftAndPairingTrackingAcrossResize() throws {
        let page = SharePage(frame: NSRect(x:0,y:0,width:1400,height:900))
        let window = NSWindow(contentRect: page.bounds, styleMask: [.borderless,.resizable], backing:.buffered, defer:false)
        window.isReleasedWhenClosed=false; window.contentView=page; defer { window.close() }
        let open = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="share-join-open" } as? HBtn)
        open.performClick(nil)
        let modal = try XCTUnwrap(window.attachedSheet?.contentView as? HModal)
        defer { modal.dismiss(false) }
        let link = try XCTUnwrap(all(modal).first { $0.accessibilityIdentifier()=="join-link" } as? NSTextField)
        let code = try XCTUnwrap(all(modal).compactMap { $0 as? SharePairingCodeField }.first)
        link.stringValue="harbor://share/layout-fixture#k=isolated"; code.stringValue="482 913"; code.applyTextStyle()
        let title=modal.accessibilityIdentifier()
        for width: CGFloat in [1400,640,1400] {
            window.setContentSize(NSSize(width:width,height:900)); modal.refitToContent()
            for _ in 0..<5 { modal.layoutSubtreeIfNeeded() }
            for (entry,text) in [(link,L("共享链接")),(code as NSTextField,L("配对码"))] {
                let box=try XCTUnwrap(entry.superview as? ModalFieldBox)
                let label=try XCTUnwrap(all(modal).compactMap { $0 as? FormFieldLabel }.first { $0.stringValue==text })
                let labelRect=modal.convert(label.alignmentRect(forFrame:label.frame),from:label.superview)
                let boxRect=modal.convert(box.bounds,from:box)
                // HModal uses AppKit coordinates: the caption sits above
                // the input even though the inner group itself is flipped.
                XCTAssertEqual(labelRect.minY-boxRect.maxY,5,accuracy:0.01)
                XCTAssertEqual(labelRect.minX,boxRect.minX,accuracy:0.01)
                XCTAssertEqual(labelRect.width,boxRect.width,accuracy:0.01)
                XCTAssertEqual(box.layer?.backgroundColor,Theme.color("inputBg").cgColor)
                XCTAssertEqual(entry.accessibilityLabel(),text)
            }
            XCTAssertEqual(code.stringValue,"482 913"); XCTAssertEqual(code.font?.pointSize,17)
            XCTAssertEqual(code.attributedStringValue.attribute(.kern,at:0,effectiveRange:nil) as? CGFloat,5)
            XCTAssertEqual(link.stringValue,"harbor://share/layout-fixture#k=isolated")
            XCTAssertEqual(modal.accessibilityIdentifier(),title)
        }
        XCTAssertTrue(window.attachedSheet?.contentView === modal)
        // Dismissal must not attempt a real join or strip/alter either draft.
        modal.dismiss(false)
        XCTAssertEqual(code.stringValue,"482 913"); XCTAssertEqual(link.stringValue,"harbor://share/layout-fixture#k=isolated")
    }
}
