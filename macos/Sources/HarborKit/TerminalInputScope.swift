import Foundation

/// An authorization belongs to these exact sessions and input contexts, never
/// to whichever session happens to occupy a pane when a dialog completes.
public struct TerminalInputContext: Equatable {
    public enum State { case ended, connecting, idle, busy, sensitive, unknown }
    public let pane: UUID
    public let session: UUID
    public let state: State
    public let revision: UInt64
    public init(pane: UUID, session: UUID, state: State, revision: UInt64) {
        self.pane = pane; self.session = session
        self.state = state; self.revision = revision
    }
    public var allowed: Bool { state == .idle || state == .busy || state == .unknown }
    public var needsConfirmation: Bool { state == .busy || state == .unknown }
}

public struct TerminalInputScope {
    public let contexts: [TerminalInputContext]
    public init?(_ contexts: [TerminalInputContext]) {
        guard !contexts.isEmpty, contexts.allSatisfy({ $0.allowed }),
              Set(contexts.map(\.pane)).count == contexts.count else { return nil }
        self.contexts = contexts
    }
    public var needsConfirmation: Bool { contexts.contains { $0.needsConfirmation } }
    public func matches(_ current: [TerminalInputContext]) -> Bool {
        guard current.count == contexts.count else { return false }
        return contexts.allSatisfy { expected in current.contains(expected) }
    }
}
