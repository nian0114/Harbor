import Foundation
import Security
import CryptoKit

/// ECIES wraps the DEK with a non-exportable, device-local P-256 private key.
/// Replacing the generic-password value is atomic; old 32-byte values migrate
/// only after encryption and decryption have both succeeded.
public enum EnclaveDEKStore {
    private static let magic = Data("HBSE1\0".utf8)
    private static let algorithm = SecKeyAlgorithm.eciesEncryptionCofactorX963SHA256AESGCM

    private static func status(for error: Error) -> OSStatus {
        if case LocalSecretStore.Failure.keychain(let code) = error { return code }
        let systemError = error as NSError
        if systemError.domain == NSOSStatusErrorDomain { return OSStatus(clamping:systemError.code) }
        return errSecNotAvailable
    }

    public static func store(service: String, account: String,
                             observe: @escaping KeyStorageObserver = { _, _ in }) -> LocalSecretStore {
        let raw = LocalSecretStore(service:service,account:account,observe:observe)
        return wrapped(raw, available:SecureEnclave.isAvailable,
            seal: { plain in
                let key = try key(account:account,create:true,observe:observe)
                guard let pub = SecKeyCopyPublicKey(key) else { throw LocalSecretStore.Failure.invalid }
                var error: Unmanaged<CFError>?
                guard let encrypted = SecKeyCreateEncryptedData(pub,algorithm,plain as CFData,&error) else {
                    let failure: Error = error?.takeRetainedValue() ?? NSError(domain:NSOSStatusErrorDomain,code:Int(errSecDecode))
                    observe(.encryptDEK,status(for:failure))
                    throw failure
                }
                observe(.encryptDEK,errSecSuccess)
                return encrypted as Data
            }, open: { cipher in
                let key = try key(account:account,create:false,observe:observe)
                var error: Unmanaged<CFError>?
                guard let plain = SecKeyCreateDecryptedData(key,algorithm,cipher as CFData,&error) else {
                    let failure: Error = error?.takeRetainedValue() ?? NSError(domain:NSOSStatusErrorDomain,code:Int(errSecDecode))
                    observe(.decryptDEK,status(for:failure))
                    throw failure
                }
                observe(.decryptDEK,errSecSuccess)
                return plain as Data
            })
    }

    static func wrapped(_ raw:LocalSecretStore, available:Bool,
                        seal:@escaping (Data) throws -> Data, open:@escaping (Data) throws -> Data) -> LocalSecretStore {
        func write(_ plain:Data) -> OSStatus {
            guard plain.count == 32 else { return errSecParam }
            do {
                if available {
                    let cipher = try seal(plain)
                    guard try open(cipher) == plain else { return errSecDecode }
                    try raw.save(magic + cipher)
                } else { try raw.save(plain) }
                return errSecSuccess
            } catch { return Self.status(for:error) }
        }
        return LocalSecretStore(read: {
            let (status,value) = raw.read()
            guard status == errSecSuccess, let value else { return (status,nil) }
            do {
                if value.count != 32 && value.starts(with:magic) {
                    // Never fall back to another DEK when the device key is unavailable.
                    let plain = try open(Data(value.dropFirst(magic.count)))
                    return plain.count == 32 ? (errSecSuccess,plain) : (errSecDecode,nil)
                }
                guard value.count == 32 else { return (errSecDecode,nil) }
                if available {
                    let saved = write(value)
                    guard saved == errSecSuccess else { return (saved,nil) }
                }
                return (errSecSuccess,value)
            } catch { return (Self.status(for:error),nil) }
        },write:write)
    }

    private static func key(account:String,create:Bool,observe:KeyStorageObserver) throws -> SecKey {
        let tag = Data("dev.harbor.Harbor.dek.".utf8) + Data(SHA256.hash(data:Data(account.utf8)))
        let query: [String:Any] = [kSecClass as String:kSecClassKey,
            kSecAttrApplicationTag as String:tag,kSecAttrKeyType as String:kSecAttrKeyTypeECSECPrimeRandom,
            kSecReturnRef as String:true]
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary,&found)
        observe(.findDeviceKey,status)
        if status == errSecSuccess, let found { return found as! SecKey }
        guard status == errSecItemNotFound, create else { throw LocalSecretStore.Failure.keychain(status) }
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil,kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            .privateKeyUsage,&error) else {
            let failure: Error = error?.takeRetainedValue() ?? NSError(domain:NSOSStatusErrorDomain,code:Int(errSecParam))
            observe(.createAccessControl,Self.status(for:failure))
            throw failure
        }
        observe(.createAccessControl,errSecSuccess)
        let attributes: [String:Any] = [kSecAttrKeyType as String:kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String:256,kSecAttrTokenID as String:kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String:[kSecAttrIsPermanent as String:true,
                kSecAttrApplicationTag as String:tag,kSecAttrAccessControl as String:access]]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary,&error) else {
            let failure: Error = error?.takeRetainedValue() ?? NSError(domain:NSOSStatusErrorDomain,code:Int(errSecNotAvailable))
            observe(.createDeviceKey,Self.status(for:failure))
            throw failure
        }
        observe(.createDeviceKey,errSecSuccess)
        return key
    }
}
