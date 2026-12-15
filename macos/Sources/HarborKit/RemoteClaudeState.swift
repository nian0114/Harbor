import Foundation

/// Minimal lifecycle event forwarded by the remote Claude Code hook helper.
/// Hook input may contain prompts, tool arguments, transcript paths and cwd;
/// none of those fields cross the SSH board socket.
public struct RemoteAgentStateEvent: Codable, Equatable {
    public enum Kind: String, Codable, CaseIterable {
        case start, working, toolActivity, permission, idle, notification, unknown, completed, rateLimit, ended
    }
    public let session: String, kind: Kind, pid: Int64, start: String, name: String
    public init(session: String, kind: Kind, pid: Int64, start: String, name: String) {
        self.session = session; self.kind = kind; self.pid = pid; self.start = start; self.name = name
    }
    public func validate() throws {
        guard session.utf8.count == 64,
              session.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              pid > 0, !start.isEmpty, start.utf8.count <= 256,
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
