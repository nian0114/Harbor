import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostCardTooltipTests:XCTestCase {
    private final class PointerWindow:NSWindow {
        var pointer:NSPoint = .zero
        override var isVisible:Bool { true }
        override var mouseLocationOutsideOfEventStream:NSPoint { pointer }
    }
    func testClearingOrReusingAHostCardRetiresItsOldContextAndItsConnectButtonKeepsItsOwnHint() throws {
        let window = PointerWindow(contentRect:NSRect(x:0,y:0,width:600,height:300),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;defer { window.close() }
        let root = NSView(frame:window.contentView!.bounds),card = HostCard(frame:NSRect(x:20,y:20,width:400,height:80))
        window.contentView = root;root.addSubview(card)
        var host = HostRec(id:"fixture");host.name = "First";host.address = "192.0.2.10";host.group = "First group"
        card.host = host;card.layoutSubtreeIfNeeded();card.updateTrackingAreas()
        let local = NSPoint(x:5,y:5),tag = try XCTUnwrap(card.scopedToolTip.tag)
        window.pointer = card.convert(local,to:nil)
        XCTAssertTrue(card.scopedToolTip.view(card,stringForToolTip:tag,point:local,userData:nil).contains("First group"))
        let button = try XCTUnwrap(card.subviews.compactMap { $0 as? ScopedToolTipButton }.first)
        window.pointer = button.convert(NSPoint(x:button.bounds.midX,y:button.bounds.midY),to:nil)
        XCTAssertEqual(card.scopedToolTip.view(card,stringForToolTip:tag,point:local,userData:nil),"")
        XCTAssertEqual(button.toolTip,L("连接"))
        card.host = nil
        XCTAssertNil(card.toolTip);XCTAssertNil(card.scopedToolTip.tag)
        host.name = "Second";host.group = "Second group";card.host = host;card.updateTrackingAreas()
        window.pointer = card.convert(local,to:nil)
        XCTAssertEqual(card.scopedToolTip.view(card,stringForToolTip:tag,point:local,userData:nil),"")
        let next = try XCTUnwrap(card.scopedToolTip.tag)
        XCTAssertTrue(card.scopedToolTip.view(card,stringForToolTip:next,point:local,userData:nil).contains("Second group"))
    }
}
