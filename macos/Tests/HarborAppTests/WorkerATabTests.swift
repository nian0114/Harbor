import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkerATabTests: XCTestCase {
    private final class TestWindow: NSWindow {
        override var isVisible: Bool { true }
    }
    private func descendants(_ view:NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    func testDoubleClickOnlyRenamesAnUndraggedTabBody() throws {
        let reduced = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = true
        let window = TestWindow(contentRect:NSRect(x:0,y:0,width:900,height:100),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        defer { window.close(); ViewEntrance.devReduceMotion = reduced }
        let strip = TabStrip(frame:NSRect(x:0,y:0,width:900,height:52))
        window.contentView!.addSubview(strip)
        let pinned = TermTab(title:"Pinned",view:NSView()), tab = TermTab(title:"Shell",view:NSView())
        pinned.closable = false
        strip.tabs = [pinned,tab]; strip.displayMode = .never; strip.selected = 1
        strip.layoutSubtreeIfNeeded()
        func cell(_ target:TermTab) throws -> TabCell {
            try XCTUnwrap(descendants(strip).compactMap { $0 as? TabCell }.first { $0.accessibilityIdentifier() == "tab-"+target.id.uuidString })
        }
        func click(_ cell:TabCell, close:Bool = false, drag:Bool = false) throws {
            let rect = close ? try XCTUnwrap(TabItemLayout(rect:cell.bounds,hasDot:false,closable:true).close) : cell.bounds
            let point = cell.convert(NSPoint(x:rect.midX,y:rect.midY),to:nil)
            func event(_ type:NSEvent.EventType, dx:CGFloat = 0) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with:type,location:NSPoint(x:point.x+dx,y:point.y),modifierFlags:[],timestamp:1,
                    windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:2,pressure:1))
            }
            cell.mouseDown(with:try event(.leftMouseDown))
            if drag { cell.mouseDragged(with:try event(.leftMouseDragged,dx:14)) }
            cell.mouseUp(with:try event(.leftMouseUp))
        }
        try click(cell(pinned)); XCTAssertNil(strip.renamingID)
        var closed = [Int](); strip.onClose = { closed.append($0) }
        try click(cell(tab),close:true); XCTAssertEqual(closed,[1]); XCTAssertNil(strip.renamingID)
        try click(cell(tab),drag:true); XCTAssertNil(strip.renamingID)
        try click(cell(tab)); XCTAssertEqual(strip.renamingID,tab.id)
        XCTAssertTrue(strip.cancelRename()); XCTAssertFalse(strip.isTrackingTabDrag)
    }
}
