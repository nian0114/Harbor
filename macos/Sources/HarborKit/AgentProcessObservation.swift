import Foundation

/// Advisory name detection can offer the collaboration entry. It is neither an
/// official-binary attestation nor permission to write to an input-ready Agent.
public struct AgentProcessObservation:Equatable {
    public let sessionID:UUID,pid:Int64,birth:UInt64,name:String,isShell:Bool
    public init?(sessionID:UUID,pid:Int64,birth:UInt64,name:String,isShell:Bool = false) {
        guard pid > 0,birth > 0,!name.isEmpty,name.utf8.count < 128,name.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
        self.sessionID=sessionID; self.pid=pid; self.birth=birth; self.name=name; self.isShell=isShell
    }
    public var identity:UUID {
        let hash=PersistentSessionReference.fingerprint(["Harbor local Agent process v1",sessionID.uuidString,String(pid),String(birth),name].joined(separator:"\u{0}"))
        let text=String(hash.prefix(8))+"-"+String(hash.dropFirst(8).prefix(4))+"-"+String(hash.dropFirst(12).prefix(4))+"-"+String(hash.dropFirst(16).prefix(4))+"-"+String(hash.dropFirst(20).prefix(12))
        return UUID(uuidString:text)!
    }
    public var suggestedTool:CollaborationGraph.Tool? {
        guard !isShell else { return nil }
        switch name.lowercased() {
        case "claude","claude.exe":return .claude
        case "codex","codex-aarch64-apple-darwin","codex-x86_64-apple-darwin":return .codex
        case "kiro","kiro-cli":return .kiro
        case "agy","agy-cli":return .agy
        case "gemini":return .gemini
        default:return nil
        }
    }
    /// A wrapper may own the process group while the real CLI is a child.
    /// Multiple recognized instances are ambiguous; never choose one by order.
    public static func uniqueAgent(in processes:[Self]) -> Self? {
        let candidates=processes.filter { $0.suggestedTool != nil }
        guard candidates.count == 1 else { return nil }; return candidates[0]
    }
    /// For continuity of an existing board attachment only. Never selects an input target.
    public static func existingAgent(in processes:[Self],identity:UUID) -> Self? {
        processes.first { $0.suggestedTool != nil && $0.identity == identity }
    }
}
