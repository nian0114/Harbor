import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor
final class HostDropOcclusionTests:AppControllerTestCase {
    func testMouseUpCarriesItsFinalPointWithoutReplayingMove() throws {
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:100,height:100),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;defer {window.close()}
        let gesture=HostBrowserGesture();gesture.hit={_ in "fixture"}
        var moves:[NSPoint]=[],released:NSPoint?,committed=false
        gesture.onMove={moves.append($0)};gesture.onEnd={committed=$0;released=$1}
        gesture.handle(try event(.leftMouseDown,NSPoint(x:10,y:10),window));spin(0.29)
        gesture.handle(try event(.leftMouseDragged,NSPoint(x:40,y:40),window))
        gesture.handle(try event(.leftMouseUp,NSPoint(x:50,y:60),window))
        XCTAssertEqual(moves,[NSPoint(x:40,y:40)]);XCTAssertEqual(released,NSPoint(x:50,y:60));XCTAssertTrue(committed)
    }
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    private func spin(_ seconds:TimeInterval) {RunLoop.main.run(until:Date(timeIntervalSinceNow:seconds))}
    private func event(_ type:NSEvent.EventType,_ point:NSPoint,_ window:NSWindow)throws->NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseUp ? 0:1))
    }
    private func fixture(count:Int=3,_ body:(MainWindow,NSView,HostsPage,[String])throws->Void)throws {
        let prefix="Ghost layer "+UUID().uuidString;var ids:[String]=[]
        for i in 0..<count {let suffix=String(format:"%03d",i);let object=try XCTUnwrap(hb_obj_new("host"));defer {hb_obj_free(object)};hb_obj_set_str(object,"name",prefix+suffix);hb_obj_set_str(object,"proto","local");hb_obj_set_str(object,"os","local");XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK);ids.append(String(cString:hb_obj_id(object)))}
        defer {ids.forEach {_ = hb_vault_delete(Vault.shared.vault,$0)}}
        let window=MainWindow();window.isReleasedWhenClosed=false;window.alphaValue=0;window.setContentSize(NSSize(width:1400,height:900));window.orderBack(nil);window.select(0);window.vaultTab.showSection(0)
        let root=try XCTUnwrap(window.contentView);root.layoutSubtreeIfNeeded();let page=try XCTUnwrap(all(root).compactMap {$0 as? HostsPage}.first);page.devSearch(prefix);spin(0.04);root.layoutSubtreeIfNeeded()
        defer {page.cancelHostInteraction();Palette.close(in:window,restoreFocus:false);VMenu.close();OperationFeedback.dismissAll(in:window);window.close();NotifyCenter.shared.clear()}
        try body(window,root,page,ids)
    }
    private func point(_ index:Int,_ page:HostsPage,list:Bool=false)throws->NSPoint {
        if list {let table=try XCTUnwrap(all(page).compactMap {$0 as? NSTableView}.first),r=table.rect(ofRow:index);return table.convert(NSPoint(x:80,y:r.minY+r.height*0.75),to:nil)}
        let grid=try XCTUnwrap(all(page).compactMap {$0 as? NSCollectionView}.first),r=try XCTUnwrap(grid.collectionViewLayout?.layoutAttributesForItem(at:IndexPath(item:index,section:0))).frame
        return grid.convert(NSPoint(x:r.minX+r.width*0.75,y:r.midY),to:nil)
    }
    private func begin(_ page:HostsPage,_ root:NSView,_ window:MainWindow,list:Bool=false)throws {
        page.hostGesture.handle(try event(.leftMouseDown,point(0,page,list:list),window));spin(0.29);XCTAssertTrue(page.hostGesture.dragging)
    }
    private func assertStored(_ ids:[String],order:[String],file:StaticString=#filePath,line:UInt=#line) {
        let store=HostStore();store.reload();XCTAssertEqual(store.hosts.filter {ids.contains($0.id)}.map(\.id),order,file:file,line:line)
    }
    func testCoveredGridAndListTargetsDoNotPreviewOrPersist() throws {
        for list in [false,true] {for kind in ["palette","menu"] {try fixture {window,root,page,ids in
            page.devMode(list:list);root.layoutSubtreeIfNeeded();spin(0.04);try begin(page,root,window,list:list)
            let target=try point(2,page,list:list),lower:NSView
            if kind=="palette" {Palette.open(in:window);lower=try XCTUnwrap(root.subviews.first {$0 is Palette})}
            else {let p=root.convert(target,from:nil),anchor=NSView(frame:NSRect(x:p.x-20,y:p.y+24,width:1,height:1));root.addSubview(anchor);VMenu.show(anchor:anchor,entries:[VMenuEntry("Menu fixture"),VMenuEntry("Second entry")]);lower=try XCTUnwrap(root.subviews.first {$0 is VMenuPanel})}
            let hit=WindowOverlay.hit(in:window,at:target);XCTAssertTrue(hit === lower || hit?.isDescendant(of:lower)==true)
            page.hostGesture.handle(try event(.leftMouseDragged,target,window));XCTAssertEqual(page.previewHostIDs,ids)
            page.hostGesture.handle(try event(.leftMouseUp,target,window));assertStored(ids,order:ids)
            XCTAssertTrue(all(root).compactMap {$0 as? HostDragGhost}.isEmpty)
        }}}
    }
    func testLongToastBlocksCardButTransparentHostGapStillAllowsReorder() throws {
        try fixture {window,root,page,ids in
            try begin(page,root,window);let target=try point(2,page)
            let long=SftpToast(text:String(repeating:"Overlay fixture text ",count:40),ttl:600,reduceMotion:{true});OperationFeedback.show(long,from:page);root.layoutSubtreeIfNeeded()
            let hit=WindowOverlay.hit(in:window,at:target);XCTAssertTrue(hit === long || hit?.isDescendant(of:long)==true)
            page.hostGesture.handle(try event(.leftMouseDragged,target,window));XCTAssertEqual(page.previewHostIDs,ids)
            page.hostGesture.handle(try event(.leftMouseUp,target,window));assertStored(ids,order:ids)
        }
        try fixture {window,root,page,ids in
            try begin(page,root,window);let gap=try point(2,page)
            let short=SftpToast(text:"Short feedback",ttl:600,reduceMotion:{true});OperationFeedback.show(short,from:page);root.layoutSubtreeIfNeeded()
            let underlying=WindowOverlay.hit(in:window,at:gap);XCTAssertTrue(underlying === page || underlying?.isDescendant(of:page)==true)
            page.hostGesture.handle(try event(.leftMouseDragged,gap,window));let expected=[ids[1],ids[2],ids[0]]
            XCTAssertEqual(page.previewHostIDs,expected);page.hostGesture.handle(try event(.leftMouseUp,gap,window));assertStored(ids,order:expected)
        }
    }
    func testClosingPaletteBeforeUpCannotInventAnUnmovedTarget() throws {
        try fixture {window,root,page,ids in
            try begin(page,root,window);let target=try point(2,page);Palette.open(in:window)
            page.hostGesture.handle(try event(.leftMouseDragged,target,window));XCTAssertEqual(page.previewHostIDs,ids)
            Palette.close(in:window,restoreFocus:false)
            page.hostGesture.handle(try event(.leftMouseUp,target,window));assertStored(ids,order:ids)
        }
    }
    func testExistingAllowedPreviewRemainsCommittableAfterAHiddenMove() throws {
        try fixture {window,root,page,ids in
            try begin(page,root,window);page.hostGesture.handle(try event(.leftMouseDragged,point(2,page),window))
            let expected=[ids[1],ids[2],ids[0]];XCTAssertEqual(page.previewHostIDs,expected)
            Palette.open(in:window);spin(0.18);let covered=try point(0,page)
            page.hostGesture.handle(try event(.leftMouseDragged,covered,window));XCTAssertEqual(page.previewHostIDs,expected)
            page.hostGesture.handle(try event(.leftMouseUp,covered,window));assertStored(ids,order:expected)
        }
    }
    func testCoveredPointerStopsBackgroundAutoScroll() throws {
        try fixture(count:40) {window,root,page,_ in
            page.devMode(list:true);root.layoutSubtreeIfNeeded();spin(0.04);try begin(page,root,window,list:true)
            let table=try XCTUnwrap(all(page).compactMap {$0 as? NSTableView}.first),clip=try XCTUnwrap(table.enclosingScrollView?.contentView)
            let target=clip.convert(NSPoint(x:80,y:clip.bounds.maxY-8),to:nil)
            Palette.open(in:window);root.layoutSubtreeIfNeeded();let before=clip.bounds.origin
            page.hostGesture.handle(try event(.leftMouseDragged,target,window));spin(0.22)
            XCTAssertEqual(clip.bounds.origin,before)
        }
    }
    func testCoveredGroupChipCannotReceiveAHiddenDrop() throws {
        try fixture {window,root,page,ids in
            let object=try XCTUnwrap(hb_obj_new("group"));defer {hb_obj_free(object)}
            let name="Covered group "+UUID().uuidString;hb_obj_set_str(object,"name",name)
            XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
            let groupID=String(cString:hb_obj_id(object));defer {_ = hb_vault_delete(Vault.shared.vault,groupID)}
            page.reload();spin(0.05);root.layoutSubtreeIfNeeded();try begin(page,root,window)
            let chip=try XCTUnwrap(all(page).compactMap {$0 as? HostGroupChip}.first {$0.title==name})
            let target=chip.convert(NSPoint(x:chip.bounds.midX,y:chip.bounds.midY),to:nil)
            Palette.open(in:window);page.hostGesture.handle(try event(.leftMouseDragged,target,window))
            page.hostGesture.handle(try event(.leftMouseUp,target,window))
            let saved=try XCTUnwrap(Vault.shared.get(ids[0]));defer {hb_obj_free(saved)}
            XCTAssertEqual(hb_obj_get_str(saved,"group").str,"")
        }
    }
}
