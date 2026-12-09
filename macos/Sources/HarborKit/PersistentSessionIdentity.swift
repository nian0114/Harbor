import Foundation

/// Device-local Tab identity. A host preference selects the mode, never a
/// shared session ID: independently opened Tabs must create different shells.
public struct PersistentSessionIdentity {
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
    public mutating func select(_ value: String, takeControl: Bool) -> Bool {
        guard Self.valid(value) else { return false }
        id = value; controller = UUID().uuidString.lowercased(); create = false; takeover = takeControl
        return true
    }
    public mutating func newSession() {
        let bound = target; self = Self(); target = bound
    }
}
