import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class WatchNotificationDedupTests:XCTestCase {
    private func fixture(_ run:(OpaquePointer,NotifyCenter,TermTab,RecordingSystemNotifier)throws->Void) throws {
        _ = NSApplication.shared
        let oldQuiet = WatchSettings.str("watch_dnd") ?? "", oldSound = WatchSettings.bool_("watch_sound",false)
        defer { WatchSettings.save("watch_dnd",str:oldQuiet); WatchSettings.save("watch_sound",bool:oldSound); WatchRoute.devForceFocused = nil }
        WatchSettings.save("watch_dnd",str:""); WatchSettings.save("watch_sound",bool:false); WatchRoute.devForceFocused = false
        var cfg = hb_watch_cfg(); hb_watch_cfg_defaults(&cfg); cfg.min_duration_ms = 0
        let watch = try XCTUnwrap(hb_watch_new(&cfg)); defer { hb_watch_free(watch) }
        let system = RecordingSystemNotifier(), center = NotifyCenter(system:system), leaf = TermTab(title:"fixture",view:NSView())
        try run(watch,center,leaf,system)
    }
    private func route(_ watch:OpaquePointer,_ center:NotifyCenter,_ leaf:TermTab,_ time:Int64) throws {
        var hit = hb_watch_hit(); defer { hb_watch_hit_clear(&hit) }
        XCTAssertTrue(hb_watch_poll(watch,time,&hit,nil)); XCTAssertNotEqual(hit.task_id,0)
        WatchRoute.route(leaf:leaf,hit:hit,center:center)
    }
    func testDevinOSC9OSC777AndCommandExitProduceOneItemAndOneSystemAlertInEitherOrder() throws {
        for exitFirst in [false,true] {
            try fixture { watch,center,leaf,system in
                hb_watch_osc133(watch,67,0,0)
                if exitFirst { hb_watch_osc133(watch,68,3,6000); try route(watch,center,leaf,6000) }
                hb_watch_notify(watch,nil,"Devin finished",6100); try route(watch,center,leaf,6100)
                let id = try XCTUnwrap(center.items.first?.id); center.markRead(id)
                hb_watch_notify(watch,"Devin","Devin finished",6200); try route(watch,center,leaf,6200)
                if !exitFirst { hb_watch_osc133(watch,68,3,6300); try route(watch,center,leaf,6300) }
                XCTAssertEqual(center.items.count,1); XCTAssertEqual(center.items[0].id,id)
                XCTAssertFalse(center.items[0].unread,"An authoritative upgrade must preserve read state")
                XCTAssertEqual(center.items[0].kind,"err"); XCTAssertTrue(center.items[0].body.contains("exit 3"))
                XCTAssertEqual(system.calls.count,1); XCTAssertEqual(leaf.watchBadge,"err")
            }
        }
    }
    func testSameCommandAndDifferentSessionsRemainDistinctWithinThirtySeconds() throws {
        try fixture { watch,center,leaf,system in
            for time:Int64 in [0,7000] {
                hb_watch_osc133(watch,67,0,time); hb_watch_notify(watch,nil,"Devin finished",time+6000)
                try route(watch,center,leaf,time+6000)
            }
            XCTAssertEqual(center.items.count,2); XCTAssertEqual(system.calls.count,2)
            hb_watch_notify(watch,nil,"Devin finished",14000)
            let other = TermTab(title:"other",view:NSView())
            try route(watch,center,other,14000)
            XCTAssertEqual(center.items.count,3)
        }
    }
    func testDifferentNativeBodiesAndHumanRequestsAreNotMergedWithCompletion() throws {
        try fixture { watch,center,leaf,system in
            hb_watch_osc133(watch,67,0,0)
            hb_watch_notify(watch,nil,"Question: choose an environment",100)
            try route(watch,center,leaf,100)
            for (index,body) in ["deployment started","deployment progressed","Devin finished"].enumerated() {
                hb_watch_notify(watch,nil,body,Int64(6000+index*100)); try route(watch,center,leaf,Int64(6000+index*100))
            }
            XCTAssertEqual(center.items.count,4); XCTAssertEqual(system.calls.count,4)
            XCTAssertTrue(center.items.contains { $0.kind == "pending" })
        }
    }
    func testExactNativeDuplicatesMergeWithoutHidingLaterIndependentEvents() throws {
        var now = Date(timeIntervalSince1970:1000)
        let center = NotifyCenter(system:NoopSystemNotifier(),now:{ now }), target = UUID()
        var hit = hb_watch_hit(); hit.signal = HB_WATCH_SIG_TERMNOTIFY; hit.task_id = 42; hit.line = strdup("same native event")
        defer { hb_watch_hit_clear(&hit) }
        func post()->UUID { center.postWatch(WatchNotice(hit:hit,host:"fixture",hostOnly:true),hit:hit,target:target).id }
        let first = post(); XCTAssertEqual(post(),first)
        now.addTimeInterval(30)
        XCTAssertNotEqual(post(),first); XCTAssertEqual(center.items.count,2)
    }
}
