import Foundation
import Security
import CryptoKit

/// Read-only compatibility with HBSE1 values written by older Harbor builds.
/// Never creates a device key, access control, or new hardware envelope.
enum LegacyEnclaveDEK {
    static let magic = Data("HBSE1\0".utf8)
    static let algorithm = SecKeyAlgorithm.eciesEncryptionCofactorX963SHA256AESGCM

    static func query(account: String) -> [String: Any] {
        let tag = Data("dev.harbor.Harbor.dek.".utf8) + Data(SHA256.hash(data:Data(account.utf8)))
        return [kSecClass as String:kSecClassKey, kSecAttrApplicationTag as String:tag,
                kSecAttrKeyType as String:kSecAttrKeyTypeECSECPrimeRandom]
    }
    static func open(_ cipher: Data, account: String, observe: KeyStorageObserver) throws -> Data {
        var query = query(account:account)
        query[kSecReturnRef as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary,&found)
        observe(.findDeviceKey,status)
        guard status == errSecSuccess, let found else { throw LocalSecretStore.Failure.keychain(status) }
        return try open(cipher, key:found as! SecKey, observe:observe)
    }
    static func open(_ cipher: Data, key: SecKey, observe: KeyStorageObserver) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let plain = SecKeyCreateDecryptedData(key,algorithm,cipher as CFData,&error) else {
            let failure = error?.takeRetainedValue()
            let status = failure.map { CFErrorGetDomain($0) == kCFErrorDomainOSStatus
                ? OSStatus(clamping:CFErrorGetCode($0)) : errSecDecode } ?? errSecDecode
            observe(.decryptDEK,status)
            throw LocalSecretStore.Failure.keychain(status)
        }
        observe(.decryptDEK,errSecSuccess)
        return plain as Data
    }
    static func remove(account: String, observe: KeyStorageObserver) {
        observe(.deleteDeviceKey,SecItemDelete(query(account:account) as CFDictionary))
    }
}
