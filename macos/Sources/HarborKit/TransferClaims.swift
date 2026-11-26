import Foundation

/// Session-independent storage identity: reconnecting to a saved host does not
/// make the same destination a second writable location.
public struct TransferLocation: Hashable {
    public enum Storage: Hashable { case local, remote(String) }
    public let storage: Storage
    public let path: String
    public init(storage: Storage, path: String) {
        self.storage = storage
        if storage == .local {
            // Foundation does not resolve parent symlinks when the final file
            // does not exist yet, which is the usual upload/copy destination.
            var ancestor = URL(fileURLWithPath: path).standardizedFileURL
            var suffix: [String] = []
            while !FileManager.default.fileExists(atPath: ancestor.path), ancestor.path != "/" {
                suffix.append(ancestor.lastPathComponent)
                ancestor.deleteLastPathComponent()
            }
            ancestor = ancestor.resolvingSymlinksInPath()
            for component in suffix.reversed() { ancestor.appendPathComponent(component) }
            self.path = ancestor.path
        } else {
            var parts: [Substring] = []
            for part in path.split(separator: "/") {
                if part == "." { continue }
                if part == ".." { if !parts.isEmpty { parts.removeLast() } }
                else { parts.append(part) }
            }
            self.path = "/" + parts.joined(separator: "/")
        }
    }
}

/// Reserve before asynchronous stat/conflict handling; release only when the
/// pending request is dismissed or its worker has actually terminated.
public final class TransferClaims {
    public struct Key: Hashable {
        public let source, destination: TransferLocation
        public init(source: TransferLocation, destination: TransferLocation) {
            self.source = source; self.destination = destination
        }
    }
    public enum Rejection: Equatable { case duplicate, destinationBusy }
    private var held: [UUID: Key] = [:]
    public init() {}
    public func reserve(_ key: Key, owner: UUID) -> Rejection? {
        if held.values.contains(key) { return .duplicate }
        if held.values.contains(where: { $0.destination == key.destination }) { return .destinationBusy }
        held[owner] = key
        return nil
    }
    public func release(_ owner: UUID) { held.removeValue(forKey: owner) }
}
