import Foundation
import Security
import CHarbor

/// Ordinary device-local Keychain storage. A separate destination preserves
/// legacy envelopes/files through write, readback and database authentication.
public struct VaultDEKStore {
    private let current: LocalSecretStore
    private let legacy: LocalSecretStore
    private let unseal: (Data) throws -> Data
    private let removeDeviceKey: () -> Void
    private let verify: (Data) throws -> Void

    public init(service: String, account: String, database: URL,
                observe: @escaping KeyStorageObserver = { _, _ in }) {
        self.init(current:LocalSecretStore(service:service,account:account + ":keychain-v1",observe:observe),
            legacy:LocalSecretStore(service:service,account:account,observe:observe),
            unseal:{ try LegacyEnclaveDEK.open($0,account:account,observe:observe) },
            removeDeviceKey:{ LegacyEnclaveDEK.remove(account:account,observe:observe) },
            verify:{ key in
                guard FileManager.default.fileExists(atPath:database.path) else { return }
                let code = key.withUnsafeBytes {
                    hb_vault_verify_key(database.path,$0.baseAddress!.assumingMemoryBound(to:UInt8.self))
                }
                observe(.verifyVault,code == HB_OK ? errSecSuccess : errSecDecode)
                guard code == HB_OK else { throw LocalSecretStore.Failure.verification }
            })
    }
    init(current: LocalSecretStore, legacy: LocalSecretStore,
         unseal: @escaping (Data) throws -> Data, removeDeviceKey: @escaping () -> Void = {},
         verify: @escaping (Data) throws -> Void) {
        self.current = current; self.legacy = legacy; self.unseal = unseal
        self.removeDeviceKey = removeDeviceKey; self.verify = verify
    }
    private func read(_ store: LocalSecretStore) throws -> Data? {
        let (status,value) = store.read()
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw LocalSecretStore.Failure.keychain(status) }
        guard let value else { throw LocalSecretStore.Failure.invalid }
        return value
    }
    public func load(legacyFile: URL, databaseExists: Bool,
                     generate: () throws -> Data) throws -> Data {
        if let key = try read(current) {
            guard key.count == 32 else { throw LocalSecretStore.Failure.invalid }
            try verify(key)
            return key
        }
        let original = try read(legacy)
        let file = FileManager.default.fileExists(atPath:legacyFile.path)
            ? try Data(contentsOf:legacyFile) : nil
        let key: Data
        let wrapped = original.map { $0.count != 32 && $0.starts(with:LegacyEnclaveDEK.magic) } ?? false
        if let original {
            if wrapped { key = try unseal(Data(original.dropFirst(LegacyEnclaveDEK.magic.count))) }
            else { key = original }
            guard key.count == 32 else { throw LocalSecretStore.Failure.invalid }
            if let file, file != key { throw LocalSecretStore.Failure.conflict }
        } else if let file {
            key = file
        } else {
            guard !databaseExists else { throw LocalSecretStore.Failure.invalid }
            key = try generate()
        }
        guard key.count == 32 else { throw LocalSecretStore.Failure.invalid }
        try verify(key)
        if original?.count == 32 {
            // An already readable ordinary item needs no rewrite, new Keychain
            // authorization or hardware migration. Retire a duplicate file only
            // after rereading and authenticating the same existing item.
            if let file {
                guard try read(legacy) == key else { throw LocalSecretStore.Failure.verification }
                try verify(key)
                if (try? Data(contentsOf:legacyFile)) == file { try? FileManager.default.removeItem(at:legacyFile) }
            }
            return key
        }
        try current.save(key)
        // save authenticates the persisted bytes by equality; authenticate the
        // original ciphertext once more before retiring any recovery source.
        try verify(key)
        if let file, (try? Data(contentsOf:legacyFile)) == file {
            try? FileManager.default.removeItem(at:legacyFile)
        }
        if let original, (try? read(legacy)) == original {
            let removed = legacy.remove()
            if wrapped && removed == errSecSuccess { removeDeviceKey() }
        }
        return key
    }
}
