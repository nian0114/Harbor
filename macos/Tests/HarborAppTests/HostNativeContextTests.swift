import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class HostNativeContextTests:AppControllerTestCase {
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture(_ body:(HostsPage,NSTableView,NSWindow,[String],String)throws->Void) throws {
        let prefix="Host-context-"+UUID().uuidString,store=HostStore();var ids:[String]=[]
        for suffix in ["Alpha","Beta"] {
            var host=HostRec(id:"");host.name=prefix+suffix;host.proto="ssh";host.address="example.invalid";host.user="fixture"
            ids.append(hb_obj_id(try XCTUnwrap(store.apply(host))).str)
        }
        defer { store.reload();store.hosts.filter { $0.name.hasPrefix(prefix) }.forEach { Vault.shared.delete($0.id) } }
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let page=HostsPage(frame:window.contentView!.bounds);window.contentView=page;window.alphaValue=0;window.orderBack(nil)
        defer { page.closeDrawer();window.close() }
        page.devSearch(prefix);page.devMode(list:true);page.layoutSubtreeIfNeeded()
        let table=try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="hosts-table" } as? NSTableView)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.15))
        XCTAssertEqual(table.numberOfRows,2);table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)
        try body(page,table,window,ids,prefix)
    }
    private func event(_ point:NSPoint,in table:NSTableView,window:NSWindow)->NSEvent {
        NSEvent.mouseEvent(with:.rightMouseDown,location:table.convert(point,to:nil),modifierFlags:[],timestamp:1,
            windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
    }
    func testActualNativeTrackingKeepsTheClickedHostThroughRepeatedActionDispatch() throws {
        try fixture { page,table,window,ids,_ in
            var connected:[String]=[],sftp:[String]=[]
            page.onConnect={ connected.append($0.id) };page.onSftp={ sftp.append($0) }
            var active:NSMenu?,index=0,opened=0
            let observer=NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,object:nil,queue:nil) { note in
                active=note.object as? NSMenu;opened += 1
                XCTAssertEqual(table.selectedRow,0)
            }
            defer { NotificationCenter.default.removeObserver(observer) }
            let stop=Timer(timeInterval:0.05,repeats:true) { _ in
                guard let menu=active else { return }
                menu.performActionForItem(at:index);menu.cancelTrackingWithoutAnimation();active=nil
            }
            RunLoop.main.add(stop,forMode:.eventTracking);RunLoop.main.add(stop,forMode:.common)
            defer { stop.invalidate() }
            for action in [0,1,0,1] {
                index=action
                table.rightMouseDown(with:event(NSPoint(x:60,y:table.rect(ofRow:1).midY),in:table,window:window))
            }
            XCTAssertEqual(opened,4);XCTAssertEqual(connected,[ids[1],ids[1]]);XCTAssertEqual(sftp,[ids[1],ids[1]])
            XCTAssertEqual(table.selectedRow,0);XCTAssertFalse(page.isDrawerOpen)
        }
    }
    func testHitTestedBlankHasNoHostMenuAndKeepsTheExistingSelection() throws {
        try fixture { _,table,window,_,_ in
            let point=NSPoint(x:60,y:table.rect(ofRow:1).maxY)
            XCTAssertTrue(table.visibleRect.contains(point));XCTAssertEqual(table.row(at:point),-1)
            let hit=window.contentView!.hitTest(window.contentView!.convert(table.convert(point,to:nil),from:nil))
            XCTAssertTrue(hit === table || hit?.isDescendant(of:table)==true)
            XCTAssertNil(table.menu(for:event(point,in:table,window:window)))
            XCTAssertEqual(table.selectedRow,0)
        }
    }
    func testDuplicateUsesCapturedHostAndFilteredTargetNeverFallsBackToOldSelection() throws {
        try fixture { page,table,window,ids,prefix in
            let point=NSPoint(x:60,y:table.rect(ofRow:1).midY)
            let menu=try XCTUnwrap(table.menu(for:event(point,in:table,window:window)))
            menu.performActionForItem(at:3)
            page.store.reload()
            let duplicates=page.store.hosts.filter { $0.name.hasPrefix(prefix) && !ids.contains($0.id) }
            XCTAssertEqual(duplicates.map(\.name),[String(format:L("%@ (副本)"),prefix+"Beta")])
            var connected:[String]=[];page.onConnect={ connected.append($0.id) }
            page.devSearch(prefix+"Alpha");table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)
            menu.update();XCTAssertFalse(menu.items[0].isEnabled)
            menu.performActionForItem(at:0)
            XCTAssertTrue(connected.isEmpty,"A missing original menu target cannot become the current selected host")
        }
    }
    func testDeleteConfirmationNamesTheCapturedHostAndCancelPreservesBothRecords() throws {
        try fixture { page,table,window,ids,prefix in
            let menu=try XCTUnwrap(table.menu(for:event(NSPoint(x:60,y:table.rect(ofRow:1).midY),in:table,window:window)))
            menu.performActionForItem(at:5)
            let sheet=try XCTUnwrap(window.attachedSheet)
            defer { if sheet.sheetParent != nil { window.endSheet(sheet,returnCode:.alertSecondButtonReturn) } }
            let texts=all(try XCTUnwrap(sheet.contentView)).compactMap { ($0 as? NSTextField)?.stringValue }
            XCTAssertTrue(texts.contains { $0.contains(prefix+"Beta") })
            XCTAssertFalse(texts.contains { $0.contains(prefix+"Alpha") })
            XCTAssertTrue(DialogRegistry.shared.press(L("取消")))
            let deadline=Date(timeIntervalSinceNow:2)
            while sheet.sheetParent != nil && Date()<deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01)) }
            XCTAssertNil(sheet.sheetParent)
            page.store.reload();XCTAssertTrue(Set(ids).isSubset(of:Set(page.store.hosts.map(\.id))))
        }
    }
}
