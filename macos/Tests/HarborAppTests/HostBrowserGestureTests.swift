import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class HostBrowserGestureTests:XCTestCase {
    private func spin(_ seconds:TimeInterval) { RunLoop.main.run(until:Date(timeIntervalSinceNow:seconds));CATransaction.flush() }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func event(_ type:NSEvent.EventType,_ point:NSPoint = .zero,count:Int=1,window:NSWindow?=nil) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
            windowNumber:window?.windowNumber ?? 0,context:nil,eventNumber:0,clickCount:count,pressure:type == .leftMouseUp ? 0 : 1))
    }
    func testDoubleClickCancelsDelayedSingleWithoutFlashingDrawer() throws {
        let gesture=HostBrowserGesture();gesture.hit={ _ in "host" }
        var opened=0,connected=0;gesture.onSingle={ _ in opened+=1 };gesture.onDouble={ _ in connected+=1 }
        gesture.handle(try event(.leftMouseDown));gesture.handle(try event(.leftMouseUp));XCTAssertEqual(opened,0)
        gesture.handle(try event(.leftMouseDown,count:2));gesture.handle(try event(.leftMouseUp,count:2))
        spin(max(0.22,NSEvent.doubleClickInterval)+0.05)
        XCTAssertEqual(opened,0);XCTAssertEqual(connected,1)
        gesture.click("host",count:1);spin(max(0.22,NSEvent.doubleClickInterval)+0.05);XCTAssertEqual(opened,1)
    }
    func testEarlyMovementCancelsLongPressAndLongPressNeverTriggersClick() throws {
        let gesture=HostBrowserGesture();gesture.hit={ _ in "host" }
        var begun=0,clicks=0,committed:[Bool]=[]
        gesture.onBegin={ _,_ in begun+=1 };gesture.onSingle={ _ in clicks+=1 };gesture.onEnd={ commit,_ in committed.append(commit) }
        gesture.handle(try event(.leftMouseDown));gesture.handle(try event(.leftMouseDragged,NSPoint(x:20,y:0)))
        spin(0.28);gesture.handle(try event(.leftMouseUp));XCTAssertEqual(begun,0)
        gesture.handle(try event(.leftMouseDown));spin(0.28);XCTAssertEqual(begun,1)
        gesture.handle(try event(.leftMouseUp));spin(NSEvent.doubleClickInterval+0.05)
        XCTAssertEqual(committed,[true]);XCTAssertEqual(clicks,0)
    }
    private func withPage(_ body:(NSWindow,HostsPage,[String]) throws -> Void) throws {
        let prefix="HostGesture-"+UUID().uuidString;var ids:[String]=[]
        let store=HostStore()
        for suffix in ["A","B","C"] {
            var host=HostRec(id:"");host.name=prefix+suffix;host.proto="local";host.os="local"
            ids.append(hb_obj_id(try XCTUnwrap(store.apply(host))).str)
        }
        defer { ids.forEach { Vault.shared.delete($0) } }
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1100,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let page=HostsPage(frame:window.contentView!.bounds);window.contentView=page;page.devSearch(prefix)
        window.makeKeyAndOrderFront(nil);window.contentView!.layoutSubtreeIfNeeded();spin(0.05)
        defer { page.closeDrawer();window.close() }
        try body(window,page,ids)
    }
    private func point(_ index:Int,in page:HostsPage,list:Bool,after:Bool=false) throws -> NSPoint {
        page.layoutSubtreeIfNeeded()
        if list {
            let table=try XCTUnwrap(all(page).compactMap { $0 as? NSTableView }.first)
            let rect=table.rect(ofRow:index)
            return table.convert(NSPoint(x:80,y:rect.minY+rect.height*(after ? 0.75 : 0.3)),to:nil)
        }
        let grid=try XCTUnwrap(all(page).compactMap { $0 as? NSCollectionView }.first)
        let rect=try XCTUnwrap(grid.collectionViewLayout?.layoutAttributesForItem(at:IndexPath(item:index,section:0))).frame
        return grid.convert(NSPoint(x:rect.minX+rect.width*(after ? 0.75 : 0.15),y:rect.midY),to:nil)
    }
    func testGridAndListPreviewWithoutWritingThenCommitPersistentManualOrder() throws {
        for list in [false,true] {
            try withPage { window,page,ids in
                page.devMode(list:list);page.layoutSubtreeIfNeeded();spin(0.03)
                page.hostGesture.handle(try event(.leftMouseDown,point(0,in:page,list:list),window:window));spin(0.28)
                XCTAssertNotNil(all(page).first { $0 is HostDragGhost })
                if list {
                    let table = try XCTUnwrap(all(page).compactMap { $0 as? NSTableView }.first)
                    let row = try XCTUnwrap(table.rowView(atRow:0,makeIfNecessary:false) as? HostRowView)
                    XCTAssertTrue(row.hostDragging); XCTAssertEqual(row.alphaValue,0.55,accuracy:0.001)
                } else {
                    let card = try XCTUnwrap(all(page).compactMap { $0 as? HostCard }.first { $0.host?.id == ids[0] })
                    XCTAssertTrue(card.hostDragging); XCTAssertEqual(card.alphaValue,1)
                    XCTAssertTrue(card.subviews.allSatisfy { abs($0.alphaValue-0.28)<0.001 })
                    XCTAssertEqual(card.layer?.transform.m11 ?? 0,0.986,accuracy:0.001)
                }
                let target=try point(2,in:page,list:list,after:true)
                page.hostGesture.handle(try event(.leftMouseDragged,target,window:window))
                XCTAssertEqual(page.previewHostIDs,[ids[1],ids[2],ids[0]])
                if !list {
                    let source = try XCTUnwrap(all(page).compactMap { $0 as? HostCard }.first { $0.host?.id == ids[0] })
                    XCTAssertNil(source.layer?.animation(forKey:"host-reorder"))
                }
                let store=HostStore();store.reload();XCTAssertEqual(store.hosts.filter { ids.contains($0.id) }.map(\.id),ids)
                page.hostGesture.handle(try event(.leftMouseUp,target,window:window))
                XCTAssertEqual(page.hostSortMode,"manual");XCTAssertNil(all(page).first { $0 is HostDragGhost })
                page.reload();XCTAssertEqual(page.previewHostIDs,[ids[1],ids[2],ids[0]])
            }
        }
    }
    func testCancelAndFilterChangesDiscardPreviewAndNeverOpenADrawer() throws {
        try withPage { window,page,ids in
            page.hostGesture.handle(try event(.leftMouseDown,point(0,in:page,list:false),window:window));spin(0.28)
            page.hostGesture.handle(try event(.leftMouseDragged,point(2,in:page,list:false,after:true),window:window))
            page.cancelHostInteraction();XCTAssertEqual(page.previewHostIDs,ids);XCTAssertFalse(page.isDrawerOpen)
            page.hostGesture.click(ids[0],count:1);page.devSearch("nonmatching");spin(NSEvent.doubleClickInterval+0.05)
            XCTAssertFalse(page.isDrawerOpen);XCTAssertTrue(page.previewHostIDs.isEmpty)
        }
    }
    func testDropOnGroupAndAllOnlyChangesGroupAndRetainsConcurrentEdits() throws {
        try withPage { window,page,ids in
            let object=try XCTUnwrap(hb_obj_new("group"));defer { hb_obj_free(object) }
            let group="Drop group " + UUID().uuidString
            hb_obj_set_str(object,"name",group);XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
            let gid=hb_obj_id(object).str;defer { Vault.shared.delete(gid) }
            page.reload();spin(0.05)
            for (title,expected) in [(group,group),(L("全部"),"")] {
                spin(0.15)
                page.hostGesture.handle(try event(.leftMouseDown,point(0,in:page,list:false),window:window));spin(0.28)
                let edited=try XCTUnwrap(Vault.shared.get(ids[0]));defer { hb_obj_free(edited) }
                hb_obj_set_str(edited,"address","concurrent.example.invalid");XCTAssertEqual(hb_vault_put(Vault.shared.vault,edited),HB_OK)
                let chip=try XCTUnwrap(all(page).compactMap { $0 as? HostGroupChip }.first { $0.title == title })
                let target=chip.convert(NSPoint(x:chip.bounds.midX,y:chip.bounds.midY),to:nil)
                page.hostGesture.handle(try event(.leftMouseDragged,target,window:window))
                page.hostGesture.handle(try event(.leftMouseUp,target,window:window))
                let saved=try XCTUnwrap(Vault.shared.get(ids[0]));defer { hb_obj_free(saved) }
                XCTAssertEqual(hb_obj_get_str(saved,"group").str,expected)
                XCTAssertEqual(hb_obj_get_str(saved,"address").str,"concurrent.example.invalid")
                XCTAssertFalse(page.isDrawerOpen)
            }
        }
    }
    func testGhostStaysVisibleAtEdgeAndReleaseOutsideCannotCommit() throws {
        try withPage { window,page,ids in
            let source=try point(0,in:page,list:false)
            page.hostGesture.handle(try event(.leftMouseDown,source,window:window));spin(0.28)
            let outside=page.convert(NSPoint(x:page.bounds.maxX+100,y:page.bounds.midY),to:nil)
            page.hostGesture.handle(try event(.leftMouseDragged,outside,window:window))
            let ghost=try XCTUnwrap(all(page).compactMap { $0 as? HostDragGhost }.first)
            XCTAssertLessThanOrEqual(ghost.frame.maxX,page.bounds.maxX-8)
            page.hostGesture.handle(try event(.leftMouseUp,outside,window:window))
            XCTAssertEqual(page.previewHostIDs,ids);XCTAssertFalse(page.isDrawerOpen)
        }
    }
    func testGhostResizesForDropHintsWithoutChangingItsTopEdgeOrBecomingClickable() {
        var host = HostRec(id:""); host.name = "Preview fixture"; host.os = "ubuntu"
        let ghost = HostDragGhost(host:host)
        ghost.frame.origin = NSPoint(x:40,y:100)
        ghost.setHint("Move")
        let shortWidth = ghost.frame.width, top = ghost.frame.maxY
        ghost.setHint(String(repeating:"Long target ",count:5))
        XCTAssertGreaterThan(ghost.frame.width,shortWidth)
        XCTAssertEqual(ghost.frame.maxY,top,accuracy:0.001)
        XCTAssertEqual(ghost.layer?.transform.m11 ?? 0,1.02,accuracy:0.001)
        XCTAssertNil(ghost.hitTest(.zero))
        ghost.setHint("Move")
        XCTAssertEqual(ghost.frame.width,shortWidth,accuracy:0.001)
    }
}
