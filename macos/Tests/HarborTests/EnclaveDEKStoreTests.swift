import Foundation
import Security
import XCTest
@testable import HarborKit

final class EnclaveDEKStoreTests:XCTestCase {
    func testWrappingPreservesTheActualAuthorizationFailureAndOriginalKey() {
        for code in [errSecAuthFailed,errSecInteractionNotAllowed,errSecMissingEntitlement] {
            let dek = Data(repeating:9,count:32)
            var persisted:Data? = dek
            let raw = LocalSecretStore(read:{ (errSecSuccess,persisted) },write:{ persisted=$0;return errSecSuccess })
            let store = EnclaveDEKStore.wrapped(raw,available:true,
                seal:{ _ in throw LocalSecretStore.Failure.keychain(code) },open:{ $0 })
            XCTAssertEqual(store.read().0,code)
            XCTAssertEqual(store.write(dek),code)
            XCTAssertEqual(persisted,dek)
        }
    }
    func testWrappedKeyUnsealPreservesOSStatusWithoutFallingBackOrWriting() throws {
        let dek = Data(repeating:4,count:32)
        var persisted:Data? = dek, writes = 0
        let raw = LocalSecretStore(read:{ (errSecSuccess,persisted) },write:{ persisted=$0;writes += 1;return errSecSuccess })
        let store = EnclaveDEKStore.wrapped(raw,available:true,seal:{ $0 },open:{ $0 })
        XCTAssertEqual(store.read().1,dek)
        let wrapped = persisted; writes = 0
        let denied = EnclaveDEKStore.wrapped(raw,available:false,seal:{ $0 },open:{ _ in
            throw NSError(domain:NSOSStatusErrorDomain,code:Int(errSecInteractionNotAllowed))
        })
        XCTAssertEqual(denied.read().0,errSecInteractionNotAllowed)
        XCTAssertNil(denied.read().1); XCTAssertEqual(writes,0); XCTAssertEqual(persisted,wrapped)
    }
    func testMigratesPlainDEKAndReadsWrappedValueWithoutHardwareFallback() throws {
        let dek = Data(repeating:7,count:32)
        var persisted:Data? = dek
        let raw = LocalSecretStore(read:{ (errSecSuccess,persisted) },write:{ persisted=$0; return errSecSuccess })
        let store = EnclaveDEKStore.wrapped(raw,available:true,seal:{ Data($0.reversed()) },open:{ Data($0.reversed()) })
        XCTAssertEqual(store.read().1,dek); XCTAssertNotEqual(persisted,dek)
        XCTAssertEqual(store.read().1,dek)
        let locked = EnclaveDEKStore.wrapped(raw,available:false,seal:{ $0 },open:{ _ in throw LocalSecretStore.Failure.invalid })
        XCTAssertNotEqual(locked.read().0,errSecSuccess); XCTAssertNil(locked.read().1)
    }
    func testFailedWrappingNeverReplacesTheOldDEK() {
        let dek = Data(repeating:9,count:32)
        var persisted:Data? = dek
        let raw = LocalSecretStore(read:{ (errSecSuccess,persisted) },write:{ persisted=$0; return errSecSuccess })
        let store = EnclaveDEKStore.wrapped(raw,available:true,seal:{ _ in Data() },open:{ _ in Data() })
        XCTAssertNotEqual(store.read().0,errSecSuccess); XCTAssertEqual(persisted,dek)
        XCTAssertNotEqual(store.write(dek),errSecSuccess); XCTAssertEqual(persisted,dek)
    }
}
