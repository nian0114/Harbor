import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class WorkerABatchTests: XCTestCase {
    private final class TestWindow:NSWindow {
        override var isVisible:Bool { true }
    }
    func testBatchEntranceUsesCardCenterAndRespectsReducedMotion() throws {
        let saved = ViewEntrance.devReduceMotion
        defer { ViewEntrance.devReduceMotion = saved }
        var record = HostRec(id:""); record.name = UUID().uuidString; record.proto = "local"
        let store = HostStore()
        let id = hb_obj_id(try XCTUnwrap(store.apply(record))).str
        defer { Vault.shared.delete(id) }
        let window = TestWindow(contentRect:NSRect(x:0,y:0,width:1000,height:700),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let page = HostsPage(frame:window.contentView!.bounds)
        window.contentView = page; page.devSearch(record.name); page.layoutSubtreeIfNeeded()
        for reduced in [false,true] {
            ViewEntrance.devReduceMotion = reduced
            page.setHostSelection([id])
            let bar = try XCTUnwrap(page.subviews.first { $0.accessibilityIdentifier() == "hosts-batch-bar" })
            let layer = try XCTUnwrap(bar.layer)
            let animation = layer.animation(forKey:"hosts-batch-entry")
            if ViewEntrance.reduceMotion { XCTAssertNil(animation) }
            else {
                let group = try XCTUnwrap(animation as? CAAnimationGroup)
                XCTAssertEqual(group.duration,0.2)
                let transform = group.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == "transform" }
                let start = try XCTUnwrap(transform?.fromValue as? NSValue)
                let expected = ViewEntrance.transform(for:layer,scale:0.97,offset:CGPoint(x:0,y:bar.isFlipped ? 10 : -10))
                XCTAssertTrue(CATransform3DEqualToTransform(start.caTransform3DValue,expected))
            }
            page.setHostSelection([])
        }
    }
}
