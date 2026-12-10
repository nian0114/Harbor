import AppKit
import XCTest
@testable import Harbor

final class NotificationRetentionTests:XCTestCase {
    func testOpeningMarksExistingAndArrivingItemsReadAcrossMultipleWindows() {
        var date = Date(timeIntervalSince1970:1000)
        let center = NotifyCenter(system:NoopSystemNotifier(),now:{ date })
        let first = center.post(kind:"ok",title:"first",body:"",targetID:nil)
        XCTAssertEqual(center.unread,1)
        let a = center.beginViewing(), b = center.beginViewing()
        XCTAssertEqual(center.unread,0)
        date.addTimeInterval(60)
        let next = center.post(kind:"ok",title:"second",body:"",targetID:nil)
        center.endViewing(a)
        center.post(kind:"ok",title:"third",body:"",targetID:nil)
        XCTAssertEqual(center.unread,0)
        XCTAssertEqual(center.items.first { $0.id == first }?.readAt,Date(timeIntervalSince1970:1000))
        XCTAssertEqual(center.items.first { $0.id == next }?.readAt,date)
        center.endViewing(b)
        center.post(kind:"ok",title:"fourth",body:"",targetID:nil)
        XCTAssertEqual(center.unread,1)
    }
    func testTTLStartsAtFirstReadAndRepeatedReadsDoNotExtendIt() {
        var date = Date(timeIntervalSince1970:1000)
        let center = NotifyCenter(system:NoopSystemNotifier(),now:{ date })
        let id = center.post(kind:"ok",title:"old unread",body:"",targetID:nil)
        date.addTimeInterval(30*24*60*60); center.prune()
        XCTAssertEqual(center.items.count,1,"Unread history has no read TTL")
        center.markRead(id)
        date.addTimeInterval(NotifyCenter.readTTL-1); center.markAllRead(); center.prune()
        XCTAssertEqual(center.items.count,1)
        date.addTimeInterval(1); center.markRead(id)
        XCTAssertTrue(center.items.isEmpty)
    }
    func testReadLimitKeepsTheNewestReadItemsAndPreservesUnreadItems() {
        let center = NotifyCenter(system:NoopSystemNotifier())
        let unread = center.post(kind:"err",title:"unread",body:"",targetID:nil)
        for index in 0..<205 {
            let id = center.post(kind:"ok",title:String(index),body:"",targetID:nil)
            center.markRead(id)
        }
        XCTAssertEqual(center.items.count,201); XCTAssertEqual(center.unread,1)
        XCTAssertEqual(center.items.first?.title,"204")
        XCTAssertTrue(center.items.contains { $0.id == unread })
        XCTAssertFalse(center.items.contains { $0.title == "4" })
        XCTAssertTrue(center.items.contains { $0.title == "5" })
    }
    func testHardLimitDropsReadBeforeUnreadAndBoundsAnAllUnreadFlood() {
        let center = NotifyCenter(system:NoopSystemNotifier())
        let oldest = center.post(kind:"err",title:"old unread",body:"",targetID:nil)
        let read = center.post(kind:"ok",title:"newer read",body:"",targetID:nil); center.markRead(read)
        for i in 0..<999 { center.post(kind:"info",title:String(i),body:"",targetID:nil) }
        XCTAssertEqual(center.items.count,1000)
        XCTAssertTrue(center.items.contains { $0.id == oldest }); XCTAssertFalse(center.items.contains { $0.id == read })
        center.post(kind:"info",title:"overflow",body:"",targetID:nil)
        XCTAssertEqual(center.items.count,1000); XCTAssertFalse(center.items.contains { $0.id == oldest })
    }
    func testExpiredReadItemsDoNotConsumeTheRetainedReadQuota() {
        var date = Date(timeIntervalSince1970:1000)
        let center = NotifyCenter(system:NoopSystemNotifier(),now:{ date })
        let old = center.post(kind:"ok",title:"old",body:"",targetID:nil); center.markRead(old)
        date.addTimeInterval(NotifyCenter.readTTL)
        let fresh = center.post(kind:"ok",title:"fresh",body:"",targetID:nil); center.markRead(fresh)
        XCTAssertEqual(center.items.map(\.id),[fresh])
    }
}
