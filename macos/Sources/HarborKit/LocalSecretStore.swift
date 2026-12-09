import Foundation
import Security

/// Keychain writes never delete the previous item first. Legacy files are
/// removed only after the same bytes can be read back from secure storage.
public struct LocalSecretStore {
    public enum Failure: Error { case keychain(OSStatus), invalid, conflict, verification }
    public let read: () -> (OSStatus, Data?)
    public let write: (Data) -> OSStatus
    public let remove: () -> OSStatus

    public init(read: @escaping () -> (OSStatus, Data?), write: @escaping (Data) -> OSStatus,
                remove: @escaping () -> OSStatus = { errSecUnimplemented }) {
        self.read = read; self.write = write; self.remove = remove
    }
    public init(service: String, account: String,
                observe: @escaping KeyStorageObserver = { _, _ in }) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false]
        read = {
            var q = query; q[kSecReturnData as String] = true
            var item: CFTypeRef?
            let status = SecItemCopyMatching(q as CFDictionary, &item)
            observe(.readSecret,status)
            return (status, item as? Data)
        }
        write = { data in
            let attributes: [String: Any] = [kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            observe(.updateSecret,updated)
            if updated != errSecItemNotFound { return updated }
            let added = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
            observe(.insertSecret,added)
            return added
        }
        remove = {
            let status = SecItemDelete(query as CFDictionary)
            observe(.deleteSecret,status)
            return status
        }
    }

    public func save(_ data: Data, removingLegacy file: URL? = nil) throws {
        let status = write(data)
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        let (readStatus, persisted) = read()
        guard readStatus == errSecSuccess, persisted == data else { throw Failure.verification }
        if let file, FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }

    public func load(migrating file: URL, valid: (Data) -> Bool) throws -> Data? {
        let (status, secure) = read()
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
        let legacy = FileManager.default.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil
        if status == errSecSuccess {
            guard let secure, valid(secure) else { throw Failure.invalid }
            if let legacy {
                guard legacy == secure else { throw Failure.conflict }
                // Re-read before removing the only on-disk legacy copy.
                let (checkStatus, checked) = read()
                guard checkStatus == errSecSuccess, checked == secure else { throw Failure.verification }
                try FileManager.default.removeItem(at: file)
            }
            return secure
        }
        guard let legacy else { return nil }
        guard valid(legacy) else { throw Failure.invalid }
        try save(legacy, removingLegacy: file)
        return legacy
    }
}
