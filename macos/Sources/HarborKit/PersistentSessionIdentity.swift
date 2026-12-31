import Foundation
import CryptoKit

/// Device-local reference, with no controller token or terminal contents.
public struct PersistentSessionReference: Codable, Equatable {
    public let id: String, targetFingerprint: String, endpoint: String
    public let tabNonce: UUID?
    public init(id:String,targetIdentity:String,endpoint:String,tabNonce:UUID? = nil) {
        self.tabNonce = tabNonce
        self.id = id; targetFingerprint = Self.fingerprint(targetIdentity); self.endpoint = endpoint
    }
    public static func fingerprint(_ identity:String) -> String {
        SHA256.hash(data:Data(identity.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    public var isValid:Bool {
        func digest(_ value:String) -> Bool {
            value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        return PersistentSessionIdentity.valid(id) && digest(targetFingerprint) && digest(endpoint)
    }
    public func matches(_ identity:String) -> Bool { isValid && targetFingerprint == Self.fingerprint(identity) }
}

/// Device-local Tab identity. A host preference selects the mode, never a
/// shared session ID: independently opened Tabs must create different shells.
public struct PersistentSessionIdentity {
    public private(set) var tabNonce = UUID()
    public private(set) var deviceAlias = ""
    public mutating func choseExisting(_ value:String) {
        guard Self.valid(value) else { return }
        id = value
        didAttach()
    }
    public mutating func bindController(key:SymmetricKey, restoring nonce:UUID?) {
        if let nonce { tabNonce = nonce }
        deviceAlias = HMAC<SHA256>.authenticationCode(for:Data(("device:" + target).utf8),using:key)
            .prefix(4).map { String(format:"%02x",$0) }.joined()
        let data = Data((tabNonce.uuidString + ":" + target).utf8)
        controller = HMAC<SHA256>.authenticationCode(for:data,using:key)
            .map { String(format:"%02x",$0) }.joined()
    }
    public private(set) var id = UUID().uuidString.lowercased()
    public private(set) var controller = UUID().uuidString.lowercased()
    public private(set) var create = true
    public private(set) var takeover = false
    private var target = ""
    public init() {}
    public static func valid(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }
    public mutating func bind(to identity: String) {
        if !target.isEmpty && target != identity { self = Self() }
        target = identity
    }
    public mutating func didAttach() { create = false; takeover = false }
    public mutating func resume(_ value: String) -> Bool {
        // Only the original controller can replace a stale bridge without takeover.
        if id == value && !create && !takeover { return true }
        return select(value, takeControl: false)
    }
    public mutating func select(_ value: String, takeControl: Bool) -> Bool {
        guard Self.valid(value) else { return false }
        tabNonce = UUID()
        id = value; controller = UUID().uuidString.lowercased(); create = false; takeover = takeControl
        return true
    }
    public mutating func newSession() {
        let bound = target; self = Self(); target = bound
    }
}
