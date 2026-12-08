import Foundation
import Security
import XCTest
@testable import HarborKit

final class LocalSecretStoreTests: XCTestCase {
    private func fixture(_ body: (URL, Data) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("legacy.key"), secret = Data(repeating: 0x39, count: 32)
        try secret.write(to: file)
        try body(file, secret)
    }
    func testMigrationVerifiesKeychainBeforeRemovingLegacyCopy() throws {
        try fixture { file, secret in
            var stored: Data?
            let store = LocalSecretStore(read: { (stored == nil ? errSecItemNotFound : errSecSuccess, stored) }, write: { stored = $0; return errSecSuccess })
            XCTAssertEqual(try store.load(migrating: file, valid: { $0.count == 32 }), secret)
            XCTAssertEqual(stored, secret)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }
    func testWriteDenialAndReadbackFailurePreserveLegacyBytes() throws {
        for writeAllowed in [false, true] {
            try fixture { file, secret in
                let store = LocalSecretStore(read: { (errSecItemNotFound, nil) }, write: { _ in writeAllowed ? errSecSuccess : errSecAuthFailed })
                XCTAssertThrowsError(try store.load(migrating: file, valid: { $0.count == 32 }))
                XCTAssertEqual(try Data(contentsOf: file), secret)
            }
        }
    }
    func testKeychainErrorAndConflictingKeysDoNotReplaceEitherCopy() throws {
        try fixture { file, secret in
            var writes = 0
            for result: (OSStatus, Data?) in [(errSecInteractionNotAllowed, nil), (errSecSuccess, Data(repeating: 0x55, count: 32))] {
                let store = LocalSecretStore(read: { result }, write: { _ in writes += 1; return errSecSuccess })
                XCTAssertThrowsError(try store.load(migrating: file, valid: { $0.count == 32 }))
                XCTAssertEqual(try Data(contentsOf: file), secret)
            }
            XCTAssertEqual(writes, 0)
        }
    }
    func testSavingNewCredentialsDoesNotRemoveOldFileOnFailure() throws {
        try fixture { file, secret in
            let store = LocalSecretStore(read: { (errSecSuccess, secret) }, write: { _ in errSecAuthFailed })
            XCTAssertThrowsError(try store.save(Data(repeating: 0x66, count: 32), removingLegacy: file))
            XCTAssertEqual(try Data(contentsOf: file), secret)
        }
    }
}
