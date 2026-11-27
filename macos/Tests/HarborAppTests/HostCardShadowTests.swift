import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostCardShadowTests: XCTestCase {
    func testNativeShadowSurvivesAttachmentHoverAndSelection() throws {
        let window=NSWindow(contentRect: NSRect(x: 0,y: 0,width: 640,height: 480),styleMask: [.borderless],backing: .buffered,defer: false)
        window.isReleasedWhenClosed=false
        let card=HostCard(frame: NSRect(x: 20,y: 20,width: 300,height: 66));window.contentView!.addSubview(card)
        card.needsLayout=true;window.contentView!.layoutSubtreeIfNeeded()
        let normal=try XCTUnwrap(card.shadow)
        XCTAssertEqual(normal.shadowBlurRadius,2);XCTAssertEqual(normal.shadowOffset,NSSize(width: 0,height: 1))
        let event=try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,location: .zero,modifierFlags: [],timestamp: 0,windowNumber: window.windowNumber,context: nil,eventNumber: 0,clickCount: 0,pressure: 0))
        card.mouseEntered(with: event)
        XCTAssertEqual(card.shadow?.shadowBlurRadius,14);XCTAssertEqual(card.shadow?.shadowOffset,NSSize(width: 0,height: 4))
        card.selected=true;card.mouseExited(with: event)
        XCTAssertEqual(card.shadow?.shadowBlurRadius,2)
        let color=try XCTUnwrap((card.shadow?.shadowColor as? NSColor)?.usingColorSpace(.sRGB))
        XCTAssertEqual(color.alphaComponent,0.05,accuracy: 0.001)
        card.frame.size=NSSize(width: 420,height: 66);card.needsLayout=true;card.layoutSubtreeIfNeeded()
        XCTAssertEqual(card.layer?.masksToBounds,false)
        XCTAssertEqual(card.layer?.shadowPath?.boundingBox.width,420)
        withExtendedLifetime(window) {}
    }
}
