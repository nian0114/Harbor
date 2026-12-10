import AppKit
import CHarbor
import XCTest
@testable import Harbor

private final class DragRecordingWindow: NSWindow {
    var dragRequests = 0
    override func performDrag(with event: NSEvent) { dragRequests += 1 }
}

final class WindowDragRegionTests: XCTestCase {
    private func event(_ type: NSEvent.EventType, in window: NSWindow, point: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,
            windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseUp ? 0 : 1)!
    }
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testBlankTitlebarDragsButTabsAndButtonsRetainTheirOwnTargets() throws {
        let window = DragRecordingWindow(contentRect:NSRect(x:100,y:100,width:1000,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;window.isMovableByWindowBackground = false
        defer { window.close() }
        let strip = TabStrip(),bell = TitlebarIconButton()
        let tabs = [TermTab(title:"First",view:NSView()),TermTab(title:"Second",view:NSView())]
        strip.tabs = tabs
        let bar = WindowChromeBar(strip:strip,sidebar:TitlebarIconButton(),bell:bell)
        bar.frame = NSRect(x:0,y:648,width:1000,height:52)
        window.contentView!.addSubview(bar)
        window.orderFrontRegardless()
        bar.layoutSubtreeIfNeeded();strip.layoutSubtreeIfNeeded()
        let empty = NSPoint(x:bar.frame.maxX-100,y:bar.frame.midY)
        XCTAssertTrue(bar.hitTest(empty) === bar,"Empty strip space must reach the titlebar, not swallow dragging")
        bar.mouseDown(with:event(.leftMouseDown,in:window,point:empty))
        XCTAssertEqual(window.dragRequests,1)
        var newTabs = 0,selected: [Int] = [],reordered = 0
        strip.onNew = { newTabs += 1 };strip.onSelect = { selected.append($0) };strip.onReorder = { _,_ in reordered += 1 }
        let plus = strip.newButton.convert(NSPoint(x:15,y:15),to:bar.superview)
        XCTAssertTrue(bar.hitTest(plus) === strip.newButton)
        strip.newButton.performClick(nil);XCTAssertEqual(newTabs,1)
        // A control forwarding an event must not turn into a window drag.
        bar.mouseDown(with:event(.leftMouseDown,in:window,point:plus))
        XCTAssertEqual(window.dragRequests,1)
        let first = try XCTUnwrap(all(strip).first { $0.accessibilityIdentifier()=="tab-"+tabs[0].id.uuidString })
        let second = try XCTUnwrap(all(strip).first { $0.accessibilityIdentifier()=="tab-"+tabs[1].id.uuidString })
        let start = first.convert(NSPoint(x:20,y:17),to:nil),end = second.convert(NSPoint(x:20,y:17),to:nil)
        XCTAssertTrue(bar.hitTest(start) === first)
        first.mouseDown(with:event(.leftMouseDown,in:window,point:start))
        first.mouseDragged(with:event(.leftMouseDragged,in:window,point:end))
        first.mouseUp(with:event(.leftMouseUp,in:window,point:end))
        XCTAssertEqual(selected,[0]);XCTAssertEqual(reordered,1);XCTAssertEqual(window.dragRequests,1)
    }
    func testTerminalDragSelectsActualVTTextWithoutMovingTheWindow() throws {
        let vt = try XCTUnwrap(hb_vt_new(4,80,0));defer { hb_vt_free(vt) }
        let window = DragRecordingWindow(contentRect:NSRect(x:100,y:100,width:800,height:300),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;window.isMovableByWindowBackground = false
        let terminal = TerminalView();terminal.extVt = vt
        defer { terminal.extVt = nil;window.close() }
        window.contentView = terminal
        let text = "copy this terminal text"
        text.withCString { hb_vt_feed(vt,$0,text.utf8.count) };_ = terminal.renderedRow(0)
        let original = window.frame,cell = terminal.cellSizePx()
        let start = terminal.convert(NSPoint(x:terminal.padX+cell.width*0.2,y:terminal.padY+cell.height/2),to:nil)
        let end = terminal.convert(NSPoint(x:terminal.padX+cell.width*4.2,y:terminal.padY+cell.height/2),to:nil)
        terminal.mouseDown(with:event(.leftMouseDown,in:window,point:start))
        terminal.mouseDragged(with:event(.leftMouseDragged,in:window,point:end))
        terminal.mouseUp(with:event(.leftMouseUp,in:window,point:end))
        XCTAssertEqual(terminal.accessibilitySelectedText(),"copy")
        XCTAssertEqual(window.frame,original);XCTAssertEqual(window.dragRequests,0)
    }
}
