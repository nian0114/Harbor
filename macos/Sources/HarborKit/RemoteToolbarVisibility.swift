import Foundation

/// Fullscreen chrome policy. The view owns cancellable timers and animations;
/// metadata refreshes do not reset this state or replay an entrance.
public struct RemoteToolbarVisibility {
    public enum Effect: Equatable { case cancel, schedule(TimeInterval) }
    public private(set) var pinned: Bool
    public private(set) var revealed: Bool
    public private(set) var locked = false
    private var pointerY = Double.infinity
    private var overBar = false
    public init(pinned: Bool = true) { self.pinned = pinned; revealed = pinned }
    private var protected: Bool { pinned || locked || overBar || pointerY <= 66 }
    public mutating func pointer(y: Double, overBar: Bool) -> Effect {
        pointerY = y; self.overBar = overBar
        if pinned || locked || y <= 16 || overBar { revealed = true }
        return protected ? .cancel : .schedule(0.26)
    }
    public mutating func setPinned(_ value: Bool) -> Effect {
        pinned = value; revealed = true
        return protected ? .cancel : .schedule(0.32)
    }
    public mutating func setLocked(_ value: Bool) -> Effect {
        locked = value
        if value { revealed = true }
        return protected ? .cancel : .schedule(0.28)
    }
    @discardableResult public mutating func hideIfAllowed() -> Bool {
        guard !protected else { return false }
        revealed = false; return true
    }
}
