import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TabCloseReleaseTests:XCTestCase {
    private final class VisibleWindow:NSWindow {
        override var isVisible:Bool { true }
    }
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture(_ body:(NSWindow,TabStrip,TermTab,TabCell)throws->Void) throws {
        let reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        let window=VisibleWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.alphaValue=0
        let root=NSView(frame:window.contentView!.bounds),strip=TabStrip(frame:NSRect(x:84,y:848,width:1250,height:52))
        window.contentView=root;root.addSubview(strip)
        let tab=TermTab(title:"Target",view:NSView()),peer=TermTab(title:"Peer",view:NSView())
        strip.tabs=[tab,peer];strip.selected=1;strip.displayMode = .never
        root.layoutSubtreeIfNeeded()
        defer { window.close();ViewEntrance.devReduceMotion=reduced }
        let cell=try XCTUnwrap(all(strip).compactMap { $0 as? TabCell }.first { $0.accessibilityIdentifier()=="tab-"+tab.id.uuidString })
        try body(window,strip,tab,cell)
    }
    private func event(_ type:NSEvent.EventType,_ point:NSPoint,_ window:NSWindow)->NSEvent {
        TestMouseEvent(type:type,point:point,host:window)
    }
    private final class TestMouseEvent:NSEvent {
        let eventType:NSEvent.EventType,point:NSPoint
        weak var host:NSWindow?
        init(type:NSEvent.EventType,point:NSPoint,host:NSWindow) { eventType=type;self.point=point;self.host=host;super.init() }
        required init?(coder:NSCoder) { nil }
        override var buttonNumber:Int { [.otherMouseDown,.otherMouseUp].contains(eventType) ? 2 : 0 }
        override var type:NSEvent.EventType { eventType }
        override var locationInWindow:NSPoint { point }
        override var window:NSWindow? { host }
        override var modifierFlags:NSEvent.ModifierFlags { [] }
    }
    private func closePoint(_ cell:TabCell)->NSPoint {
        let rect=TabItemLayout(rect:cell.bounds,hasDot:false,closable:true).close!
        return cell.convert(NSPoint(x:rect.midX,y:rect.midY),to:nil)
    }
    private func down(_ window:NSWindow,_ cell:TabCell) throws -> NSPoint {
        let point=closePoint(cell),root=try XCTUnwrap(window.contentView)
        let hit=try XCTUnwrap(root.hitTest(root.convert(point,from:nil)))
        XCTAssertTrue(hit === cell)
        hit.mouseDown(with:event(.leftMouseDown,point,window));return point
    }
    func testCloseWaitsForReleaseAndDoesNotSelectOrRepeat() throws {
        try fixture { window,strip,_,cell in
            var closed:[Int]=[],selected:[Int]=[];strip.onClose={ closed.append($0) };strip.onSelect={ selected.append($0) }
            let point=try down(window,cell)
            XCTAssertTrue(closed.isEmpty);XCTAssertTrue(selected.isEmpty)
            cell.mouseUp(with:event(.leftMouseUp,point,window))
            XCTAssertEqual(closed,[0]);XCTAssertTrue(selected.isEmpty)
            cell.mouseUp(with:event(.leftMouseUp,point,window));XCTAssertEqual(closed,[0])
        }
    }
    func testMiddleClickClosesTabBodyOnceWithoutSelectingOrDragging() throws {
        try fixture { window,strip,_,cell in
            var closed:[Int]=[],selected:[Int]=[]
            strip.onClose={ closed.append($0) };strip.onSelect={ selected.append($0) }
            let point=cell.convert(NSPoint(x:cell.bounds.midX,y:cell.bounds.midY),to:nil)
            let down=event(.otherMouseDown,point,window),up=event(.otherMouseUp,point,window)
            XCTAssertEqual(down.buttonNumber,2)
            cell.otherMouseDown(with:down)
            XCTAssertTrue(closed.isEmpty);XCTAssertTrue(selected.isEmpty)
            XCTAssertNil(strip.terminalDragSource)
            cell.otherMouseUp(with:up);cell.otherMouseUp(with:up)
            XCTAssertEqual(closed,[0]);XCTAssertTrue(selected.isEmpty)
        }
    }
    func testMiddleReleaseOutsideTabOrOnPinnedTabDoesNotClose() throws {
        try fixture { window,strip,tab,cell in
            var closed=0;strip.onClose={ _ in closed += 1 }
            let point=cell.convert(NSPoint(x:cell.bounds.midX,y:cell.bounds.midY),to:nil)
            cell.otherMouseDown(with:event(.otherMouseDown,point,window))
            cell.otherMouseUp(with:event(.otherMouseUp,NSPoint(x:0,y:0),window))
            XCTAssertEqual(closed,0)
            tab.closable=false
            cell.otherMouseDown(with:event(.otherMouseDown,point,window))
            cell.otherMouseUp(with:event(.otherMouseUp,point,window))
            XCTAssertEqual(closed,0)
        }
    }
    func testMiddleClickCanCloseCollapsedTabAcrossMetadataRefresh() throws {
        try fixture { window,strip,_,cell in
            var closed:[Int]=[];strip.onClose={ closed.append($0) }
            strip.displayMode = .always;strip.layoutSubtreeIfNeeded()
            let point=cell.convert(NSPoint(x:cell.bounds.midX,y:cell.bounds.midY),to:nil)
            cell.otherMouseDown(with:event(.otherMouseDown,point,window))
            strip.reloadMetadata();strip.layoutSubtreeIfNeeded()
            cell.otherMouseUp(with:event(.otherMouseUp,point,window))
            XCTAssertEqual(closed,[0])
        }
    }
    func testDragOutCancelsWithoutReorderAndReenterCanClose() throws {
        try fixture { window,strip,_,cell in
            var closed=0,selected=0,reordered=0
            strip.onClose={ _ in closed += 1 };strip.onSelect={ _ in selected += 1 };strip.onReorder={ _,_ in reordered += 1 }
            _=try down(window,cell)
            let outside=cell.convert(NSPoint(x:10,y:cell.bounds.midY),to:nil)
            cell.mouseDragged(with:event(.leftMouseDragged,outside,window));cell.mouseUp(with:event(.leftMouseUp,outside,window))
            XCTAssertEqual(closed,0);XCTAssertEqual(selected,0);XCTAssertEqual(reordered,0);XCTAssertNil(strip.terminalDragSource)
            let point=try down(window,cell)
            cell.mouseDragged(with:event(.leftMouseDragged,outside,window));cell.mouseDragged(with:event(.leftMouseDragged,point,window))
            cell.mouseUp(with:event(.leftMouseUp,point,window));XCTAssertEqual(closed,1);XCTAssertEqual(reordered,0)
        }
    }
    func testPendingCloseResolvesStableModelAfterReorder() throws {
        try fixture { window,strip,tab,cell in
            var closed:[UUID]=[];strip.onClose={ closed.append(strip.tabs[$0].id) }
            _=try down(window,cell);XCTAssertTrue(closed.isEmpty)
            strip.tabs.reverse();strip.layoutSubtreeIfNeeded()
            cell.mouseUp(with:event(.leftMouseUp,closePoint(cell),window))
            XCTAssertEqual(closed,[tab.id])
        }
    }
    func testRemovedReplacedHiddenDisabledCollapsedAndForeignTargetsCannotClose() throws {
        for state in ["removed","replaced","hidden","strip-hidden","disabled","collapsed","resigned","foreign-release","obscured"] {
            try fixture { window,strip,tab,cell in
                var closed=0;strip.onClose={ _ in closed += 1 }
                let point=try down(window,cell);XCTAssertEqual(closed,0,state)
                let foreign=NSWindow(contentRect:NSRect(x:0,y:0,width:400,height:300),styleMask:.borderless,backing:.buffered,defer:false)
                foreign.isReleasedWhenClosed=false;defer { foreign.close() }
                switch state {
                case "removed": strip.tabs.removeAll { $0 === tab }
                case "replaced":
                    let replacement=NewTab();replacement.adoptEmptyTabIdentity(tab.id);strip.tabs[0]=replacement
                case "hidden": cell.isHidden=true;cell.isHidden=false
                case "strip-hidden": strip.isHidden=true;strip.isHidden=false
                case "disabled": cell.isEnabled=false;cell.isEnabled=true
                case "collapsed": strip.displayMode = .always
                case "resigned": NotificationCenter.default.post(name:NSWindow.didResignKeyNotification,object:window)
                case "obscured": window.contentView!.addSubview(NSView(frame:window.contentView!.bounds))
                default: break
                }
                strip.layoutSubtreeIfNeeded()
                cell.mouseUp(with:event(.leftMouseUp,point,state=="foreign-release" ? foreign:window))
                XCTAssertEqual(closed,0,state)
            }
        }
    }
    func testOldDetachedOrForeignPressCannotArmClose() throws {
        for state in ["detached","disabled","hidden","foreign"] {
            try fixture { window,strip,_,cell in
                var closed=0;strip.onClose={ _ in closed += 1 };let point=closePoint(cell)
                let foreign=NSWindow(contentRect:NSRect(x:0,y:0,width:400,height:300),styleMask:.borderless,backing:.buffered,defer:false)
                foreign.isReleasedWhenClosed=false;defer { foreign.close() }
                if state=="detached" { cell.removeFromSuperview() }
                if state=="disabled" { cell.isEnabled=false }
                if state=="hidden" { cell.isHidden=true }
                cell.mouseDown(with:event(.leftMouseDown,point,state=="foreign" ? foreign:window))
                cell.mouseUp(with:event(.leftMouseUp,point,window));XCTAssertEqual(closed,0,state)
            }
        }
    }
    func testNewBodyPressReplacesPendingClose() throws {
        try fixture { window,strip,_,cell in
            var closed=0,selected=0;strip.onClose={ _ in closed += 1 };strip.onSelect={ _ in selected += 1 }
            let close=try down(window,cell),body=cell.convert(NSPoint(x:10,y:cell.bounds.midY),to:nil)
            cell.mouseDown(with:event(.leftMouseDown,body,window))
            cell.mouseUp(with:event(.leftMouseUp,close,window))
            XCTAssertEqual(closed,0);XCTAssertEqual(selected,1)
        }
    }
}
