import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspacePaneRoutingTests:XCTestCase {
    private final class Leaf:TermTab {
        var watches=0,reconnections=0,dead=false
        override var shareHost:String { title+".example" }
        override var wsDead:Bool { dead }
        override func openWatch() { watches+=1 }
        override func wsReconnect() { reconnections+=1 }
    }
    private func hover(_ leaf:TermTab) throws -> WorkspacePaneView {
        let pane=try XCTUnwrap(leaf.view.superview as? WorkspacePaneView)
        pane.mouseEntered(with:try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0)))
        return pane
    }
    private func button(_ id:String, for leaf:TermTab) throws -> NSButton {
        try XCTUnwrap(try hover(leaf).actionGroup?.arrangedSubviews.first { $0.accessibilityIdentifier() == id } as? NSButton)
    }

    func testShareFromEitherHeaderUsesFocusedSessionAndMetadataWithoutChangingFocus() throws {
        let a=Leaf(title:"left",view:NSView()),b=Leaf(title:"right",view:NSView())
        a.session=Session(shell:"/bin/sh",rows:24,cols:80,scrollback:100)
        b.session=Session(shell:"/bin/sh",rows:24,cols:80,scrollback:100)
        defer { a.kill();b.kill() }
        var calls:[(Session,String,String,MainWindow?)]=[]
        let ws=Workspace(seed:a,presentShare:{ calls.append(($0,$1,$2,$3)) })
        ws.view.frame=NSRect(x:0,y:0,width:1400,height:848)
        XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right))
        for focused in [a,b] { for clicked in [a,b] {
            ws.focus(try XCTUnwrap(ws.model.leaf(focused.wsLeafId)),grab:false)
            let revision=ws.focusRevision,count=calls.count
            try button("pane-share",for:clicked).performClick(nil)
            XCTAssertEqual(calls.count,count+1)
            let call=try XCTUnwrap(calls.last)
            XCTAssertTrue(call.0 === focused.session)
            XCTAssertEqual(call.1,focused.shareTitle);XCTAssertEqual(call.2,focused.shareHost)
            XCTAssertNil(call.3)
            XCTAssertTrue(ws.focusedLeaf === focused);XCTAssertEqual(ws.focusRevision,revision)
        } }
        a.kill();a.session=nil
        ws.focus(try XCTUnwrap(ws.model.leaf(b.wsLeafId)),grab:false)
        let count=calls.count
        try button("pane-share",for:a).performClick(nil)
        XCTAssertEqual(calls.count,count+1,"An unconnected real pane header still addresses the focused session")
        XCTAssertTrue(calls.last?.0 === b.session)
    }

    func testShareDoesNotFallBackToClickedPaneWhenFocusedSlotHasNoSession() throws {
        let a=Leaf(title:"live",view:NSView()),picker=WorkspacePickerTab()
        a.session=Session(shell:"/bin/sh",rows:24,cols:80,scrollback:100);defer { a.kill() }
        var count=0
        let ws=Workspace(seed:a,presentShare:{ _,_,_,_ in count+=1 })
        ws.view.frame=NSRect(x:0,y:0,width:1400,height:848)
        XCTAssertTrue(ws.insertPane(picker,beside:a.wsLeafId,zone:.right))
        let revision=ws.focusRevision
        try button("pane-share",for:a).performClick(nil)
        XCTAssertEqual(count,0);XCTAssertTrue(ws.focusedLeaf === picker)
        XCTAssertEqual(ws.focusRevision,revision);XCTAssertNil(picker.session)
    }

    func testRemovedHeaderCannotDispatchALateShareRequest() throws {
        let a=Leaf(title:"kept",view:NSView()),b=Leaf(title:"removed",view:NSView())
        a.session=Session(shell:"/bin/sh",rows:24,cols:80,scrollback:100)
        b.session=Session(shell:"/bin/sh",rows:24,cols:80,scrollback:100)
        defer { a.kill();b.kill() }
        var count=0
        let ws=Workspace(seed:a,presentShare:{ _,_,_,_ in count+=1 })
        ws.view.frame=NSRect(x:0,y:0,width:1400,height:848)
        XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right))
        let stale=try button("pane-share",for:b)
        XCTAssertTrue(ws.closeLeaf(b.wsLeafId))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(stale.action),to:stale.target,from:stale))
        XCTAssertEqual(count,0);XCTAssertTrue(ws.focusedLeaf === a)
    }

    func testWatchAndReconnectUseClickedLeafAndDoNotFocusIt() throws {
        let a=Leaf(title:"left",view:NSView()),b=Leaf(title:"right",view:NSView())
        let ws=Workspace(seed:a,metadataVisibility:{ true });ws.view.frame=NSRect(x:0,y:0,width:1400,height:848)
        b.dead=true
        XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right))
        ws.focus(try XCTUnwrap(ws.model.leaf(a.wsLeafId)),grab:false)
        let revision=ws.focusRevision
        let reconnect=try button("pane-reconn",for:b);XCTAssertFalse(reconnect.isHidden)
        try button("pane-watch",for:b).performClick(nil);reconnect.performClick(nil)
        XCTAssertEqual(a.watches,0);XCTAssertEqual(a.reconnections,0)
        XCTAssertEqual(b.watches,1);XCTAssertEqual(b.reconnections,1)
        XCTAssertTrue(ws.focusedLeaf === a);XCTAssertEqual(ws.focusRevision,revision)
        b.dead=false;b.onChange?()
        let deadline = Date(timeIntervalSinceNow:1)
        while !reconnect.isHidden && Date() < deadline {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
        }
        XCTAssertTrue(reconnect.isHidden)
    }
}
