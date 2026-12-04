import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ModalBorderBoxTests: XCTestCase {
    func testRealSheetIncludesItsBorderInPaddingAndNaturalHeight() throws {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let modal = HModal(title: "Modal fixture"), first = NSView(), last = NSView()
        first.heightAnchor.constraint(equalToConstant: 30).isActive = true
        last.heightAnchor.constraint(equalToConstant: 40).isActive = true
        modal.addBody(first); modal.addBody(last)
        let cancel = modal.addFootBtn("Cancel", accept: false), save = modal.addFootBtn("Save", accept: true)
        var replies: [Bool] = []
        modal.present(kind: "border-box-fixture", in: parent) { replies.append($0) }
        defer { modal.dismiss(false); parent.close() }
        let sheet = try XCTUnwrap(modal.window), scroll = try XCTUnwrap(modal.body.enclosingScrollView)
        for size in [NSSize(width: 1400, height: 900), NSSize(width: 305, height: 900),
                     NSSize(width: 1400, height: 900)] {
            parent.setContentSize(size)
            (sheet as? ModalWindow)?.refit()
            for _ in 0..<8 { modal.layoutSubtreeIfNeeded() }
            let width: CGFloat = size.width == 305 ? 280 : 520
            XCTAssertEqual(modal.bounds.width, width, accuracy: 0.01)
            XCTAssertEqual(modal.bounds.height, 219, accuracy: 0.01)
            XCTAssertEqual(modal.bounds.maxY-modal.headRow.frame.maxY, 19, accuracy: 0.01)
            XCTAssertEqual(modal.headRow.frame.minX, 23, accuracy: 0.01)
            XCTAssertEqual(width-modal.headRow.frame.maxX, 23, accuracy: 0.01)
            XCTAssertEqual(scroll.frame.minX, 1, accuracy: 0.01)
            XCTAssertEqual(scroll.frame.width, width-2, accuracy: 0.01)
            XCTAssertEqual(modal.convert(first.bounds, from: first).minX, 23, accuracy: 0.01)
            XCTAssertEqual(first.bounds.width, width-46, accuracy: 0.01)
            XCTAssertEqual(modal.foot.frame.minY, 21, accuracy: 0.01)
            XCTAssertEqual(width-modal.foot.frame.maxX, 23, accuracy: 0.01)
            XCTAssertEqual(modal.foot.frame.height, 32, accuracy: 0.01)
            XCTAssertTrue(modal.bounds.contains(modal.convert(save.bounds, from: save)))
            XCTAssertEqual(last.frame.minY-first.frame.maxY, 13, accuracy: 0.01)
        }
        cancel.performClick(nil); XCTAssertEqual(replies, [false])
    }
}
