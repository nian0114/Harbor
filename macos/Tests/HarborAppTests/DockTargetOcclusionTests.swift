import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class DockTargetOcclusionTests:AppControllerTestCase {
    private final class IdleLeaf:TermTab { override func startSession() {} }
    private func fixture(tabs:Bool,_ body:(MainWindow,WsTab,WsTab?,NSView,NSPoint,NSPoint)throws->Void) throws {
        let reduce=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900));window.alphaValue=1;window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        var sessions:[Session]=[]
        let source:WsTab,peer:WsTab?
        if tabs {
            let leaves=(0..<2).map { _ in TermTab.local(rows:24,cols:80) };sessions=(0..<2).map { _ in Session(shell:"/bin/cat",rows:24,cols:80,scrollback:100) }
            for (leaf,session) in zip(leaves,sessions) { leaf.session=session;leaf.term?.session=session }
            source=WsTab(leaf:leaves[0]);peer=WsTab(leaf:leaves[1])
            window.appendTransferredTab(source);window.appendTransferredTab(peer!);window.selectTab(peer!);window.applySettings()
        } else {
            window.openWorkspace(leaves:[IdleLeaf(title:"Source",view:NSView()),IdleLeaf(title:"Peer",view:NSView())]);source=window.tabs[window.selTab] as! WsTab;peer=nil
        }
        let root=try XCTUnwrap(window.contentView);root.layoutSubtreeIfNeeded()
        let sender:NSView,start:NSPoint,target:NSPoint
        if tabs {
            let r=try XCTUnwrap(window.strip.rectForTab(source.id));start=NSPoint(x:r.minX+20,y:r.midY)
            sender=try XCTUnwrap(WindowOverlay.hit(in:window,at:start) as? TabCell)
            let p=try XCTUnwrap(window.strip.rectForTab(peer!.id));target=NSPoint(x:p.minX+20,y:p.midY)
        } else {
            let leaf=source.ws.leavesList[0],pane=try XCTUnwrap(leaf.view.superview)
            sender=try XCTUnwrap(pane.subviews.compactMap { $0 as? WorkspacePaneHeader }.first)
            start=sender.convert(NSPoint(x:20,y:sender.bounds.midY),to:nil)
            let targetPane=try XCTUnwrap(source.ws.leavesList[1].view.superview);target=targetPane.convert(NSPoint(x:targetPane.bounds.midX,y:targetPane.bounds.midY),to:nil)
            XCTAssertTrue(WindowOverlay.hit(in:window,at:start) === sender)
        }
        defer {
            Palette.close(in:window,restoreFocus:false);VMenu.close();OperationFeedback.dismissAll(in:window)
            window.cancelDocking();window.close();sessions.forEach { $0.close() };ViewEntrance.devReduceMotion=reduce
        }
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.15))
        sender.mouseDown(with:event(.leftMouseDown,start,window));sender.mouseDragged(with:event(.leftMouseDragged,NSPoint(x:start.x+(tabs ? 10:8),y:start.y),window))
        XCTAssertTrue(window.hasWorkspaceDragFeedback)
        try body(window,source,peer,sender,start,target)
    }
    private func event(_ type:NSEvent.EventType,_ p:NSPoint,_ window:NSWindow)->NSEvent {
        NSEvent.mouseEvent(with:type,location:p,modifierFlags:[],timestamp:1,windowNumber:window.windowNumber,context:nil,eventNumber:17,clickCount:1,pressure:type == .leftMouseUp ? 0:1)!
    }
    private func tree(_ node:WsModel.Node)->String {
        if let id=node.leafId { return id.uuidString }
        return "\(node.horizontal):\(node.frac)[\(node.a.map(tree) ?? "")][\(node.b.map(tree) ?? "")]"
    }
    private func toast(_ window:MainWindow,from source:NSView)throws->(SftpToast,NSPoint) {
        let card=SftpToast(text:"Feedback covers this target",ttl:600,reduceMotion:{true});OperationFeedback.show(card,from:source)
        window.contentView!.layoutSubtreeIfNeeded();let p=card.convert(NSPoint(x:card.bounds.midX,y:card.bounds.midY),to:nil)
        XCTAssertTrue(WindowOverlay.hit(in:window,at:p) === card);return(card,p)
    }
    func testPaletteScrimBlocksPaneSwapAndClearsItsPreview() throws {
        try fixture(tabs:false) { window,source,_,sender,_,target in
            let ids=source.ws.leavesList.map(\.wsLeafId)
            Palette.open(in:window);window.contentView!.layoutSubtreeIfNeeded()
            XCTAssertTrue(WindowOverlay.hit(in:window,at:target) is Palette)
            XCTAssertNil(source.ws.paneAt(target))
            sender.mouseDragged(with:event(.leftMouseDragged,target,window));XCTAssertNil(window.dockPreview.superview)
            sender.mouseUp(with:event(.leftMouseUp,target,window));XCTAssertEqual(source.ws.leavesList.map(\.wsLeafId),ids)
            XCTAssertTrue(Palette.isOpen(in:window))
        }
    }
    func testMenuAndToastBlockOnlyTheCoveredPaneHitRegion() throws {
        for kind in ["menu","toast","menu-dismiss"] {
            try fixture(tabs:false) { window,source,_,sender,_,target in
                let ids=source.ws.leavesList.map(\.wsLeafId),originalTree=tree(source.ws.model.root),leaf=source.ws.leavesList[1]
                let point:NSPoint
                if kind.hasPrefix("menu") {
                    let anchor=NSView(frame:NSRect(x:target.x-20,y:target.y+40,width:20,height:20));window.contentView!.addSubview(anchor)
                    VMenu.show(anchor:anchor,entries:[VMenuEntry("Disabled",enabled:false),VMenuEntry("Action")]);window.contentView!.layoutSubtreeIfNeeded()
                    let menu=try XCTUnwrap(window.contentView!.subviews.compactMap { $0 as? VMenuPanel }.first)
                    point=menu.convert(NSPoint(x:menu.bounds.midX,y:menu.bounds.midY),to:nil)
                    let hit=try XCTUnwrap(WindowOverlay.hit(in:window,at:point));XCTAssertTrue(hit === menu || hit.isDescendant(of:menu))
                } else { point=try toast(window,from:leaf.view).1 }
                let pane=try XCTUnwrap(leaf.view.superview),rect=pane.convert(pane.bounds,to:nil);XCTAssertTrue(rect.contains(point))
                XCTAssertNil(source.ws.paneAt(point),kind)
                let uncovered=NSPoint(x:rect.minX+30,y:rect.minY+80)
                XCTAssertEqual(source.ws.paneAt(uncovered)?.0,leaf.wsLeafId)
                sender.mouseDragged(with:event(.leftMouseDragged,point,window));XCTAssertNil(window.dockPreview.superview,kind)
                if kind=="menu-dismiss" { VMenu.close() }
                sender.mouseUp(with:event(.leftMouseUp,point,window));XCTAssertEqual(source.ws.leavesList.map(\.wsLeafId),ids,kind)
                XCTAssertEqual(tree(source.ws.model.root),originalTree,kind)
            }
        }
    }
    func testPaletteCannotMergeOrReorderTabsUnderItsScrim() throws {
        try fixture(tabs:true) { window,_,peer,sender,_,target in
            let ids=window.tabs.map(\.id),active=window.tabs[window.selTab].id
            Palette.open(in:window);window.contentView!.layoutSubtreeIfNeeded()
            XCTAssertTrue(WindowOverlay.hit(in:window,at:target) is Palette);XCTAssertNil(window.strip.tabAt(target))
            sender.mouseDragged(with:event(.leftMouseDragged,target,window));XCTAssertNil(window.strip.terminalMergeTarget)
            XCTAssertEqual(window.tabs.map(\.id),ids)
            sender.mouseUp(with:event(.leftMouseUp,target,window))
            XCTAssertEqual(window.tabs.map(\.id),ids);XCTAssertEqual(peer?.ws.paneCount,1);XCTAssertEqual(window.tabs[window.selTab].id,active)
            XCTAssertTrue(Palette.isOpen(in:window))
        }
    }
    func testToastCardBlocksTabBodyDropWithoutSelectingItsSource() throws {
        try fixture(tabs:true) { window,source,peer,sender,_,_ in
            let peer=try XCTUnwrap(peer),ids=window.tabs.map(\.id),active=window.tabs[window.selTab].id
            let (card,point)=try toast(window,from:peer.view)
            XCTAssertNil(peer.ws.paneAt(point))
            sender.mouseDragged(with:event(.leftMouseDragged,point,window));XCTAssertNil(window.dockPreview.superview)
            sender.mouseUp(with:event(.leftMouseUp,point,window))
            XCTAssertEqual(window.tabs.map(\.id),ids);XCTAssertEqual(window.tabs[window.selTab].id,active);XCTAssertEqual(peer.ws.paneCount,1)
            XCTAssertTrue(window.tabs.contains { $0 === source });XCTAssertEqual(card.phase,.visible)
        }
    }
    func testTransparentToastHostGapStillAllowsATabTargetMerge() throws {
        try fixture(tabs:true) { window,source,peer,sender,_,target in
            let peer=try XCTUnwrap(peer);_=try toast(window,from:peer.view)
            XCTAssertTrue(window.strip.tabAt(target) === peer)
            sender.mouseDragged(with:event(.leftMouseDragged,target,window));XCTAssertEqual(window.strip.terminalMergeTarget,peer.id)
            sender.mouseUp(with:event(.leftMouseUp,target,window));XCTAssertEqual(peer.ws.paneCount,2);XCTAssertFalse(window.tabs.contains { $0 === source })
        }
    }
    func testTransparentToastHostGapStillAllowsABodyDock() throws {
        try fixture(tabs:true) { window,source,peer,sender,_,_ in
            let peer=try XCTUnwrap(peer);_=try toast(window,from:peer.view)
            let leaf=try XCTUnwrap(peer.ws.focusedLeaf),pane=try XCTUnwrap(leaf.view.superview),p=pane.convert(NSPoint(x:40,y:80),to:nil)
            XCTAssertEqual(peer.ws.paneAt(p)?.0,leaf.wsLeafId)
            sender.mouseDragged(with:event(.leftMouseDragged,p,window));XCTAssertNotNil(window.dockPreview.superview)
            sender.mouseUp(with:event(.leftMouseUp,p,window));XCTAssertEqual(peer.ws.paneCount,2);XCTAssertFalse(window.tabs.contains { $0 === source })
        }
    }
    func testDismissingAPaletteDoesNotRevalidateTheLastCoveredTabMove() throws {
        try fixture(tabs:true) { window,_,peer,sender,_,target in
            let ids=window.tabs.map(\.id),active=window.tabs[window.selTab].id
            Palette.open(in:window);window.contentView!.layoutSubtreeIfNeeded()
            sender.mouseDragged(with:event(.leftMouseDragged,target,window))
            Palette.close(in:window,restoreFocus:false)
            sender.mouseUp(with:event(.leftMouseUp,target,window))
            XCTAssertEqual(window.tabs.map(\.id),ids);XCTAssertEqual(window.tabs[window.selTab].id,active)
            XCTAssertEqual(peer?.ws.paneCount,1);XCTAssertFalse(window.hasWorkspaceDragFeedback)
        }
    }
    func testANewUncoveredMoveCanRevalidateAPaneOrTabDrop() throws {
        for tabs in [false,true] {
            try fixture(tabs:tabs) { window,source,peer,sender,_,target in
                let original=tree(source.ws.model.root)
                Palette.open(in:window);window.contentView!.layoutSubtreeIfNeeded()
                sender.mouseDragged(with:event(.leftMouseDragged,target,window))
                Palette.close(in:window,restoreFocus:false)
                sender.mouseDragged(with:event(.leftMouseDragged,target,window))
                if tabs { XCTAssertEqual(window.strip.terminalMergeTarget,peer?.id) }
                else { XCTAssertNotNil(window.dockPreview.superview) }
                sender.mouseUp(with:event(.leftMouseUp,target,window))
                if let peer { XCTAssertEqual(peer.ws.paneCount,2);XCTAssertFalse(window.tabs.contains { $0 === source }) }
                else { XCTAssertNotEqual(tree(source.ws.model.root),original) }
            }
        }
    }
    func testOverlayAppearingOnlyAtReleaseStillBlocksTheDrop() throws {
        for tabs in [false,true] {
            try fixture(tabs:tabs) { window,source,peer,sender,_,target in
                let ids=window.tabs.map(\.id),original=tree(source.ws.model.root),active=window.tabs[window.selTab].id
                sender.mouseDragged(with:event(.leftMouseDragged,target,window))
                Palette.open(in:window);window.contentView!.layoutSubtreeIfNeeded()
                sender.mouseUp(with:event(.leftMouseUp,target,window))
                XCTAssertEqual(window.tabs.map(\.id),ids);XCTAssertEqual(tree(source.ws.model.root),original)
                XCTAssertEqual(window.tabs[window.selTab].id,active)
                if let peer { XCTAssertEqual(peer.ws.paneCount,1) }
            }
        }
    }
    func testCoveredNonMergeableTabCannotFallBackToOrdinaryReorderOrSelection() throws {
        try fixture(tabs:true) { window,source,_,sender,_,target in
            source.ws.focusedLeaf?.session=nil
            source.ws.focusedLeaf?.term?.session=nil
            XCTAssertFalse(window.canDragTerminalTab(source.id))
            let ids=window.tabs.map(\.id),active=window.tabs[window.selTab].id
            Palette.open(in:window);window.contentView!.layoutSubtreeIfNeeded()
            sender.mouseDragged(with:event(.leftMouseDragged,target,window))
            XCTAssertEqual(window.tabs.map(\.id),ids)
            sender.mouseUp(with:event(.leftMouseUp,target,window))
            XCTAssertEqual(window.tabs.map(\.id),ids);XCTAssertEqual(window.tabs[window.selTab].id,active)
        }
    }
    func testAttachedSheetDisablesParentDropTargets() throws {
        for tabs in [false,true] {
            try fixture(tabs:tabs) { window,source,peer,sender,_,target in
                let modal=HModal(title:"Drop target is covered")
                modal.present(kind:"dock-occlusion-fixture",in:window) { _ in }
                defer { modal.dismiss(false) }
                XCTAssertNotNil(window.attachedSheet)
                if tabs { XCTAssertNil(window.strip.tabAt(target)) }
                else { XCTAssertNil(source.ws.paneAt(target)) }
                let ids=window.tabs.map(\.id),original=tree(source.ws.model.root),active=window.tabs[window.selTab].id
                sender.mouseDragged(with:event(.leftMouseDragged,target,window));sender.mouseUp(with:event(.leftMouseUp,target,window))
                XCTAssertEqual(window.tabs.map(\.id),ids);XCTAssertEqual(tree(source.ws.model.root),original)
                XCTAssertEqual(window.tabs[window.selTab].id,active)
                if let peer { XCTAssertEqual(peer.ws.paneCount,1) }
            }
        }
    }
}
