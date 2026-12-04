import AppKit
import XCTest
@testable import Harbor

final class WorkspaceDragCursorTests:XCTestCase {
    private final class Calls { var values:[String] = [] }
    private final class Cursor:NSCursor {
        let name:String,log:Calls
        var pushes=0,pops=0,sets=0
        init(_ name:String,log:Calls) {
            self.name=name;self.log=log
            super.init(image:NSCursor.closedHand.image,hotSpot:NSCursor.closedHand.hotSpot)
        }
        required init(coder:NSCoder) { name="decoded";log=Calls();super.init(coder:coder) }
        override func push() { pushes+=1;log.values.append(name+".push") }
        override func pop() { pops+=1;log.values.append(name+".pop") }
        override func set() { sets+=1 }
    }
    private final class Window:NSWindow {
        var simulatedVisible=true,disables=0,enables=0
        override var isVisible:Bool { simulatedVisible }
        override func disableCursorRects() { disables+=1;super.disableCursorRects() }
        override func enableCursorRects() { enables+=1;super.enableCursorRects() }
    }
    private func window() -> Window {
        let window=Window(contentRect:NSRect(x:0,y:0,width:600,height:180),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;return window
    }
    private func event(_ type:NSEvent.EventType,x:CGFloat,window:NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with:type,location:NSPoint(x:x,y:100),modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseUp ? 0 : 1)!
    }
    func testRepeatingAndChangingWindowsBalancesCursorAndRestoresOnlyTheOriginatingWindow() {
        let a=window(),b=window(),other=window(),cursor=Cursor("drag",log:Calls()),feedback=WorkspaceDragCursor(cursor:cursor)
        defer { feedback.clear();a.close();b.close();other.close() }
        XCTAssertTrue(a.areCursorRectsEnabled);feedback.begin(in:a)
        XCTAssertTrue(feedback.isActive);XCTAssertFalse(a.areCursorRectsEnabled);XCTAssertTrue(other.areCursorRectsEnabled)
        XCTAssertEqual(cursor.pushes,1);feedback.begin(in:a);feedback.update()
        XCTAssertEqual(a.disables,1);XCTAssertEqual(cursor.pushes,1);XCTAssertGreaterThan(cursor.sets,1)
        feedback.begin(in:b)
        XCTAssertTrue(a.areCursorRectsEnabled);XCTAssertFalse(b.areCursorRectsEnabled)
        XCTAssertEqual(cursor.pushes,2);XCTAssertEqual(cursor.pops,1)
        feedback.clear();feedback.clear()
        XCTAssertFalse(feedback.isActive);XCTAssertTrue(b.areCursorRectsEnabled)
        XCTAssertEqual(cursor.pops,2);XCTAssertEqual(a.enables,1);XCTAssertEqual(b.enables,1)
        XCTAssertEqual(other.disables,0);XCTAssertEqual(other.enables,0)
    }
    func testPreexistingCursorRectDisableIsNotEnabledByDragCleanup() {
        let window=window(),cursor=Cursor("drag",log:Calls()),feedback=WorkspaceDragCursor(cursor:cursor)
        defer { feedback.clear();window.enableCursorRects();window.close() }
        window.disableCursorRects();feedback.begin(in:window);feedback.clear()
        XCTAssertFalse(window.areCursorRectsEnabled);XCTAssertEqual(window.disables,1);XCTAssertEqual(window.enables,0)
        XCTAssertEqual(cursor.pushes,1);XCTAssertEqual(cursor.pops,1)
    }
    func testHeaderHandsOffItsPressedCursorBeforeDragAndCancelCannotDispatchAStaleDrop() {
        let window=window(),log=Calls(),press=Cursor("press",log:log),drag=Cursor("drag",log:log),feedback=WorkspaceDragCursor(cursor:drag)
        let header=WorkspacePaneHeader(frame:NSRect(x:0,y:80,width:180,height:32),cursor:press),text=NSTextView(frame:NSRect(x:200,y:0,width:300,height:160)),field=NSTextField(string:"Existing field")
        let root=NSView(frame:window.contentView!.bounds);root.addSubview(header);root.addSubview(text);root.addSubview(field);window.contentView=root
        text.string="Existing terminal selection";let selected=NSRange(location:2,length:7);text.setSelectedRange(selected)
        field.isEditable=true;field.isSelectable=true
        defer { header.onDragBegin=nil;header.onDragCancelled=nil;header.onDrag=nil;feedback.clear();window.close() }
        var drops=0
        header.onDragBegin={feedback.begin(in:window)};header.onDragCancelled={feedback.clear()}
        header.onDrag={_,ended in if ended { drops+=1;feedback.clear() } else { feedback.update() } }
        header.mouseDown(with:event(.leftMouseDown,x:0,window:window));header.mouseDragged(with:event(.leftMouseDragged,x:7,window:window))
        XCTAssertEqual(log.values,["press.push"]);XCTAssertFalse(feedback.isActive);XCTAssertTrue(window.areCursorRectsEnabled)
        header.mouseDragged(with:event(.leftMouseDragged,x:8,window:window))
        XCTAssertEqual(log.values,["press.push","press.pop","drag.push"]);XCTAssertFalse(window.areCursorRectsEnabled)
        header.mouseDragged(with:event(.leftMouseDragged,x:250,window:window))
        XCTAssertEqual(text.selectedRange(),selected);XCTAssertTrue(field.isEditable);XCTAssertTrue(field.isSelectable)
        header.cancelDragTracking();header.mouseUp(with:event(.leftMouseUp,x:250,window:window))
        XCTAssertEqual(drops,0);XCTAssertFalse(feedback.isActive);XCTAssertTrue(window.areCursorRectsEnabled)
        XCTAssertEqual(press.pushes,press.pops);XCTAssertEqual(drag.pushes,drag.pops)
        header.mouseDown(with:event(.leftMouseDown,x:0,window:window));header.mouseDragged(with:event(.leftMouseDragged,x:8,window:window));header.mouseUp(with:event(.leftMouseUp,x:8,window:window))
        XCTAssertEqual(drops,1);XCTAssertEqual(text.selectedRange(),selected)
        XCTAssertEqual(press.pushes,press.pops);XCTAssertEqual(drag.pushes,drag.pops);XCTAssertTrue(window.areCursorRectsEnabled)
    }
    func testInvisibleWindowHideAndDeinitNeverLeaveCursorTrackingDisabled() {
        let window=window(),cursor=Cursor("drag",log:Calls());var feedback:WorkspaceDragCursor?=WorkspaceDragCursor(cursor:cursor)
        defer { feedback?.clear();window.close() }
        window.simulatedVisible=false;feedback?.begin(in:window)
        XCTAssertEqual(cursor.pushes,0);XCTAssertTrue(window.areCursorRectsEnabled);XCTAssertFalse(feedback?.isActive ?? true)
        window.simulatedVisible=true;feedback?.begin(in:window);XCTAssertEqual(cursor.pushes,1)
        window.simulatedVisible=false;feedback?.update();XCTAssertFalse(feedback?.isActive ?? true)
        XCTAssertTrue(window.areCursorRectsEnabled);XCTAssertEqual(cursor.pops,1)
        window.simulatedVisible=true;feedback?.begin(in:window);feedback=nil
        XCTAssertEqual(cursor.pushes,2);XCTAssertEqual(cursor.pops,2);XCTAssertTrue(window.areCursorRectsEnabled)
    }
    func testPendingHeaderPressReleasesItsCursorOnWindowLifecycleBeforeActivation() {
        let window=window(),cursor=Cursor("press",log:Calls()),header=WorkspacePaneHeader(frame:NSRect(x:0,y:80,width:180,height:32),cursor:cursor)
        window.contentView!.addSubview(header)
        var begins=0,drops=0
        header.onDragBegin={ begins += 1 };header.onDrag={ _,ended in if ended { drops += 1 } }
        defer { header.cancelDragTracking();window.close() }
        for name in [NSWindow.didResignKeyNotification,NSWindow.didMiniaturizeNotification,NSWindow.willCloseNotification] {
            header.mouseDown(with:event(.leftMouseDown,x:0,window:window))
            XCTAssertEqual(cursor.pushes,cursor.pops+1)
            NotificationCenter.default.post(name:name,object:window)
            XCTAssertEqual(cursor.pushes,cursor.pops)
            header.mouseDragged(with:event(.leftMouseDragged,x:8,window:window));header.mouseUp(with:event(.leftMouseUp,x:8,window:window))
        }
        XCTAssertEqual(begins,0);XCTAssertEqual(drops,0);XCTAssertTrue(window.areCursorRectsEnabled)
    }
}
