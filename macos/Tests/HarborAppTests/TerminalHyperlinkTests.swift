import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalHyperlinkTests:XCTestCase {
    private final class Mouse:NSEvent {
        let eventType:NSEvent.EventType,point:NSPoint
        weak var host:NSWindow?
        init(_ type:NSEvent.EventType,_ p:NSPoint,_ w:NSWindow) { eventType=type;point=p;host=w;super.init() }
        required init?(coder:NSCoder) { nil }
        override var type:NSEvent.EventType { eventType }
        override var window:NSWindow? { host }
        override var locationInWindow:NSPoint { point }
        override var modifierFlags:NSEvent.ModifierFlags { .command }
    }
    func testCommandClickUsesTheCellLinkAndOpeningWaitsForRelease() throws {
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:600,height:200),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;defer { window.close() }
        let terminal=TerminalView(),vt=try XCTUnwrap(hb_vt_new(8,60,20))
        window.contentView=terminal;terminal.extVt=vt
        defer { terminal.extVt=nil;hb_vt_free(vt) }
        let text="\u{1b}]8;;https://example.com/path\u{7}display text\u{1b}]8;;\u{7}"
        text.withCString { hb_vt_feed(vt,$0,text.utf8.count) }
        let point=NSPoint(x:terminal.padX+3,y:terminal.padY+3),inWindow=terminal.convert(point,to:nil)
        XCTAssertEqual(terminal.hyperlink(at:point)?.absoluteString,"https://example.com/path")
        XCTAssertTrue(terminal.renderedRow(0)?.runs.contains { $0.underline == 1 } == true)
        var opened:[URL]=[];terminal.openLink={ opened.append($0);return true }
        terminal.mouseDown(with:Mouse(.leftMouseDown,inWindow,window));XCTAssertTrue(opened.isEmpty)
        terminal.mouseUp(with:Mouse(.leftMouseUp,inWindow,window));XCTAssertEqual(opened.count,1)
        terminal.mouseDown(with:Mouse(.leftMouseDown,inWindow,window))
        terminal.mouseDragged(with:Mouse(.leftMouseDragged,inWindow,window))
        terminal.mouseUp(with:Mouse(.leftMouseUp,inWindow,window));XCTAssertEqual(opened.count,1)
    }
}
