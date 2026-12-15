import Foundation

/// Only observed process output/events may create these records. UI text,
/// terminal repaint and user paste are not rate-limit observations.
public struct AgentRateLimitEvent: Equatable {
    public enum Source:String,Codable { case structured,log,terminal }
    public let id:String,at:Date,source:Source,resetTimes:[Date],retryAfter:TimeInterval?
    public init(id:String,at:Date,source:Source,resetTimes:[Date] = [],retryAfter:TimeInterval? = nil) {
        self.id=id; self.at=at; self.source=source; self.resetTimes=resetTimes; self.retryAfter=retryAfter
    }
}

public struct AgentCooldown: Codable, Equatable {
    public private(set) var last429At:Date?,availableAt:Date?,source:AgentRateLimitEvent.Source?
    public private(set) var estimated = false
    public private(set) var backoffLevel = 0
    private var recentEventIDs:[String] = []
    private var lastSuccessAt:Date?
    public init() {}
    public func active(at now:Date) -> Bool { availableAt.map { $0 > now } ?? false }
    /// Old/duplicate events never extend cooldown; explicit simultaneous
    /// windows use the latest reset. Sleep/restart needs no ticking counter.
    @discardableResult public mutating func observe(_ event:AgentRateLimitEvent,estimate:TimeInterval? = nil) -> Bool {
        guard !event.id.isEmpty,event.id.utf8.count <= 512,event.at.timeIntervalSince1970.isFinite,
              lastSuccessAt.map({ event.at >= $0 }) ?? true,
              !recentEventIDs.contains(event.id),last429At.map({ event.at >= $0 }) ?? true else { return false }
        let times = event.resetTimes.filter { $0.timeIntervalSince1970.isFinite }
        var explicit = times
        if let seconds = event.retryAfter,seconds.isFinite,seconds >= 0 { explicit.append(event.at.addingTimeInterval(seconds)) }
        let simultaneous = last429At == event.at
        if let reset = explicit.max() {
            let deadline = max(event.at,reset)
            if !simultaneous || estimated || deadline > (availableAt ?? event.at) {
                availableAt = deadline
                estimated = false
                source = event.source
            }
        } else if !simultaneous {
            let configured = estimate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let duration = configured ?? min(3600,60*pow(2,Double(min(backoffLevel,6))))
            availableAt = event.at.addingTimeInterval(min(duration,31_536_000)); estimated = true
            source = event.source
        }
        if !simultaneous { backoffLevel = min(7,backoffLevel+1) }
        last429At = event.at
        recentEventIDs.append(event.id); if recentEventIDs.count > 512 { recentEventIDs.removeFirst(recentEventIDs.count-512) }
        return true
    }
    public mutating func successfulRequest(at date:Date) {
        guard date.timeIntervalSince1970.isFinite,
              last429At.map({ date > $0 }) ?? true,
              lastSuccessAt.map({ date > $0 }) ?? true else { return }
        lastSuccessAt = date
        backoffLevel = 0
    }
    public func validate() throws {
        guard (0...7).contains(backoffLevel),recentEventIDs.count <= 512,Set(recentEventIDs).count == recentEventIDs.count,
              recentEventIDs.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 512 }),
              [last429At,availableAt,lastSuccessAt].compactMap({ $0 }).allSatisfy({ $0.timeIntervalSince1970.isFinite }),
              last429At.map({ at in availableAt.map({ $0 >= at }) ?? false }) ?? (availableAt == nil) else { throw CollaborationError.invalidGraph }
    }
}

public struct AgentAvailability: Codable, Equatable {
    public enum Input:String,Codable { case idle,working,permission,unknown,ended }
    public var connected = false,agentVerified = false,contractAcknowledged = false,paused = false
    public var input:Input = .unknown
    public var processIdentity:UUID?
    public var remoteAgent:RemoteAgentInstance?
    /// Set when a lifecycle sequence gap makes the remote input state
    /// uncertain. New automatic and manual assignments stay blocked until a
    /// fresh start or reconnect supplies a complete state transition.
    public var remoteOrderingGap:Bool?
    public var cooldown = AgentCooldown()
    public init() {}
    public func validate() throws {
        try cooldown.validate()
        if let remoteAgent { try remoteAgent.validate() }
    }
    public func canReceive(at now:Date) -> Bool {
        connected && agentVerified && processIdentity != nil && contractAcknowledged && !paused && input == .idle && !cooldown.active(at:now)
    }
    public func canRemainAssigned(at now:Date) -> Bool {
        connected && agentVerified && processIdentity != nil && !paused && input != .ended && !cooldown.active(at:now)
    }
}
