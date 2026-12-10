import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor
final class HostGhostLayerTests:AppControllerTestCase {
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    private func spin(_ seconds:TimeInterval) {RunLoop.main.run(until:Date(timeIntervalSinceNow:seconds))}
    private func event(_ type:NSEvent.EventType,_ point:NSPoint,_ window:NSWindow)throws->NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseUp ? 0:1))
    }
    private func fixture(_ body:(MainWindow,NSView,HostsPage,[String])throws->Void)throws {
        let prefix="Ghost layer "+UUID().uuidString;var ids:[String]=[]
        for suffix in ["A","B","C"] {let object=try XCTUnwrap(hb_obj_new("host"));defer {hb_obj_free(object)};hb_obj_set_str(object,"name",prefix+suffix);hb_obj_set_str(object,"proto","local");hb_obj_set_str(object,"os","local");XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK);ids.append(String(cString:hb_obj_id(object)))}
        defer {ids.forEach {_ = hb_vault_delete(Vault.shared.vault,$0)}}
        let window=MainWindow();window.isReleasedWhenClosed=false;window.alphaValue=0;window.setContentSize(NSSize(width:1400,height:900));window.orderBack(nil);window.select(0);window.vaultTab.showSection(0)
        let root=try XCTUnwrap(window.contentView);root.layoutSubtreeIfNeeded();let page=try XCTUnwrap(all(root).compactMap {$0 as? HostsPage}.first);page.devSearch(prefix);spin(0.15);root.layoutSubtreeIfNeeded()
        defer {page.cancelHostInteraction();Palette.close(in:window,restoreFocus:false);VMenu.close();OperationFeedback.dismissAll(in:window);window.close();NotifyCenter.shared.clear()}
        try body(window,root,page,ids)
    }
    private func begin(_ page:HostsPage,_ root:NSView,_ window:MainWindow)throws->HostDragGhost {
        let grid=try XCTUnwrap(all(page).compactMap {$0 as? NSCollectionView}.first)
        let r=try XCTUnwrap(grid.collectionViewLayout?.layoutAttributesForItem(at:IndexPath(item:0,section:0))).frame
        let p=grid.convert(NSPoint(x:r.minX+20,y:r.midY),to:nil)
        page.hostGesture.handle(try event(.leftMouseDown,p,window));spin(0.29)
        XCTAssertTrue(page.hostGesture.dragging)
        return try XCTUnwrap(all(root).compactMap {$0 as? HostDragGhost}.first)
    }
    func testGhostUsesRootLayerTwoHundredAboveOtherOverlaysWithoutTakingTheirHits() throws {
        for kind in ["notification","menu","palette","toast"] {try fixture {window,root,page,_ in
            let ghost=try begin(page,root,window),anchor=NSView(frame:NSRect(x:1120,y:root.bounds.height-80,width:32,height:32));root.addSubview(anchor)
            let lower:NSView
            switch kind {
            case "notification":NotifyCenter.shared.clear();NotifyCenter.shared.post(kind:"info",title:"Notice",body:"Retained notice",targetID:nil);try XCTUnwrap(all(root).first {$0.accessibilityIdentifier()=="bell"} as? NSButton).performClick(nil);lower=try XCTUnwrap(root.subviews.first {$0 is NotifyPanel})
            case "menu":VMenu.show(anchor:anchor,entries:[VMenuEntry("Menu fixture"),VMenuEntry("Second entry")]);lower=try XCTUnwrap(root.subviews.first {$0 is VMenuPanel})
            case "palette":Palette.open(in:window);lower=try XCTUnwrap(root.subviews.first {$0 is Palette})
            default:let toast=SftpToast(text:"Retained feedback",ttl:600,reduceMotion:{true});OperationFeedback.show(toast,from:anchor);lower=toast
            }
            root.layoutSubtreeIfNeeded()
            let r=root.convert(lower.bounds,from:lower),target=root.convert(NSPoint(x:r.minX+20,y:r.midY),to:nil)
            page.hostGesture.handle(try event(.leftMouseDragged,target,window))
            XCTAssertTrue(ghost.superview === root);XCTAssertEqual(ghost.layer?.zPosition,200)
            var branch=lower;while let parent=branch.superview,parent !== root {branch=parent}
            let gi=root.subviews.firstIndex(of:ghost),li=root.subviews.firstIndex(of:branch)
            XCTAssertNotNil(gi);if let gi,let li {XCTAssertGreaterThan(gi,li)}
            let overlap=root.convert(ghost.bounds,from:ghost).intersection(r);XCTAssertFalse(overlap.isEmpty)
            let hit=WindowOverlay.hit(in:window,at:root.convert(NSPoint(x:overlap.midX,y:overlap.midY),to:nil))
            XCTAssertTrue(hit === lower || hit?.isDescendant(of:lower)==true,kind)
            XCTAssertNil(ghost.hitTest(.zero))
        }}
    }
    func testGhostConvertsWindowCoordinatesAndOutsideReleaseKeepsStoredOrder() throws {
        try fixture {window,root,page,ids in
            let ghost=try begin(page,root,window)
            let center=root.convert(NSPoint(x:600,y:400),to:nil)
            page.hostGesture.handle(try event(.leftMouseDragged,center,window))
            let r=root.convert(ghost.bounds,from:ghost)
            XCTAssertEqual(r.minX,612,accuracy:0.001);XCTAssertEqual(r.maxY,418,accuracy:0.001)
            let outside=root.convert(NSPoint(x:-100,y:-100),to:nil)
            page.hostGesture.handle(try event(.leftMouseDragged,outside,window))
            let edge=root.convert(ghost.bounds,from:ghost)
            XCTAssertEqual(edge.minX,8,accuracy:0.001);XCTAssertEqual(edge.minY,8,accuracy:0.001)
            page.hostGesture.handle(try event(.leftMouseUp,outside,window))
            XCTAssertNil(ghost.superview);XCTAssertFalse(page.hostGesture.dragging)
            let store=HostStore();store.reload();XCTAssertEqual(store.hosts.filter {ids.contains($0.id)}.map(\.id),ids)
            XCTAssertFalse(page.isDrawerOpen)
        }
    }
    func testFilteringNavigationAndClosingClearThePromotedGhost() throws {
        try fixture {window,root,page,_ in
            let first=try begin(page,root,window);page.devSearch("nonmatching");XCTAssertNil(first.superview)
            page.devSearch("");root.layoutSubtreeIfNeeded();spin(0.15)
            let second=try begin(page,root,window);window.select(1);XCTAssertNil(second.superview)
            window.select(0);root.layoutSubtreeIfNeeded();spin(0.15)
            let third=try begin(page,root,window);window.close();XCTAssertNil(third.superview)
            XCTAssertTrue(all(root).compactMap {$0 as? HostDragGhost}.isEmpty)
        }
    }
}
