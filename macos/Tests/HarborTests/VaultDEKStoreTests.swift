import Foundation
import Security
import CryptoKit
import XCTest
@testable import HarborKit

final class VaultDEKStoreTests: XCTestCase {
    private final class Slot {
        var value: Data?
        var readError: OSStatus?
        var writeError: OSStatus = errSecSuccess
        var deleteError: OSStatus = errSecSuccess
        var corruptReadback = false
        var reads = 0, writes = 0, deletes = 0
        init(_ value: Data? = nil) { self.value = value }
        var store: LocalSecretStore {
            LocalSecretStore(read: {
                self.reads += 1
                if let error = self.readError { return (error,nil) }
                if self.corruptReadback && self.writes > 0 { return (errSecSuccess,Data(repeating:0xEE,count:32)) }
                return (self.value == nil ? errSecItemNotFound : errSecSuccess,self.value)
            }, write: {
                self.writes += 1
                if self.writeError == errSecSuccess { self.value = $0 }
                return self.writeError
            }, remove: {
                self.deletes += 1
                if self.deleteError == errSecSuccess { self.value = nil }
                return self.deleteError
            })
        }
    }
    private let key = Data(repeating:0x39,count:32)
    private var directory: URL!
    private var file: URL { directory.appendingPathComponent("vault.key") }
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hb-dek-\(UUID())")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at:directory) }
    private func neverUnseal(_ value: Data) throws -> Data {
        XCTFail("ordinary Keychain values must not use a device key")
        throw LocalSecretStore.Failure.invalid
    }
    private func neverGenerate() throws -> Data {
        XCTFail("existing data must never receive a replacement DEK")
        throw LocalSecretStore.Failure.invalid
    }

