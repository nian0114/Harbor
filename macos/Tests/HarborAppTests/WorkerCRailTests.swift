import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class WorkerCRailTests: XCTestCase {
    private func descendants(_ view:NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func send(_ windows:RemoteAppWindows,_ code:hb_rd_rail_stage,id:UInt32,generation:UInt64,show:Int = 5) throws {
        var event = hb_rd_event(); event.type = HB_RD_EV_RAIL; event.code = Int32(code.rawValue)
        event.id = UInt64(id); event.done = generation
        let json:[String:Any] = code == HB_RD_RAIL_DESKTOP ? ["active":id,"order":[20,10]] : [
            "id":id,"owner":0,"style":0x00020000,"extended_style":0,"show":show,"title":"Editor \(id)",
            "x":20,"y":40,"width":400,"height":200,"client_x":20,"client_y":40,"client_width":400,"client_height":200,
            "client_delta_x":0,"client_delta_y":0,"visible_x":20,"visible_y":40,"rects_known":false,"visibility_known":true,
            "client_offset_known":true,"rects":[],"visibility":[[0,0,400,200]]]
        let data = try JSONSerialization.data(withJSONObject:json)
        String(decoding:data,as:UTF8.self).withCString { event.text = UnsafeMutablePointer(mutating:$0); windows.receive(event) }
    }
    func testSwitchMinimizeRestoreDeleteAndReusedIDFollowServerReceipts() throws {
        _ = NSApplication.shared
        var opts = hb_rd_opts(); opts.proto = HB_RD_VNC; opts.port = 1
        let session = "127.0.0.1".withCString { opts.host = $0; return RdSession(opts:&opts) }
        session.stopSource(); defer { session.free_() }
        let windows = try XCTUnwrap(RemoteAppWindows(session:session,origin:.zero,pixelsPerPoint:2,present:false))
        defer { windows.invalidate() }
        let bar = RailSwitcherBar(frame:NSRect(x:0,y:0,width:560,height:38))
        var actions:[RemoteAppWindows.Control] = []
        windows.onControl = { _,_,action in actions.append(action); return true }
        windows.onChange = { [weak windows] in bar.update(host:"host",windows:windows,viewOnly:false) }
        func chip(_ id:UInt32) -> NSButton? {
            descendants(bar).first { $0.accessibilityIdentifier() == "rail-app-\(id)" } as? NSButton
        }
        try send(windows,HB_RD_RAIL_WINDOW,id:10,generation:1)
        try send(windows,HB_RD_RAIL_WINDOW,id:20,generation:2)
        try send(windows,HB_RD_RAIL_DESKTOP,id:20,generation:2)
        bar.layoutSubtreeIfNeeded()
        XCTAssertFalse(bar.showingPanel)
        let scroll = try XCTUnwrap(descendants(bar).compactMap { $0 as? NSScrollView }.first)
        XCTAssertEqual(scroll.bounds.width,536,accuracy:1)
        XCTAssertTrue(scroll.hasHorizontalScroller)
        XCTAssertGreaterThan(scroll.documentView!.frame.width,scroll.bounds.width)
        XCTAssertTrue(descendants(bar).contains { $0.accessibilityLabel() == "RAIL · host" })
        XCTAssertEqual(windows.switcherItems().map(\.id),[10,20])
        XCTAssertEqual(windows.selectFromSwitcher(windows.switcherItems()[0]),10)
        let active = try XCTUnwrap(chip(20))
        XCTAssertTrue(active.layer?.sublayers?.contains { $0.frame.width == 5 && !$0.isHidden } == true)
        active.performClick(nil); XCTAssertEqual(actions,[.minimize])
        XCTAssertFalse(windows.switcherItems()[1].minimized)
        try send(windows,HB_RD_RAIL_WINDOW,id:20,generation:2,show:2)
        XCTAssertTrue(windows.switcherItems()[1].minimized)
        let restore = try XCTUnwrap(chip(20))
        restore.performClick(nil); restore.performClick(nil); XCTAssertEqual(actions,[.minimize,.restore])
        try send(windows,HB_RD_RAIL_WINDOW,id:20,generation:2)
        XCTAssertFalse(windows.switcherItems()[1].minimized)
        try send(windows,HB_RD_RAIL_WINDOW_DELETED,id:20,generation:2)
        XCTAssertNil(chip(20)); XCTAssertNotNil(chip(10))
        try send(windows,HB_RD_RAIL_WINDOW,id:20,generation:3,show:2)
        restore.performClick(nil); XCTAssertEqual(actions,[.minimize,.restore])
        windows.viewOnly = true; bar.update(host:"host",windows:windows,viewOnly:true)
        XCTAssertFalse(bar.configureButton.isEnabled)
        windows.invalidate(); XCTAssertNil(chip(10)); XCTAssertNil(chip(20))
    }
}
