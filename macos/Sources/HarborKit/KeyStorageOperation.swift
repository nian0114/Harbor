import Security

/// Fixed operation names and status codes only; never receives key material.
public enum KeyStorageOperation: String {
    case readSecret, updateSecret, insertSecret
    case findDeviceKey, createAccessControl, createDeviceKey
    case encryptDEK, decryptDEK
}

public typealias KeyStorageObserver = (KeyStorageOperation, OSStatus) -> Void