    func testExistingOrdinaryKeyNeedsNoWriteOrHardwareOperationAndRestarts() throws {
        let current = Slot(), legacy = Slot(key)
        current.writeError = errSecMissingEntitlement
        var verified = 0
        let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:neverUnseal,
            verify:{ XCTAssertEqual($0,self.key); verified += 1 })
        XCTAssertEqual(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate),key)
        XCTAssertNil(current.value); XCTAssertEqual(legacy.value,key)
        XCTAssertEqual(current.writes,0); XCTAssertEqual(legacy.deletes,0); XCTAssertEqual(verified,1)
        XCTAssertEqual(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate),key)
        XCTAssertEqual(current.writes,0); XCTAssertEqual(legacy.reads,2)
        XCTAssertFalse(FileManager.default.fileExists(atPath:file.path))
    }
    func testExistingOrdinaryItemCanRetireItsMatchingFileWithoutRewritingKeychain() throws {
        try key.write(to:file)
        let current = Slot(), legacy = Slot(key)
        var checks = 0
        let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:neverUnseal,verify:{ _ in checks += 1 })
        XCTAssertEqual(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate),key)
        XCTAssertEqual(checks,2); XCTAssertEqual(legacy.reads,2)
        XCTAssertEqual(current.writes,0); XCTAssertEqual(legacy.deletes,0)
        XCTAssertFalse(FileManager.default.fileExists(atPath:file.path))
    }
    func testVerifiedCurrentItemDoesNotRequireAccessToRetiredDeviceStorage() throws {
        let current = Slot(key), legacy = Slot()
        legacy.readError = errSecMissingEntitlement
        let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:neverUnseal,verify:{ _ in })
        XCTAssertEqual(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate),key)
        XCTAssertEqual(legacy.reads,0); XCTAssertEqual(current.writes,0)
    }
    func testNewVaultCreatesOneOrdinaryKeyAndDoesNotCreateAFile() throws {
        let current = Slot(), legacy = Slot()
        var generated = 0
        let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:neverUnseal,verify:{ _ in })
        for _ in 0..<2 {
            XCTAssertEqual(try store.load(legacyFile:file,databaseExists:false,generate:{ generated += 1; return self.key }),key)
        }
        XCTAssertEqual(generated,1); XCTAssertEqual(current.writes,1)
        XCTAssertFalse(FileManager.default.fileExists(atPath:file.path))
    }
    func testFileKeyIsRetiredOnlyAfterPersistenceAndBothDatabaseChecks() throws {
        try key.write(to:file)
        let current = Slot(), legacy = Slot()
        var checks = 0
        let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:neverUnseal,verify:{ value in
            XCTAssertEqual(value,self.key); checks += 1
            XCTAssertTrue(FileManager.default.fileExists(atPath:self.file.path))
            XCTAssertEqual(current.writes,checks - 1)
        })
        XCTAssertEqual(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate),key)
        XCTAssertEqual(checks,2); XCTAssertEqual(current.value,key)
        XCTAssertFalse(FileManager.default.fileExists(atPath:file.path))
    }
    func testWrappedDEKPreservesCipherAndDeviceKeyUntilVerifiedDestinationExists() throws {
        let cipher = Data(repeating:0x93,count:80), original = LegacyEnclaveDEK.magic + cipher
        let current = Slot(), legacy = Slot(original)
        try key.write(to:file)
        var unseals = 0, checks = 0, deletedDeviceKeys = 0
        let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:{ value in
            XCTAssertEqual(value,cipher); unseals += 1; return self.key
        },removeDeviceKey:{
            XCTAssertNil(legacy.value); XCTAssertEqual(current.value,self.key)
            XCTAssertEqual(checks,2); deletedDeviceKeys += 1
        },verify:{ _ in
            checks += 1
            if checks <= 2 {
                XCTAssertEqual(legacy.value,original)
                XCTAssertEqual(deletedDeviceKeys,0)
            } else {
                XCTAssertNil(legacy.value); XCTAssertEqual(deletedDeviceKeys,1)
            }
        })
        XCTAssertEqual(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate),key)
        XCTAssertEqual(unseals,1); XCTAssertEqual(deletedDeviceKeys,1)
        XCTAssertEqual(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate),key)
        XCTAssertEqual(unseals,1)
    }
    func testRealLegacyECIESFormatDecryptsUsingTheCompatibilityAlgorithm() throws {
        let attributes: [String:Any] = [kSecAttrKeyType as String:kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String:256,kSecAttrKeyClass as String:kSecAttrKeyClassPrivate]
        var error: Unmanaged<CFError>?
        // Ephemeral software key: this test never touches Keychain or hardware.
        let bytes = P256.KeyAgreement.PrivateKey().x963Representation
        let privateKey = try XCTUnwrap(SecKeyCreateWithData(bytes as CFData,attributes as CFDictionary,&error))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(privateKey))
        let cipher = try XCTUnwrap(SecKeyCreateEncryptedData(publicKey,LegacyEnclaveDEK.algorithm,key as CFData,&error))
        XCTAssertEqual(try LegacyEnclaveDEK.open(cipher as Data,key:privateKey,observe:{ _,_ in }),key)
    }
    func testMissingKeyForExistingDatabaseNeverGeneratesOrWrites() {
        let current = Slot(), legacy = Slot()
        let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:neverUnseal,verify:{ _ in })
        XCTAssertThrowsError(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate))
        XCTAssertEqual(current.writes,0); XCTAssertEqual(legacy.deletes,0)
    }
    func testAccessFailuresDoNotReadFilesGenerateKeysOrRetireAnything() throws {
        try key.write(to:file)
        for currentDenied in [true,false] {
            for code in [errSecMissingEntitlement,errSecAuthFailed,errSecInteractionNotAllowed] {
                let current = Slot(), legacy = Slot(key)
                if currentDenied { current.readError = code } else { legacy.readError = code }
                let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:neverUnseal,verify:{ _ in })
                XCTAssertThrowsError(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate)) { error in
                    guard case LocalSecretStore.Failure.keychain(let actual) = error else { return XCTFail("preserve OSStatus") }
                    XCTAssertEqual(actual,code)
                }
                XCTAssertEqual(current.writes,0); XCTAssertEqual(legacy.deletes,0)
                XCTAssertEqual(try Data(contentsOf:file),key)
            }
        }
    }
    func testUnsealFailureOrMalformedPlaintextPreservesEverySource() {
        let original = LegacyEnclaveDEK.magic + Data(repeating:1,count:80)
        for code: OSStatus? in [errSecInteractionNotAllowed,errSecMissingEntitlement,nil] {
            let current = Slot(), legacy = Slot(original)
            let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:{ _ in
                if let code { throw LocalSecretStore.Failure.keychain(code) }
                return Data(repeating:1,count:31)
            },removeDeviceKey:{ XCTFail("must not delete device key") },verify:{ _ in XCTFail("must not verify invalid key") })
            XCTAssertThrowsError(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate))
            XCTAssertEqual(current.writes,0); XCTAssertEqual(legacy.deletes,0); XCTAssertEqual(legacy.value,original)
        }
    }
    func testConflictingFileOrMalformedKeysAreNeverSaved() throws {
        try Data(repeating:0xAA,count:32).write(to:file)
        for original in [key,Data(),Data(repeating:1,count:31)] {
            let current = Slot(), legacy = Slot(original)
            let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:neverUnseal,verify:{ _ in })
            XCTAssertThrowsError(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate))
            XCTAssertEqual(current.writes,0); XCTAssertEqual(legacy.deletes,0)
        }
    }
    func testWriteAndReadbackFailuresRetainLegacyEnvelopeFileAndDeviceKey() throws {
        let original = LegacyEnclaveDEK.magic + Data(repeating:0x11,count:80)
        try key.write(to:file)
        for corruptReadback in [false,true] {
            let current = Slot(), legacy = Slot(original)
            current.corruptReadback = corruptReadback
            current.writeError = corruptReadback ? errSecSuccess : errSecAuthFailed
            let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:{ _ in self.key },
                removeDeviceKey:{ XCTFail("must retain device key") },verify:{ _ in })
            XCTAssertThrowsError(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate))
            XCTAssertEqual(legacy.value,original); XCTAssertEqual(legacy.deletes,0)
            XCTAssertEqual(try Data(contentsOf:file),key)
        }
    }
    func testDatabaseVerificationFailsBeforeWriteOrBeforeRetirementWithoutDestroyingRecovery() throws {
        let original = LegacyEnclaveDEK.magic + Data(repeating:0x11,count:80)
        try key.write(to:file)
        for failedCheck in [1,2] {
            let current = Slot(), legacy = Slot(original)
            var checks = 0
            let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:{ _ in self.key },
                removeDeviceKey:{ XCTFail("must retain device key") },verify:{ _ in
                    checks += 1
                    if checks == failedCheck { throw LocalSecretStore.Failure.verification }
                })
            XCTAssertThrowsError(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate))
            XCTAssertEqual(current.writes,failedCheck - 1); XCTAssertEqual(legacy.deletes,0)
            XCTAssertEqual(legacy.value,original); XCTAssertEqual(try Data(contentsOf:file),key)
        }
    }
    func testCleanupDenialDoesNotBlockVerifiedKeychainAndNeverDeletesStillReferencedDeviceKey() throws {
        let current = Slot(), legacy = Slot(LegacyEnclaveDEK.magic + Data(repeating:1,count:80))
        legacy.deleteError = errSecAuthFailed
        let store = VaultDEKStore(current:current.store,legacy:legacy.store,unseal:{ _ in self.key },
            removeDeviceKey:{ XCTFail("legacy envelope still references device key") },verify:{ _ in })
        XCTAssertEqual(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate),key)
        XCTAssertNotNil(legacy.value)
        XCTAssertEqual(try store.load(legacyFile:file,databaseExists:true,generate:neverGenerate),key)
    }
}
