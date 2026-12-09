#if DEBUG
import Foundation
import Security
import HarborKit

/// An explicit, per-launch development choice, after authorized legacy reads.
/// Never used for wrapped keys, first-time keys, writes, or production builds.
enum VaultDEKMigration {
    static func canOfferDeferral(error: Error, events: [VaultKeyDiagnostic.Event],
                                 legacyFileExists: Bool, localAdHocSignature: Bool) -> Bool {
        guard localAdHocSignature, !legacyFileExists,
              case LocalSecretStore.Failure.keychain(errSecMissingEntitlement) = error,
              events.last?.operation == .createDeviceKey,
              events.last?.status == errSecMissingEntitlement else { return false }
        // This exact sequence establishes a successful existing-key read and a
        // failure to create its first device wrapper, before any write occurs.
        let expected: [(KeyStorageOperation, OSStatus)] = [
            (.readSecret,errSecSuccess), (.findDeviceKey,errSecItemNotFound),
            (.createAccessControl,errSecSuccess), (.createDeviceKey,errSecMissingEntitlement)
        ]
        return events.count == expected.count && zip(events,expected).allSatisfy { pair in
            pair.0.operation == pair.1.0 && pair.0.status == pair.1.1
        }
    }

    static func readExistingKey(from store: LocalSecretStore) throws -> Data {
        let (status, value) = store.read()
        guard status == errSecSuccess else { throw LocalSecretStore.Failure.keychain(status) }
        // An HBSE1 envelope must still take the normal device-key path.
        guard let value, value.count == 32 else { throw LocalSecretStore.Failure.invalid }
        return value
    }
}
#endif
