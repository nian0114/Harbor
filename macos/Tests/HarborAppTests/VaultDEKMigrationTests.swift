#if DEBUG
import Foundation
import Security
import HarborKit
import XCTest
@testable import Harbor

final class VaultDEKMigrationTests: XCTestCase {
    private let denied = LocalSecretStore.Failure.keychain(errSecMissingEntitlement)
    private var migrationFailure: [VaultKeyDiagnostic.Event] { [
        .init(operation:.readSecret,status:errSecSuccess),
        .init(operation:.findDeviceKey,status:errSecItemNotFound),
        .init(operation:.createAccessControl,status:errSecSuccess),
        .init(operation:.createDeviceKey,status:errSecMissingEntitlement)
    ] }

    func testOnlyOffersForTheExactPreWriteMigrationFailureInALocalDevelopmentBuild() {
        func offers(_ events: [VaultKeyDiagnostic.Event], signed: Bool = true, legacy: Bool = false) -> Bool {
            VaultDEKMigration.canOfferDeferral(error:denied,events:events,
                legacyFileExists:legacy,localAdHocSignature:signed)
        }
        XCTAssertTrue(offers(migrationFailure))
        XCTAssertFalse(offers(migrationFailure,signed:false))
        XCTAssertFalse(offers(migrationFailure,legacy:true))
        XCTAssertFalse(offers([.init(operation:.readSecret,status:errSecMissingEntitlement)]))
        XCTAssertFalse(offers([.init(operation:.decryptDEK,status:errSecMissingEntitlement)]))
        var noExistingKey = migrationFailure
        noExistingKey[0] = .init(operation:.readSecret,status:errSecItemNotFound)
        XCTAssertFalse(offers(noExistingKey))
        var alreadyWritten = migrationFailure
        alreadyWritten.insert(.init(operation:.updateSecret,status:errSecSuccess),at:1)
        XCTAssertFalse(offers(alreadyWritten))
        XCTAssertFalse(VaultDEKMigration.canOfferDeferral(
            error:LocalSecretStore.Failure.keychain(errSecAuthFailed),events:migrationFailure,
            legacyFileExists:false,localAdHocSignature:true))
    }

    func testContinuingReadsTheSameExistingKeyAndNeverWrites() throws {
        let existing = Data(repeating:0xAB,count:32)
        var reads = 0, writes = 0
        let raw = LocalSecretStore(read:{ reads += 1; return (errSecSuccess,existing) },
                                   write:{ _ in writes += 1; return errSecSuccess })
        XCTAssertEqual(try VaultDEKMigration.readExistingKey(from:raw),existing)
        XCTAssertEqual(reads,1)
        XCTAssertEqual(writes,0)
    }

    func testNeverAcceptsMissingWrappedOrDeniedKeys() {
        for value: Data? in [nil,Data(),Data("HBSE1\0".utf8) + Data(repeating:1,count:100)] {
            let raw = LocalSecretStore(read:{ (errSecSuccess,value) },write:{ _ in XCTFail("must not write");return errSecSuccess })
            XCTAssertThrowsError(try VaultDEKMigration.readExistingKey(from:raw))
        }
        let denied = LocalSecretStore(read:{ (errSecAuthFailed,Data(repeating:1,count:32)) },
                                      write:{ _ in XCTFail("must not write");return errSecSuccess })
        XCTAssertThrowsError(try VaultDEKMigration.readExistingKey(from:denied)) { error in
            guard case LocalSecretStore.Failure.keychain(errSecAuthFailed) = error else {
                return XCTFail("must preserve the authorization failure")
            }
        }
    }

    func testStatusClearlyDistinguishesDeferredMigrationFromHardwareWrapping() {
        let report = VaultKeyDiagnostic.report(error:nil,events:migrationFailure,deferredMigration:true)
        XCTAssertEqual(report["state"] as? String,"ready")
        XCTAssertEqual(report["enclave_migration"] as? String,"deferred")
        XCTAssertNil(VaultKeyDiagnostic.report(error:nil,events:[])["enclave_migration"])
    }
}
#endif
