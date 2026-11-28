import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

/// Local engine + UI event-boundary regression. No Relay/server is exercised.
final class ShareViewerStateTests: XCTestCase {
    private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    func testViewerWaitsForSnapshotUsesMetadataAndRevokesEndedInput() throws {
        let key = [UInt8](repeating: 31, count: 32)
        let owner = try XCTUnwrap(key.withUnsafeBufferPointer { hb_share_owner_new("viewer-layout-regression", $0.baseAddress, Int32(HB_SHARE_VIEW)) })
        defer { hb_share_owner_free(owner) }
        let meta = try XCTUnwrap(hb_share_owner_meta(owner, "Actual metadata title", "host", "Device"))
        defer { free(meta) }
        var error = HB_OK
        let peer = try XCTUnwrap(key.withUnsafeBufferPointer { hb_share_peer_new_member("viewer-layout-regression", $0.baseAddress, meta, "member-device", "Member", &error) })
        let context = ShareService.PeerCtx(id: "viewer-layout-regression", role: "member", eng: peer, cb: nil)
        let tab = ShareTab(ctx: context, title: "Temporary title")
        defer { tab.kill() }
        XCTAssertEqual(tab.sessionListState, .connecting)
        let banner = try XCTUnwrap(views(tab.view).compactMap { $0 as? SharePeerBanner }.first)
        XCTAssertEqual(banner.titleLabel.stringValue, L("正在连接共享会话…"))
        NotificationCenter.default.post(name: ShareService.nPeerEvent, object: context,
            userInfo: ["ev": ShareService.ShareEv(type: HB_SH_EV_SNAPSHOT)])
        XCTAssertEqual(tab.sessionListState, .ready)
        XCTAssertEqual(banner.titleLabel.stringValue, L("正在观看 ")+"Actual metadata title")
        XCTAssertEqual(tab.title, "Actual metadata title")
        tab.term?.extWritable = true
        tab.showEnded("owner_gone")
        XCTAssertEqual(tab.sessionListState, .ended)
        XCTAssertFalse(tab.term?.extWritable ?? true)
        NotificationCenter.default.post(name: ShareService.nPeerEvent, object: context,
            userInfo: ["ev": ShareService.ShareEv(type: HB_SH_EV_PERM)])
        XCTAssertFalse(tab.term?.extWritable ?? true)
    }
}
