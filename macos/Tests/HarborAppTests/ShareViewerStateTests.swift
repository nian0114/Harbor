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
        XCTAssertTrue(banner.titleLabel.stringValue.contains(L("共享已结束")))
        XCTAssertTrue(banner.titleLabel.stringValue.contains("Actual metadata title"))
        XCTAssertFalse(tab.term?.extWritable ?? true)
        NotificationCenter.default.post(name: ShareService.nPeerEvent, object: context,
            userInfo: ["ev": ShareService.ShareEv(type: HB_SH_EV_PERM)])
        XCTAssertFalse(tab.term?.extWritable ?? true)
        XCTAssertTrue(banner.titleLabel.stringValue.contains(L("共享已结束")))
    }

    func testLockedReasonWrapsAboveSharedCloseAction() throws {
        let key = [UInt8](repeating: 32, count: 32)
        let owner = try XCTUnwrap(key.withUnsafeBufferPointer { hb_share_owner_new("viewer-ended-layout", $0.baseAddress, Int32(HB_SHARE_VIEW)) })
        defer { hb_share_owner_free(owner) }
        let meta = try XCTUnwrap(hb_share_owner_meta(owner, "Ended fixture", "host", "Device"))
        defer { free(meta) }
        var error = HB_OK
        let peer = try XCTUnwrap(key.withUnsafeBufferPointer { hb_share_peer_new_member("viewer-ended-layout", $0.baseAddress, meta, "member-device", "Member", &error) })
        let context = ShareService.PeerCtx(id: "viewer-ended-layout", role: "member", eng: peer, cb: nil)
        let tab = ShareTab(ctx: context, title: "Ended fixture")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = tab.view
        defer { tab.kill(); window.close() }
        tab.showEnded("locked")
        for _ in 0..<5 { tab.view.layoutSubtreeIfNeeded() }
        let close = try XCTUnwrap(views(tab.view).first { $0.accessibilityIdentifier() == "share-end-close" } as? HBtn)
        XCTAssertEqual(close.bounds.height, close.paddedContentSize.height, accuracy: 0.5)
        XCTAssertEqual(close.keyEquivalent, "\r")
        let box = try XCTUnwrap(close.superview)
        let reason = try XCTUnwrap(views(box).compactMap { $0 as? NSTextField }.first { $0.stringValue == tab.endText })
        XCTAssertTrue(reason.cell?.wraps ?? false)
        XCTAssertTrue(box.bounds.insetBy(dx: 16, dy: 16).contains(close.frame))
        XCTAssertLessThanOrEqual(reason.alignmentRect(forFrame: reason.frame).width, box.bounds.width-32)
        XCTAssertFalse(tab.term?.extWritable ?? true)
    }

    func testLocalEngineEndedEventDrivesReadOnlyOverlayAndReleasesPeer() throws {
        var tab: ShareTab?
        XCTAssertTrue(ShareService.shared.devLocalEndedPeer(reason: "locked") { context in
            tab = ShareTab(ctx: context, title: "Local engine fixture")
        })
        let viewer = try XCTUnwrap(tab)
        defer { viewer.kill() }
        let context = try XCTUnwrap(viewer.ctx)
        XCTAssertTrue(viewer.ended)
        XCTAssertTrue(context.ended)
        XCTAssertEqual(viewer.endText, ShareKit.endReason("locked"))
        XCTAssertFalse(viewer.term?.extWritable ?? true)
        XCTAssertNotEqual(context.input("forbidden input"), HB_OK)
        XCTAssertTrue(ShareService.shared.peers.contains { $0 === context })
        viewer.kill()
        XCTAssertNil(context.eng)
        XCTAssertFalse(ShareService.shared.peers.contains { $0 === context })
    }
}
