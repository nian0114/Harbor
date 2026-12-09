import XCTest
@testable import HarborKit

final class PersistentSessionIdentityTests: XCTestCase {
    func testIndependentTabsAndReconnectCannotImplicitlyTakeOver() {
        var first=PersistentSessionIdentity();let second=PersistentSessionIdentity()
        XCTAssertNotEqual(first.id,second.id);XCTAssertNotEqual(first.controller,second.controller)
        first.bind(to:"host-a");let id=first.id,controller=first.controller
        first.didAttach();first.bind(to:"host-a")
        XCTAssertEqual(first.id,id);XCTAssertEqual(first.controller,controller)
        XCTAssertFalse(first.create);XCTAssertFalse(first.takeover)
        XCTAssertTrue(first.select("existing-id",takeControl:true));XCTAssertTrue(first.takeover);XCTAssertFalse(first.create)
        first.didAttach();XCTAssertFalse(first.takeover)
        first.bind(to:"host-b");XCTAssertNotEqual(first.id,"existing-id");XCTAssertTrue(first.create)
    }
    func testInvalidIDCannotChangeCurrentSession() {
        var identity=PersistentSessionIdentity();let original=identity.id
        for id in ["", "../other", "x;exit", "\u{4f1a}\u{8bdd}", String(repeating:"x",count:65)] {
            XCTAssertFalse(identity.select(id,takeControl:true));XCTAssertEqual(identity.id,original)
        }
        XCTAssertTrue(identity.select(String(repeating:"a",count:64),takeControl:false))
    }
}
