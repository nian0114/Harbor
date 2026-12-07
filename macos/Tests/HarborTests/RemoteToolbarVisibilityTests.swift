import XCTest
@testable import HarborKit

final class RemoteToolbarVisibilityTests: XCTestCase {
    func testRevealHotspotRetentionAndAwayDelay() {
        var state = RemoteToolbarVisibility(pinned:false)
        XCTAssertFalse(state.revealed)
        XCTAssertEqual(state.pointer(y:30,overBar:false),.cancel); XCTAssertFalse(state.revealed)
        XCTAssertEqual(state.pointer(y:16,overBar:false),.cancel); XCTAssertTrue(state.revealed)
        XCTAssertEqual(state.pointer(y:66,overBar:false),.cancel); XCTAssertFalse(state.hideIfAllowed())
        XCTAssertEqual(state.pointer(y:67,overBar:false),.schedule(0.26))
        XCTAssertTrue(state.hideIfAllowed()); XCTAssertFalse(state.revealed)
    }
    func testMenusAndPinChangesProtectControlsUntilTheirOwnDelay() {
        var state = RemoteToolbarVisibility()
        XCTAssertEqual(state.pointer(y:400,overBar:false),.cancel)
        XCTAssertEqual(state.setPinned(false),.schedule(0.32))
        XCTAssertEqual(state.setLocked(true),.cancel); XCTAssertFalse(state.hideIfAllowed())
        XCTAssertTrue(state.revealed)
        XCTAssertEqual(state.setLocked(false),.schedule(0.28))
        XCTAssertTrue(state.hideIfAllowed())
        XCTAssertEqual(state.setPinned(true),.cancel); XCTAssertTrue(state.revealed)
        XCTAssertFalse(state.hideIfAllowed())
    }
    func testPointerOverTallToolbarAndReturnToTopCancelPendingHides() {
        var state = RemoteToolbarVisibility(pinned:false)
        XCTAssertEqual(state.pointer(y:100,overBar:true),.cancel); XCTAssertTrue(state.revealed)
        XCTAssertEqual(state.pointer(y:300,overBar:false),.schedule(0.26))
        XCTAssertEqual(state.pointer(y:8,overBar:false),.cancel); XCTAssertFalse(state.hideIfAllowed())
    }
}
