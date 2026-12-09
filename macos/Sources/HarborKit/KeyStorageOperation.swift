import Security

/// Fixed operation names and status codes only; never receives key material.
public enum KeyStorageOperation: String {
    case readSecret, updateSecret, insertSecret, deleteSecret
    case findDeviceKey, decryptDEK, deleteDeviceKey, verifyVault
}

public typealias KeyStorageObserver = (KeyStorageOperation, OSStatus) -> Void
