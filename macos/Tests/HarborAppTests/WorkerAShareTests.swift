import AppKit
import XCTest
@testable import Harbor

final class WorkerAShareTests: XCTestCase {
    func testBroadcastAndLabelsAlignWithSessionAvatars() throws {
        let card = ShareCard(title:"Local",subtitle:"Shared",badge:nil,local:true,aid:"test") {}
        card.frame = NSRect(x:0,y:0,width:310,height:66)
        card.layoutSubtreeIfNeeded()
        let icon = try XCTUnwrap(card.subviews.flatMap(\.subviews).compactMap { $0 as? NSImageView }.first)
        XCTAssertEqual(icon.superview?.frame,NSRect(x:16,y:14,width:38,height:38))
        XCTAssertEqual(icon.frame,NSRect(x:9,y:9,width:20,height:20))
        XCTAssertEqual(card.subviews.compactMap { ($0 as? NSTextField)?.frame.minX },[66,66])
    }

    private final class TestWindow: NSWindow {
        override var isVisible: Bool { true }
    }
    func testFeedbackUsesHostCardEndpointsAndClearsOnHide() throws {
        let reduced = ViewEntrance.devReduceMotion
        defer { ViewEntrance.devReduceMotion = reduced }
        let window = TestWindow(contentRect:NSRect(x:0,y:0,width:310,height:66),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let card = ShareCard(title:"Local",subtitle:"Shared",badge:nil,local:true,aid:"test") {}
        window.contentView = card
        let layer = try XCTUnwrap(card.layer), feedback = try XCTUnwrap(TactileFeedback.forView(card))
        let direction:CGFloat = card.isFlipped ? 1 : -1
        feedback.update(hovered:true,pressed:false)
        XCTAssertEqual(layer.transform.m42,-1.5 * direction,accuracy:0.001)
        ViewEntrance.devReduceMotion = true
        feedback.update(hovered:true,pressed:true)
        let expected = ViewEntrance.transform(for:layer,scale:0.986,offset:CGPoint(x:0,y:0.5 * direction))
        XCTAssertTrue(CATransform3DEqualToTransform(layer.transform,expected))
        XCTAssertNil(layer.animation(forKey:"harbor-tactile-transform"))
        card.isHidden = true
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
    }
}
