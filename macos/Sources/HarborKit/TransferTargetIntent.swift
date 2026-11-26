import Foundation

/// A target connection may complete after cancellation or after another host
/// was selected. Only one completion for the chosen identity/generation wins.
public final class TransferTargetIntent {
    public enum Target: Equatable { case local, ssh(String) }
    public enum Phase { case choosing, connecting, resolved, cancelled }
    public private(set) var phase: Phase = .choosing
    private var target: Target?
    private var generation: UUID?
    public init() {}
    @discardableResult
    public func connect(to target: Target, generation: UUID) -> Bool {
        guard phase == .choosing else { return false }
        self.target = target; self.generation = generation; phase = .connecting
        return true
    }
    public func consume(target: Target, generation: UUID) -> Bool {
        guard phase == .connecting, self.target == target, self.generation == generation else { return false }
        phase = .resolved
        return true
    }
    public func cancel() {
        if phase != .resolved { phase = .cancelled }
    }
}
