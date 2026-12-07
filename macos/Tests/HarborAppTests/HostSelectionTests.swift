import AppKit
import CHarbor
import XCTest
import HarborKit
@testable import Harbor

final class HostSelectionTests: XCTestCase {
    func testOrderedSelectionSurvivesViewChangesAndPrunesFilteredHosts() throws {
        let store = HostStore(), prefix = "Batch-"+UUID().uuidString
        var ids:[String] = []
        for i in 0..<3 {
            var host = HostRec(id:""); host.name = prefix+String(i); host.proto = i == 2 ? "rdp" : "local"
            ids.append(hb_obj_id(try XCTUnwrap(store.apply(host))).str)
        }
        defer { ids.forEach { Vault.shared.delete($0) } }
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        let page = HostsPage(frame:window.contentView!.bounds); window.contentView = page
        defer { VMenu.close(); window.close() }
        page.devSearch(prefix); page.layoutSubtreeIfNeeded()
        page.setHostSelection([ids[1],ids[0],ids[1],"missing"])
        XCTAssertEqual(page.selectedHostIDs,[ids[1],ids[0]])
        let menu = page.hostContextEntries(for:ids[1])
        XCTAssertEqual(menu.filter { !$0.sep }.count,6)
        XCTAssertTrue(menu.contains { $0.icon == "cols" && $0.enabled })
        func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
        let card = try XCTUnwrap(all(page).compactMap { $0 as? HostCard }.first { $0.host?.id == ids[1] })
        let location = card.convert(NSPoint(x:card.bounds.midX,y:card.bounds.midY),to:nil)
        let context = try XCTUnwrap(NSEvent.mouseEvent(with:.rightMouseDown,location:location,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
        page.hostGesture.handle(context)
        XCTAssertFalse(all(page).compactMap { $0 as? HostCard }.contains { $0.contextActive })
        let batchBar = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "hosts-batch-bar" })
        XCTAssertGreaterThanOrEqual(batchBar.frame.height,40)
        VMenu.close()
        page.setHostSelection([]); page.hostGesture.handle(context)
        XCTAssertTrue(card.contextActive)
        let panel = try XCTUnwrap(page.subviews.compactMap { $0 as? VMenuPanel }.first)
        XCTAssertEqual(panel.frame.maxY,page.convert(card.bounds,from:card).minY+5,accuracy:0.5)
        VMenu.close(); XCTAssertFalse(card.contextActive)
        page.setHostSelection([ids[1],ids[0]])
        page.devMode(list:true); XCTAssertEqual(page.selectedHostIDs,[ids[1],ids[0]])
        page.devSearch(prefix+"1"); XCTAssertEqual(page.selectedHostIDs,[ids[1]])
        XCTAssertFalse(menu[1].validate?() ?? true)
        page.devSearch(prefix); page.setHostSelection([ids[0],ids[2]])
        XCTAssertFalse(page.hostContextEntries(for:ids[0]).contains { $0.icon == "cols" })
        let single = page.hostContextEntries(for:ids[1])
        XCTAssertTrue(page.selectedHostIDs.isEmpty)
        XCTAssertEqual(single.compactMap(\.shortcut),["↵","E"])
        XCTAssertEqual(single.filter { !$0.sep }.count,4)
    }
    func testBlankMarqueeUsesThresholdStrictIntersectionAndKeepsSelectionOnRelease() throws {
        let store = HostStore(), prefix = "Marquee-"+UUID().uuidString
        var ids:[String] = []
        for index in 0..<2 {
            var host = HostRec(id:""); host.name = prefix+String(index); host.proto = "local"
            ids.append(hb_obj_id(try XCTUnwrap(store.apply(host))).str)
        }
        defer { ids.forEach { Vault.shared.delete($0) } }
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:800,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        let page = HostsPage(frame:window.contentView!.bounds); window.contentView = page
        defer { window.close() }
        page.devSearch(prefix); page.layoutSubtreeIfNeeded()
        func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
        let grid = try XCTUnwrap(all(page).compactMap { $0 as? NSCollectionView }.first)
        grid.layoutSubtreeIfNeeded()
        let rect = try XCTUnwrap(grid.collectionViewLayout?.layoutAttributesForItem(at:IndexPath(item:0,section:0))).frame
        let origin = grid.convert(NSPoint(x:1,y:rect.maxY+40),to:nil)
        func send(_ type:NSEvent.EventType,_ point:NSPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
            page.hostGesture.handle(event)
        }
        try send(.leftMouseDown,origin); try send(.leftMouseDragged,NSPoint(x:origin.x+2,y:origin.y))
        XCTAssertTrue(page.selectedHostIDs.isEmpty)
        let end = grid.convert(NSPoint(x:rect.midX,y:rect.minY+1),to:nil)
        try send(.leftMouseDragged,end); XCTAssertEqual(page.selectedHostIDs,[ids[0]])
        try send(.leftMouseUp,end); XCTAssertEqual(page.selectedHostIDs,[ids[0]])
        XCTAssertFalse(all(page).contains { $0.accessibilityIdentifier() == "hosts-marquee" })
    }
    func testModifierClickConsumesSelectionWithoutStartingDrawerOrDrag() throws {
        let gesture = HostBrowserGesture(); gesture.hit = { _ in "id" }
        var selected = 0, opened = 0, drag = 0
        gesture.onPress = { _,flags in if flags.contains(.shift) { selected += 1; return true }; return false }
        gesture.onSingle = { _ in opened += 1 }; gesture.onBegin = { _,_ in drag += 1 }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.leftMouseDown,location:.zero,modifierFlags:.shift,timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:1,pressure:1))
        XCTAssertNil(gesture.handle(event)); XCTAssertEqual(selected,1)
        RunLoop.current.run(until:Date().addingTimeInterval(0.3))
        XCTAssertEqual(opened,0); XCTAssertEqual(drag,0)
    }
}
