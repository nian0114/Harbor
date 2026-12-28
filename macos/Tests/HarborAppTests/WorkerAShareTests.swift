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
}
