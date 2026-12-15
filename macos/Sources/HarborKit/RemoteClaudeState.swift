import Foundation

/// Minimal lifecycle event forwarded by the remote Claude Code hook helper.
/// Hook input may contain prompts, tool arguments, transcript paths and cwd;
/// none of those fields cross the SSH board socket.
public struct RemoteAgentStateEvent: Codable, Equatable {
    public enum Kind: String, Codable, CaseIterable {
        case start, working, toolActivity, permission, idle, notification, unknown, completed, rateLimit, ended
    }
    public let session: String, kind: Kind, pid: Int64, start: String, name: String, sequence: Int64
    public init(session: String, kind: Kind, pid: Int64, start: String, name: String, sequence: Int64) {
        self.session = session; self.kind = kind; self.pid = pid; self.start = start; self.name = name
        self.sequence = sequence
    }
    public func validate() throws {
        guard session.utf8.count == 64,
              session.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              pid > 0, sequence > 0, !start.isEmpty, start.utf8.count <= 256,
              start.rangeOfCharacter(from: .controlCharacters) == nil,
              !name.isEmpty, name.utf8.count < 128,
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              !name.contains("/"), !name.contains("\\") else {
            throw CollaborationError.invalidMessage
        }
    }
    public var isClaudeProcess: Bool { ["claude", "claude.exe"].contains(name.lowercased()) }
}

/// Identity of one actual remote Claude CLI process, bound to the current SSH
/// attachment, member and workspace channel. A later process start gets a new
/// identity even when its executable name and session fingerprint are reused.
public struct RemoteAgentInstance: Codable, Equatable {
    public let id: UUID, session: String, pid: Int64, start: String, name: String
    init?(connection: UUID, member: UUID, channel: UUID, event: RemoteAgentStateEvent) {
        guard event.isClaudeProcess else { return nil }
        let digest = PersistentSessionReference.fingerprint([
            "Harbor remote Agent process v1", connection.uuidString, member.uuidString,
            channel.uuidString, event.session, String(event.pid), event.start, event.name.lowercased()
        ].joined(separator: "\u{0}"))
        let text = String(digest.prefix(8)) + "-" + String(digest.dropFirst(8).prefix(4)) + "-" +
            String(digest.dropFirst(12).prefix(4)) + "-" + String(digest.dropFirst(16).prefix(4)) + "-" +
            String(digest.dropFirst(20).prefix(12))
        guard let id = UUID(uuidString: text) else { return nil }
        self.id = id; session = event.session; pid = event.pid; start = event.start; name = event.name
    }
    public func validate() throws {
        guard session.utf8.count == 64,
              session.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              pid > 0, !start.isEmpty, start.utf8.count <= 256,
              start.rangeOfCharacter(from: .controlCharacters) == nil,
              !name.isEmpty, name.utf8.count < 128,
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              ["claude", "claude.exe"].contains(name.lowercased()) else {
            throw CollaborationError.invalidMessage
        }
    }
}

/// Fixed-size Bloom filter for retired remote CLI instance identities. It has
/// no false negatives for one SSH attachment, so a replayed or forged-newer
/// start cannot revive an old instance. False positives only reject a new
/// instance; reconnecting clears the filter and requires a fresh hello.
struct RemoteInstanceReplayFilter {
    static let bitCount = 65536, hashCount = 4, byteCount = bitCount / 8
    private var words = [UInt64](repeating: 0, count: bitCount / 64)
    private func indexes(_ id: UUID) -> [Int] {
        var first: UInt64 = 1469598103934665603, second: UInt64 = 1099511628211
        withUnsafeBytes(of: id.uuid) { raw in
            for byte in raw {
                first = (first ^ UInt64(byte)) &* 1099511628211
                second = (second &+ UInt64(byte)) &* 1099511628211
            }
        }
        return (0..<Self.hashCount).map { Int((first &+ UInt64($0) &* second) % UInt64(Self.bitCount)) }
    }
    mutating func insert(_ id: UUID) {
        for index in indexes(id) { words[index / 64] |= 1 << UInt64(index % 64) }
    }
    func contains(_ id: UUID) -> Bool {
        indexes(id).allSatisfy { words[$0 / 64] & (1 << UInt64($0 % 64)) != 0 }
    }
    var memoryBytes: Int { words.count * MemoryLayout<UInt64>.size }
}
