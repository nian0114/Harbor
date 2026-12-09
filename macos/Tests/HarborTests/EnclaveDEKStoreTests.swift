import Foundation
import Security
import XCTest
@testable import HarborKit

final class EnclaveDEKStoreTests:XCTestCase {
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
