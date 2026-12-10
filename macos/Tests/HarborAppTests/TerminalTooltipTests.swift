import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalTooltipTests:XCTestCase {
    private final class PointerWindow:NSWindow {
        var pointer:NSPoint = .zero
        override var isVisible:Bool { true }
        override var mouseLocationOutsideOfEventStream:NSPoint { pointer }
    }
    private final class Mouse:NSEvent {
        let kind:NSEvent.EventType,point:NSPoint
        weak var host:NSWindow?
        init(_ kind:NSEvent.EventType,_ point:NSPoint,_ host:NSWindow) { self.kind = kind;self.point = point;self.host = host;super.init() }
        required init?(coder:NSCoder) { nil }
        override var type:NSEvent.EventType { kind }
        override var locationInWindow:NSPoint { point }
        override var window:NSWindow? { host }
        override var modifierFlags:NSEvent.ModifierFlags { [] }
        override var clickCount:Int { 1 }
        override var hasPreciseScrollingDeltas:Bool { false }
        override var deltaY:CGFloat { 1 }
    }
    private func feed(_ vt:OpaquePointer,_ text:String) { text.withCString { hb_vt_feed(vt,$0,text.utf8.count) } }
    private func link(_ url:String) -> String { "\u{1b}]8;;\(url)\u{7}link\u{1b}]8;;\u{7}" }
    private func fixture(_ body:(TerminalView,OpaquePointer,PointerWindow,NSPoint)throws->Void) throws {
        let window = PointerWindow(contentRect:NSRect(x:0,y:0,width:600,height:200),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        let terminal = TerminalView(),vt = try XCTUnwrap(hb_vt_new(8,60,20))
        defer { terminal.extVt = nil;hb_vt_free(vt);window.close() }
        window.contentView = terminal;terminal.extVt = vt
        feed(vt,link("https://example.com/first"))
        let local = NSPoint(x:terminal.padX+3,y:terminal.padY+3),point = terminal.convert(local,to:nil)
        window.pointer = point;terminal.mouseMoved(with:Mouse(.mouseMoved,point,window));terminal.updateTrackingAreas()
        try body(terminal,vt,window,point)
    }
    private func hint(_ terminal:TerminalView,at point:NSPoint,tag:NSView.ToolTipTag? = nil) throws -> String {
        terminal.scopedToolTip.view(terminal,stringForToolTip:try XCTUnwrap(tag ?? terminal.scopedToolTip.tag),point:terminal.convert(point,from:nil),userData:nil)
    }
    func testHintUsesTheLiveLinkedCellAndRejectsAPointerWhichAlreadyMoved() throws {
        try fixture { terminal,_,window,point in
            XCTAssertTrue(try hint(terminal,at:point).hasSuffix("https://example.com/first"))
            window.pointer = terminal.convert(NSPoint(x:terminal.padX+150,y:terminal.padY+3),to:nil)
            XCTAssertEqual(try hint(terminal,at:point),"")
            terminal.mouseExited(with:Mouse(.mouseExited,window.pointer,window))
            XCTAssertNil(terminal.toolTip);XCTAssertNil(terminal.scopedToolTip.tag)
        }
    }
    func testOutputWhichErasesOrReplacesTheLinkRejectsEvenAPendingPreRedrawCallback() throws {
        try fixture { terminal,vt,window,point in
            let tag = try XCTUnwrap(terminal.scopedToolTip.tag)
            feed(vt,"\u{1b}[H\u{1b}[2Kplain")
            XCTAssertEqual(try hint(terminal,at:point,tag:tag),"")
            feed(vt,"\u{1b}[H\u{1b}[2K"+link("https://example.com/second"))
            XCTAssertEqual(try hint(terminal,at:point,tag:tag),"")
            terminal.poke();XCTAssertNil(terminal.toolTip);XCTAssertNil(terminal.scopedToolTip.tag)
            terminal.mouseMoved(with:Mouse(.mouseMoved,point,window))
            XCTAssertTrue(try hint(terminal,at:point).hasSuffix("https://example.com/second"))
        }
    }
    func testReplacingTheExternalVtOrSessionCannotReuseItsHover() throws {
        try fixture { terminal,_,window,point in
            let tag = try XCTUnwrap(terminal.scopedToolTip.tag),other = try XCTUnwrap(hb_vt_new(8,60,20))
            defer { terminal.extVt = nil;hb_vt_free(other) }
            feed(other,link("https://example.com/other"));terminal.extVt = other
            XCTAssertNil(terminal.toolTip);XCTAssertNil(terminal.scopedToolTip.tag)
            XCTAssertEqual(try hint(terminal,at:point,tag:tag),"")
            terminal.mouseMoved(with:Mouse(.mouseMoved,point,window));XCTAssertNotNil(terminal.toolTip)
            let session = Session(shell:"/usr/bin/true",rows:8,cols:60,scrollback:20)
            defer { terminal.session = nil;session.close() }
            terminal.session = session
            XCTAssertNil(terminal.toolTip);XCTAssertNil(terminal.scopedToolTip.tag)
        }
    }
    func testScrollingFontChangesPressesHidingAndDetachmentRequireANewHover() throws {
        try fixture { terminal,_,window,point in
            terminal.scrollWheel(with:Mouse(.scrollWheel,point,window));XCTAssertNil(terminal.toolTip)
            terminal.mouseMoved(with:Mouse(.mouseMoved,point,window));XCTAssertNotNil(terminal.toolTip)
            terminal.fontSize += 1;XCTAssertNil(terminal.toolTip)
            terminal.mouseMoved(with:Mouse(.mouseMoved,point,window));XCTAssertNotNil(terminal.toolTip)
            terminal.mouseDown(with:Mouse(.leftMouseDown,point,window));XCTAssertNil(terminal.toolTip)
            terminal.mouseUp(with:Mouse(.leftMouseUp,point,window))
            terminal.mouseMoved(with:Mouse(.mouseMoved,point,window));XCTAssertNotNil(terminal.toolTip)
            terminal.isHidden = true;XCTAssertNil(terminal.toolTip);XCTAssertNil(terminal.scopedToolTip.tag)
            terminal.isHidden = false;XCTAssertNil(terminal.scopedToolTip.tag)
            terminal.mouseMoved(with:Mouse(.mouseMoved,point,window));XCTAssertNotNil(terminal.toolTip)
            window.contentView = NSView();XCTAssertNil(terminal.toolTip);XCTAssertNil(terminal.scopedToolTip.tag)
        }
    }
}
