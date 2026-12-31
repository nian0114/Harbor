import XCTest
import CryptoKit
@testable import HarborKit

final class PersistentSessionIdentityTests: XCTestCase {
    func testRelaunchUsesLocalKeyAndTabNonce() throws {
        let key = SymmetricKey(size:.bits256)
        var first = PersistentSessionIdentity()
        first.bind(to:"host")
        first.bindController(key:key,restoring:nil)
        let ref = PersistentSessionReference(id:first.id,targetIdentity:"host",
            endpoint:String(repeating:"a",count:64),tabNonce:first.tabNonce)
        let bytes = try JSONEncoder().encode(ref)
        XCTAssertFalse(String(decoding:bytes,as:UTF8.self).contains(first.controller))
        var restored = PersistentSessionIdentity()
        restored.bind(to:"host")
        XCTAssertTrue(restored.resume(first.id))
        restored.bindController(key:key,restoring:try JSONDecoder().decode(PersistentSessionReference.self,from:bytes).tabNonce)
        XCTAssertEqual(restored.controller,first.controller)
        restored.bindController(key:SymmetricKey(size:.bits256),restoring:first.tabNonce)
        XCTAssertNotEqual(restored.controller,first.controller)
    }
    func testResumeKeepsControllerOnlyForOriginalTab() {
        var original = PersistentSessionIdentity()
        original.didAttach()
        let id = original.id, token = original.controller
        XCTAssertTrue(original.resume(id))
        XCTAssertTrue(original.controller == token)
        var restored = PersistentSessionIdentity()
        XCTAssertTrue(restored.resume(id))
        XCTAssertTrue(restored.controller != token)
        XCTAssertFalse(restored.create)
        XCTAssertFalse(restored.takeover)
    }

    func testRestoreReferenceHashesAllTargetFieldsAndRejectsMalformedMetadata() throws {
        let endpoint = String(repeating:"a",count:64),target = "host\u{0}22\u{0}alice"
        let reference = PersistentSessionReference(id:"original-id",targetIdentity:target,endpoint:endpoint)
        XCTAssertTrue(reference.isValid); XCTAssertTrue(reference.matches(target))
        for changed in ["host", "host\u{0}2222\u{0}alice", "host\u{0}22\u{0}bob", "jump\u{1}"+target] {
            XCTAssertFalse(reference.matches(changed))
        }
        let encoded = try JSONEncoder().encode(reference)
        XCTAssertFalse(String(decoding:encoded,as:UTF8.self).contains("alice"))
        XCTAssertEqual(try JSONDecoder().decode(PersistentSessionReference.self,from:encoded),reference)
        XCTAssertFalse(PersistentSessionReference(id:"../id",targetIdentity:target,endpoint:endpoint).isValid)
        XCTAssertFalse(PersistentSessionReference(id:"id",targetIdentity:target,endpoint:String(repeating:"A",count:64)).isValid)
    }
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
