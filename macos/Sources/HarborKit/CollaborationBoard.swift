import Foundation
import CryptoKit
import Darwin

public struct BoardPost: Codable, Equatable {
    public enum Kind:String,Codable,CaseIterable { case propose,question,reply,agree,reject,deliver,check,verdict,blocked }
    public enum Audience:String,Codable { case members,work,all }
    public struct Evidence: Codable, Equatable {
        public enum Kind:String,Codable { case code,document,message }
        public var kind:Kind,location:String
        public init(kind:Kind,location:String) { self.kind=kind; self.location=location }
        public func validate() throws {
            guard !location.isEmpty,location.utf8.count <= 4096,location.rangeOfCharacter(from:.controlCharacters) == nil else { throw CollaborationError.invalidMessage }
            switch kind {
            case .code:
                guard location.range(of:#"^.+:[1-9][0-9]*(?::[1-9][0-9]*)?$"#,options:.regularExpression) != nil else { throw CollaborationError.invalidMessage }
            case .document:
                guard let separator = location.firstIndex(where:{ $0 == "#" || $0 == "§" }),separator != location.startIndex,location.index(after:separator) != location.endIndex else { throw CollaborationError.invalidMessage }
            case .message:
                guard UUID(uuidString:location) != nil else { throw CollaborationError.invalidMessage }
            }
        }
    }
    public var id = UUID()
    public var channel:UUID,workID:UUID,round:Int,kind:Kind,summary:String
    public var audience:Audience = .work,recipients:[UUID] = []
    public var replyTo:UUID?,ticketID:UUID?,result:CollaborationEngine.Verdict?,responsibleWork:UUID?
    public var blocker = false,evidence:[Evidence] = []
    public var detail:String?
    public init(channel:UUID,workID:UUID,round:Int,kind:Kind,summary:String) {
        self.channel=channel; self.workID=workID; self.round=round; self.kind=kind; self.summary=summary
    }
    public func validate() throws {
        guard round > 0,round <= 1_000_000,!summary.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,summary.count <= 200,
              summary.rangeOfCharacter(from:.controlCharacters) == nil,
              recipients.count <= 256,Set(recipients).count == recipients.count,evidence.count <= 32,
              detail.map({ $0.utf8.count <= 256*1024 && !$0.contains("\u{0}") }) ?? true else { throw CollaborationError.invalidMessage }
        for item in evidence { try item.validate() }
        if kind == .reject || kind == .blocked || result == .fail || result == .blocked || blocker {
            guard !evidence.isEmpty else { throw CollaborationError.invalidMessage }
        }
        if kind == .check || kind == .verdict { guard result != nil else { throw CollaborationError.invalidMessage } }
        if ![Kind.deliver,.check,.verdict,.blocked].contains(kind),result != nil { throw CollaborationError.invalidMessage }
        if kind == .blocked,let result,result != .blocked { throw CollaborationError.invalidMessage }
    }
}

public struct BoardMessage: Codable, Equatable {
    public enum Delivery:String,Codable { case queued,delivered,acknowledged }
    public let id:UUID,channel:UUID,sender:UUID,workID:UUID,round:Int,kind:BoardPost.Kind,summary:String,createdAt:Date
    public let recipients:[UUID],replyTo:UUID?,evidence:[BoardPost.Evidence],stale:Bool,requestHash:String
    public let detailHash:String?,detailBytes:Int
    public var deliveries:[UUID:Delivery]
    public func visible(to member:UUID) -> Bool { member == sender || recipients.contains(member) }
}

public struct CollaborationBoardSnapshot: Codable, Equatable {
    public var schema = 1
    public var engine:CollaborationEngine,availability:[UUID:AgentAvailability] = [:],messages:[BoardMessage] = []
    public var automatic = false
    public var ownerActions:[BoardWorkAction]?
    public init(engine:CollaborationEngine) { self.engine=engine }
    public func validate() throws {
        guard schema == 1,messages.count <= 5000,Set(messages.map(\.id)).count == messages.count,
              Set(engine.runs.keys) == Set(engine.graph.works.map(\.id)),availability.count <= 256 else { throw CollaborationError.invalidGraph }
        try engine.graph.validate()
        let actions=ownerActions ?? []
        guard actions.count<=2000,Set(actions.map(\.id)).count==actions.count else { throw CollaborationError.invalidGraph }
        for action in actions { try action.validate() }
        let members = Set(engine.graph.members.map(\.id))
        guard Set(availability.keys).isSubset(of:members) else { throw CollaborationError.invalidGraph }
        for value in availability.values { try value.validate() }
        var ticketIDs = Set<UUID>(),occupied = Set<UUID>()
        for (id,run) in engine.runs {
            guard (1...1_000_000).contains(run.round),(1...100).contains(run.discussionRound),run.tickets.count <= 256,run.results.count <= 256,run.verdicts.count <= 256,
                  run.failures.count <= 256,run.failures.values.allSatisfy({ (0...1_000_000).contains($0) }),run.history.count <= 10000 else { throw CollaborationError.invalidGraph }
            for ticket in run.tickets {
                guard ticket.workID == id,ticket.round == run.round,members.contains(ticket.memberID),ticketIDs.insert(ticket.id).inserted,occupied.insert(ticket.memberID).inserted else { throw CollaborationError.invalidGraph }
                try ticket.instructions?.validate(member:ticket.memberID,workID:id)
            }
            for (round,tasks) in [(run.round,run.dispatched ?? [])]+run.history.map({ ($0.round,$0.dispatched ?? []) }) {
                guard tasks.count <= 10000,Set(tasks.map(\.id)).count == tasks.count else { throw CollaborationError.invalidGraph }
                for task in tasks {
                    guard task.workID == id,task.round == round else { throw CollaborationError.invalidGraph }
                    try task.instructions?.validate(member:task.memberID,workID:id)
                }
            }
        }
        for message in messages {
            guard message.channel == engine.graph.id,message.summary.count <= 200,message.round > 0,
                  message.createdAt.timeIntervalSince1970.isFinite,Set(message.recipients).count == message.recipients.count,
                  Set(message.deliveries.keys) == Set(message.recipients),message.detailBytes >= 0,message.detailBytes <= 256*1024,
                  Self.digest(message.requestHash),message.detailHash.map(Self.digest) ?? (message.detailBytes == 0) else { throw CollaborationError.invalidMessage }
            for item in message.evidence { try item.validate() }
        }
    }
    private static func digest(_ value:String) -> Bool { value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
}

/// All message/engine transitions are committed as one private atomic record.
/// The caller dispatches hints only after these methods return successfully.
public final class CollaborationBoard {
    public struct Credential: Codable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
        public let channel:UUID,memberID:UUID,processIdentity:UUID,token:String
        public var description:String { "BoardCredential(member: \(memberID))" }
        public var debugDescription:String { description }
    }
    private let lock = NSRecursiveLock(),storage:CollaborationBoardStorage
    private var state:CollaborationBoardSnapshot
    private var credentials:[UUID:Credential] = [:]
    private var manualPreviews:[UUID:UUID] = [:]
    private struct PendingRemoteState {
        let event:RemoteAgentStateEvent
        let instance:RemoteAgentInstance
        let at:Date
    }
    static let remoteReorderLimit = 64
    private var remoteApplied:[UUID:Int64] = [:]
    private var remotePending:[UUID:[Int64:PendingRemoteState]] = [:]
    private var remoteLost:Set<UUID> = []
    private var remoteUnreliable:[UUID:Int64] = [:]
    private var remoteReplay:[UUID:RemoteInstanceReplayFilter] = [:]
    private var remoteLimited:[UUID:UUID] = [:]
    private var closed = false
    public var snapshot:CollaborationBoardSnapshot { lock.lock(); defer { lock.unlock() }; return state }
    var remotePendingEventCount:Int {
        lock.lock(); defer { lock.unlock() }
        return remotePending.values.reduce(0) { $0 + $1.count }
    }
    public init(directory:URL,initialGraph:CollaborationGraph) throws {
        storage = CollaborationBoardStorage(directory:directory)
        try storage.takeOwnership()
        state = try storage.read() ?? CollaborationBoardSnapshot(engine:CollaborationEngine(graph:initialGraph))
        try state.validate(); guard state.engine.graph.id == initialGraph.id else { throw CollaborationError.invalidGraph }
        // Cooldown survives restart; claims about a running process do not.
        for id in state.availability.keys {
            state.availability[id]?.connected = false; state.availability[id]?.agentVerified = false
            state.availability[id]?.contractAcknowledged = false; state.availability[id]?.input = .unknown; state.availability[id]?.processIdentity = nil
            state.availability[id]?.remoteAgent = nil; state.availability[id]?.remoteOrderingGap = nil
        }
        state.engine.reconcile(availability:state.availability,at:Date()); try storage.write(state)
    }
    private func commit<T>(_ body:(inout CollaborationBoardSnapshot)throws->T) throws -> T {
        guard !closed else { throw CollaborationError.storage }
        var draft = state; let result = try body(&draft); try draft.validate()
        if draft != state {
            try storage.write(draft)
            // Returning to an earlier input state must not revive an open confirmation.
            manualPreviews = manualPreviews.filter { id,_ in
                draft.availability[id] == state.availability[id]
            }
            state = draft
        }
        return result
    }
    /// Only the native owner may register an observed bound process. Credentials
    /// are ephemeral and never appear in the graph, board journal or logs.
    public func register(member:UUID,process:UUID) throws -> Credential {
        lock.lock(); defer { lock.unlock() }
        guard state.engine.graph.members.contains(where:{ $0.id == member && $0.binding != nil }) else { throw CollaborationError.unauthorized }
        let token = SymmetricKey(size:.bits256).withUnsafeBytes { Data($0).base64EncodedString() }
        let credential = Credential(channel:state.engine.graph.id,memberID:member,processIdentity:process,token:token)
        try commit { snapshot in
            var availability = snapshot.availability[member] ?? AgentAvailability()
            if availability.processIdentity != process { availability.connected = false; availability.agentVerified = false; availability.input = .unknown; availability.remoteAgent = nil; availability.remoteOrderingGap = nil }
            availability.processIdentity = process; availability.contractAcknowledged = false
            snapshot.availability[member] = availability
            snapshot.engine.reconcile(availability:snapshot.availability,at:Date())
        }
        credentials[member] = credential; return credential
    }
    func registerSSH(member:UUID,binding:CollaborationGraph.Binding,process:UUID,tool:CollaborationGraph.Tool? = nil) throws -> Credential {
        lock.lock(); defer { lock.unlock() }
        guard let host = binding.hostID, !host.isEmpty,
              let current=state.engine.graph.members.first(where:{ $0.id == member && $0.binding == binding }),
              tool == nil || current.tool == tool else {
            throw CollaborationError.unauthorized
        }
        let credential = try register(member:member,process:process)
        do {
            var observation = AgentAvailability()
            observation.connected = true
            observation.processIdentity = process
            try updateAvailability(member:member,observation,at:Date())
            remoteApplied[member] = nil; remotePending[member] = nil; remoteLost.remove(member); remoteUnreliable[member] = nil
            remoteReplay[member] = nil; remoteLimited[member] = nil
            return credential
        } catch {
            try? revoke(member:member)
            throw error
        }
    }

    func disconnectSSH(_ credential:Credential) throws {
        lock.lock(); defer { lock.unlock() }
        guard credentials[credential.memberID] == credential else { return }
        try revoke(member:credential.memberID)
    }

    private func authenticate(_ credential:Credential) throws -> UUID {
        guard !closed,let known = credentials[credential.memberID],known.channel == credential.channel,known.processIdentity == credential.processIdentity,
              state.availability[credential.memberID]?.processIdentity == credential.processIdentity else { throw CollaborationError.unauthorized }
        let first = Array(known.token.utf8),second = Array(credential.token.utf8)
        guard first.count == second.count else { throw CollaborationError.unauthorized }
        var difference:UInt8 = 0; for i in first.indices { difference |= first[i] ^ second[i] }
        guard difference == 0 else { throw CollaborationError.unauthorized }; return credential.memberID
    }
    func requireSSHHello(_ credential:Credential) throws {
        lock.lock(); defer { lock.unlock() }
        let member = try authenticate(credential)
        guard state.availability[member]?.contractAcknowledged == true else {
            throw CollaborationError.unauthorized
        }
    }
    public func hello(_ credential:Credential) throws {
        lock.lock(); defer { lock.unlock() }; let member = try authenticate(credential)
        try commit { $0.availability[member]?.contractAcknowledged = true }
    }
    /// Capability revocation is immediate even if saving availability fails.
    /// A storage fault must never keep an exited/rebound process authorized.
    public func revoke(member:UUID) throws {
        lock.lock(); defer { lock.unlock() }; credentials[member]=nil
        remoteApplied[member] = nil; remotePending[member] = nil; remoteLost.remove(member); remoteUnreliable[member] = nil
        remoteReplay[member] = nil; remoteLimited[member] = nil
        guard state.engine.graph.members.contains(where:{ $0.id == member }) else { return }
        try commit { snapshot in
            snapshot.availability[member]?.connected=false; snapshot.availability[member]?.agentVerified=false
            snapshot.availability[member]?.contractAcknowledged=false; snapshot.availability[member]?.processIdentity=nil
            snapshot.availability[member]?.input = .ended; snapshot.availability[member]?.remoteAgent=nil
            snapshot.availability[member]?.remoteOrderingGap=nil
            snapshot.engine.reconcile(availability:snapshot.availability,at:Date())
        }
    }
    public func updateAvailability(member:UUID,_ observation:AgentAvailability,at now:Date) throws {
        lock.lock(); defer { lock.unlock() }
        guard state.engine.graph.members.contains(where:{ $0.id == member }) else { throw CollaborationError.unauthorized }
        try commit { snapshot in
            var next = observation
            // Observation flags cannot accidentally erase a persisted cooldown
            // or manufacture a communication-contract acknowledgment.
            next.cooldown = snapshot.availability[member]?.cooldown ?? AgentCooldown()
            next.paused = snapshot.availability[member]?.paused ?? false
            next.contractAcknowledged = credentials[member]?.processIdentity == observation.processIdentity && snapshot.availability[member]?.contractAcknowledged == true
            snapshot.availability[member] = next; snapshot.engine.reconcile(availability:snapshot.availability,at:now)
        }
    }
    /// Remote Claude lifecycle events are accepted only through the current
    /// SSH attachment credential and only for the active CLI instance. The
    /// event carries no prompt, tool input, cwd or transcript data.
    @discardableResult public func remoteState(_ event:RemoteAgentStateEvent,credential:Credential,at now:Date) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard now.timeIntervalSince1970.isFinite else { throw CollaborationError.invalidMessage }
        let memberID = try authenticate(credential)
        guard let member = state.engine.graph.members.first(where:{ $0.id == memberID }),
              member.capabilities.integration == .claudeHooks, let binding = member.binding, binding.hostID != nil else {
            throw CollaborationError.unauthorized
        }
        try event.validate()
        guard event.isClaudeProcess,
              let instance = RemoteAgentInstance(connection:credential.processIdentity,member:memberID,
                                                  channel:state.engine.graph.id,event:event) else {
            throw CollaborationError.invalidMessage
        }
        guard let availability = state.availability[memberID],
              availability.processIdentity == credential.processIdentity else { throw CollaborationError.unauthorized }

        // Sequence order is a channel concern. Instance legitimacy and lifecycle
        // transitions are applied only to the next contiguous channel event.
        var next = availability
        var replay = remoteReplay[memberID] ?? RemoteInstanceReplayFilter()
        var pendingMap = remotePending[memberID] ?? [:]
        var applied = remoteApplied[memberID] ?? 0
        var limited = remoteLimited[memberID]
        var lostNow = remoteLost.contains(memberID)
        var unreliable = remoteUnreliable[memberID] ?? 0
        func raiseRemoteUnreliable(_ sequence:Int64) {
            unreliable = Swift.max(unreliable,sequence)
        }
        func saveRemote() {
            remoteApplied[memberID] = applied
            remotePending[memberID] = pendingMap.isEmpty ? nil : pendingMap
            remoteUnreliable[memberID] = unreliable > 0 ? unreliable : nil
            remoteReplay[memberID] = replay
            remoteLimited[memberID] = limited
            if lostNow { remoteLost.insert(memberID) } else { remoteLost.remove(memberID) }
        }
        func discardRemoteOrdering(observed:Int64? = nil) throws -> Bool {
            if let observed { raiseRemoteUnreliable(observed) }
            for sequence in pendingMap.keys { raiseRemoteUnreliable(sequence) }
            pendingMap.removeAll(); lostNow = true
            try markRemoteOrderingLost(memberID:memberID,next:&next,at:now,unreliable:unreliable)
            saveRemote(); return true
        }
        func addPending(_ item:PendingRemoteState) throws -> Bool {
            pendingMap[item.event.sequence] = item
            guard pendingMap.count > Self.remoteReorderLimit else { return true }
            return try discardRemoteOrdering(observed:item.event.sequence)
        }
        func applyPending() throws -> Bool {
            var outcome = RemoteFlushOutcome()
            while let item = pendingMap[applied + 1] {
                let itemDisposition = remoteDisposition(event:item.event,instance:item.instance,
                                                        current:next.remoteAgent,replay:replay)
                switch itemDisposition {
                case .current:
                    if remoteTransition(item.event,instance:item.instance,member:member,
                                        next:&next,limited:&limited,at:item.at) { outcome.changed = true }
                case .retired:
                    // The channel sequence is still consumed. An old instance can
                    // never affect the current state, but its sequence must not
                    // strand every later current event.
                    break
                case .newStart:
                    if let previous = next.remoteAgent {
                        replay.insert(previous.id); outcome.invalidated = true
                    }
                    next.remoteAgent = item.instance
                    next.agentVerified = true; next.input = .unknown
                    next.remoteOrderingGap = nil
                    limited = nil; outcome.changed = true
                case .unknown:
                    break
                }
                if itemDisposition == .unknown { break }
                pendingMap.removeValue(forKey:item.event.sequence)
                applied = item.event.sequence
            }
            let gap = !pendingMap.isEmpty
            let gapChanged = (next.remoteOrderingGap == true) != gap
            next.remoteOrderingGap = gap ? true : nil
            if outcome.changed || outcome.invalidated || gapChanged {
                try commit { snapshot in
                    snapshot.availability[memberID] = next
                    if outcome.invalidated { snapshot.engine.invalidateTickets(for:memberID) }
                    snapshot.engine.reconcile(availability:snapshot.availability,at:now)
                }
            }
            saveRemote()
            return outcome.changed || outcome.invalidated || gapChanged
        }
        func bufferRemote(_ item:PendingRemoteState) throws -> Bool {
            if outsideRemoteOrderingWindow(item.event.sequence,applied: applied) {
                return try discardRemoteOrdering(observed:item.event.sequence)
            }
            guard try addPending(item) else { return true }
            let gapChanged = next.remoteOrderingGap != true
            next.remoteOrderingGap = true
            if gapChanged {
                try commit { snapshot in
                    snapshot.availability[memberID] = next
                    snapshot.engine.reconcile(availability:snapshot.availability,at:now)
                }
            }
            saveRemote()
            return gapChanged
        }

        let item = PendingRemoteState(event:event,instance:instance,at:now)
        let disposition = remoteDisposition(event:event,instance:instance,
                                           current:next.remoteAgent,replay:replay)
        if event.sequence > applied,let waiting = pendingMap[event.sequence] {
            if waiting.event == event {
                if lostNow { raiseRemoteUnreliable(event.sequence) }
                saveRemote(); return false
            }
            return try discardRemoteOrdering(observed:event.sequence)
        }
        if event.sequence <= applied {
            // A stale event cannot change lifecycle state, but its identity proves
            // that identity is old. Record it and retry pending channel events that
            // this knowledge may now classify as retired.
            if !lostNow && disposition != .current { replay.insert(instance.id) }
            if lostNow {
                raiseRemoteUnreliable(event.sequence)
                saveRemote(); return false
            }
            return try applyPending()
        }

        if disposition == .newStart {
            if event.sequence > applied + 1 || lostNow {
                let canResynchronize = !lostNow || event.sequence > unreliable
                raiseRemoteUnreliable(event.sequence)
                guard canResynchronize else {
                    // A start below the highest lost sequence cannot prove that
                    // every discarded position is older. Treat it as unreliable
                    // evidence and leave manual assignment blocked.
                    saveRemote(); return false
                }
                // A fresh start is an explicit resynchronization boundary. Channel
                // positions below it cannot be reconstructed; their identities are
                // retained so later old events cannot masquerade as current ones.
                for (sequence,waiting) in pendingMap where sequence < event.sequence && waiting.instance.id != instance.id {
                    replay.insert(waiting.instance.id)
                }
                pendingMap = pendingMap.filter { $0.key >= event.sequence }
                applied = event.sequence - 1
                lostNow = false
                unreliable = 0
                if pendingMap.keys.contains(where:{ outsideRemoteOrderingWindow($0,applied: applied) }) {
                    return try discardRemoteOrdering(observed:event.sequence)
                }
            }
            guard try addPending(item) else { return true }
            return try applyPending()
        }

        if lostNow {
            raiseRemoteUnreliable(event.sequence)
            saveRemote(); return false
        }
        if disposition == .unknown {
            // Future events from an unseen CLI are held until its start (which may
            // arrive with a lower channel sequence) resolves the identity.
            return try bufferRemote(item)
        }
        if event.sequence == applied + 1 {
            guard try addPending(item) else { return true }
            return try applyPending()
        }
        // Both current and retired future events occupy a real channel position.
        // A retired event remains pending and cannot change state, but the Mac
        // consumes it once its position becomes contiguous.
        return try bufferRemote(item)
    }
    private enum RemoteDisposition { case current,retired,newStart,unknown }
    private struct RemoteFlushOutcome {
        var changed = false
        var invalidated = false
    }
    private func remoteDisposition(event:RemoteAgentStateEvent,instance:RemoteAgentInstance,
                                   current:RemoteAgentInstance?,
                                   replay:RemoteInstanceReplayFilter) -> RemoteDisposition {
        if current?.id == instance.id { return .current }
        if replay.contains(instance.id) { return .retired }
        return event.kind == .start ? .newStart : .unknown
    }
    private func outsideRemoteOrderingWindow(_ sequence:Int64,applied:Int64) -> Bool {
        sequence > applied && sequence - applied > Int64(Self.remoteReorderLimit)
    }
    /// A gap that cannot be filled without dropping events makes the remote
    /// input state unreliable. Keep the last known state for display, but
    /// block new assignments until a fresh start or reconnect.
    private func markRemoteOrderingLost(memberID:UUID,next:inout AgentAvailability,at now:Date,unreliable:Int64) throws {
        remotePending[memberID] = nil
        remoteLost.insert(memberID)
        remoteUnreliable[memberID] = unreliable > 0 ? unreliable : nil
        guard next.remoteOrderingGap != true else { return }
        next.remoteOrderingGap = true
        try commit { snapshot in
            snapshot.availability[memberID] = next
            snapshot.engine.reconcile(availability:snapshot.availability,at:now)
        }
    }
    private func remoteTransition(_ event:RemoteAgentStateEvent,instance:RemoteAgentInstance,
                                  member:CollaborationGraph.Member,next:inout AgentAvailability,
                                  limited:inout UUID?,at now:Date) -> Bool {
        if next.input == .ended, event.kind != .rateLimit { return false }
        var changed = false
        switch event.kind {
        case .start:
            if next.input == .idle { next.input = .unknown; changed = true }
        case .working:
            limited = nil
            if next.input != .working { next.input = .working; changed = true }
            if !next.agentVerified { next.agentVerified = true; changed = true }
        case .toolActivity:
            if next.input != .working { next.input = .working; changed = true }
        case .permission:
            if next.input != .permission { next.input = .permission; changed = true }
        case .notification:
            if next.input == .idle { next.input = .unknown; changed = true }
        case .idle:
            if next.input == .unknown { next.input = .idle; changed = true }
        case .unknown:
            if next.input != .unknown { next.input = .unknown; changed = true }
        case .completed:
            // A completion proves only the current working turn ended. It
            // never clears a permission wait: without a turn identifier a
            // delayed Stop from the previous turn is indistinguishable from
            // a fresh one, so permission is released only by a newer prompt,
            // tool activity, interrupt or session end.
            if next.input == .working {
                let before = next.cooldown
                next.cooldown.successfulRequest(at:now)
                if next.cooldown != before { changed = true }
                next.input = .unknown; changed = true
            }
        case .rateLimit:
            if limited != instance.id {
                let limit = AgentRateLimitEvent(id:UUID().uuidString,at:now,source:.structured)
                if next.cooldown.observe(limit,estimate:member.launch.estimatedCooldownSeconds) { changed = true }
                limited = instance.id
            }
            if next.input != .ended, next.input != .unknown { next.input = .unknown; changed = true }
        case .ended:
            if next.input != .ended { next.input = .ended; changed = true }
        }
        return changed
    }
    func batchLimit(ticket:UUID,credential:Credential,at now:Date,tool:CollaborationGraph.Tool,retryAfter:Int?) throws {
        lock.lock(); defer { lock.unlock() }
        let member=try authenticate(credential)
        guard tool.adapter.supportsBatch, retryAfter == nil || tool.adapter.retryTiming,
              retryAfter.map({ (1...31_536_000).contains($0) }) ?? true,
              state.engine.graph.members.contains(where:{ $0.id == member && $0.tool == tool }),
              let status=state.availability[member],status.connected,status.contractAcknowledged,
              state.engine.runs.values.contains(where:{ run in
                  run.tickets.contains { $0.memberID == member && $0.id == ticket &&
                      $0.processIdentity == credential.processIdentity && $0.round == run.round }
              }) else { throw CollaborationError.unauthorized }
        try rateLimit(member:member,event:.init(id:tool.rawValue+":"+ticket.uuidString,at:now,source:.structured,
                                               retryAfter:retryAfter.map { Double($0) }))
    }
    public func rateLimit(member:UUID,event:AgentRateLimitEvent) throws {
        lock.lock(); defer { lock.unlock() }
        guard let config = state.engine.graph.members.first(where:{ $0.id == member })?.launch else { throw CollaborationError.unauthorized }
        var next = state.availability[member] ?? AgentAvailability()
        guard next.cooldown.observe(event,estimate:config.estimatedCooldownSeconds) else { return }
        try commit { $0.availability[member] = next; $0.engine.reconcile(availability:$0.availability,at:event.at) }
    }
    public func completedTurn(member:UUID,process:UUID,at date:Date) throws {
        lock.lock(); defer { lock.unlock() }
        guard !closed, date.timeIntervalSince1970.isFinite,
              var status = state.availability[member], status.processIdentity == process,
              status.connected else { return }
        let previous = status.cooldown
        status.cooldown.successfulRequest(at:date)
        guard status.cooldown != previous else { return }
        try commit { $0.availability[member] = status }
    }
    public func claim(at now:Date) throws -> [CollaborationEngine.Ticket] {
        lock.lock(); defer { lock.unlock() }; return try commit { try $0.engine.claim(availability:$0.availability,at:now) }
    }
    /// Level-triggered production scheduling. Manual mode deliberately does not
    /// claim here: a ticket is evidence of work dispatch, not merely an offer.
    @discardableResult public func advanceAutomaticSchedule(at now:Date) throws -> [CollaborationEngine.Ticket] {
        lock.lock(); defer { lock.unlock() }
        guard !closed,state.automatic else { return [] }
        return try commit { try $0.engine.claim(availability:$0.availability,at:now) }
    }

    public func setAutomatic(_ enabled:Bool) throws {
        lock.lock(); defer { lock.unlock() }
        guard state.automatic != enabled else { return }
        try commit { $0.automatic = enabled }
    }

    public enum Notice:Hashable {
        case introduction
        case task(work:UUID,ticket:UUID)
        case message(UUID)
    }

    /// Ephemeral preview. A new hello after reconnect cannot reuse a prior offer.
    public struct ManualOffer:CustomStringConvertible,CustomDebugStringConvertible {
        public var description:String { "ManualOffer(work: \(ticket.workID), round: \(ticket.round))" }
        public var debugDescription:String { description }
        public let ticket:CollaborationEngine.Ticket
        fileprivate let revision:UUID
        fileprivate let credential:Credential
        fileprivate let run:CollaborationEngine.Run
    }
    public func manualOffer(member:UUID,process:UUID,at now:Date) throws -> ManualOffer? {
        lock.lock(); defer { lock.unlock() }
        guard !closed, let credential=credentials[member], credential.processIdentity == process,
              state.availability[member]?.remoteOrderingGap != true else { return nil }
        var engine=state.engine
        guard let ticket=try engine.claim(availability:state.availability,at:now,only:member,ownerConfirmed:true).first,
              ticket.processIdentity == process, let run=state.engine.runs[ticket.workID] else { return nil }
        let revision=manualPreviews[member] ?? UUID()
        manualPreviews[member]=revision
        return ManualOffer(ticket:ticket,revision:revision,credential:credential,run:run)
    }
    public func confirmManual(_ offer:ManualOffer,at now:Date) throws -> CollaborationEngine.Ticket {
        lock.lock(); defer { lock.unlock() }
        let member=try authenticate(offer.credential)
        guard state.availability[member]?.remoteOrderingGap != true else { throw CollaborationError.staleRound }
        var engine=state.engine
        guard manualPreviews[member] == offer.revision, state.engine.runs[offer.ticket.workID] == offer.run,
              let ticket=try engine.claim(availability:state.availability,at:now,only:member,ownerConfirmed:true).first,
              ticket.processIdentity == offer.ticket.processIdentity, ticket.workID == offer.ticket.workID,
              ticket.round == offer.ticket.round, ticket.instructions == offer.ticket.instructions else {
            throw CollaborationError.staleRound
        }
        try commit { $0.engine=engine }
        manualPreviews[member]=nil
        return ticket
    }

    /// Owner only. The caller rechecks the foreground process and input
    /// generation immediately before submitting the short notice.
    public func notice(member:UUID,process:UUID,manual:Bool,alreadySent:Set<Notice>,
                       at now:Date) throws -> Notice? {
        lock.lock(); defer { lock.unlock() }
        guard !closed, manual || state.automatic,
              let graphMember = state.engine.graph.members.first(where:{ $0.id == member }),
              manual || graphMember.binding?.hostID == nil,
              credentials[member]?.processIdentity == process,
              let status = state.availability[member], status.processIdentity == process,
              status.remoteOrderingGap != true,
              status.canRemainAssigned(at:now), status.input == .idle else { return nil }
        if !status.contractAcknowledged {
            return manual || !alreadySent.contains(.introduction) ? .introduction : nil
        }
        // Never choose an arbitrary assignment if the one-ticket invariant is violated.
        let active = state.engine.runs.values.lazy.flatMap(\.tickets).filter { $0.memberID == member }.prefix(2)
        guard active.count <= 1 else { return nil }
        var ticket = active.first
        if ticket == nil {
            var engine = state.engine
            ticket = try engine.claim(availability:state.availability,at:now,only:member).first
            if engine != state.engine { try commit { $0.engine = engine } }
        }
        if let ticket, ticket.processIdentity == process, ticket.ownerConfirmed != true {
            let task = Notice.task(work:ticket.workID,ticket:ticket.id)
            if !alreadySent.contains(task) { return task }
        }
        for message in state.messages {
            guard let receipt = message.deliveries[member], receipt != .acknowledged else { continue }
            // A queued message can become obsolete after it was accepted.
            guard !message.stale, state.engine.runs[message.workID]?.round == message.round else { continue }
            let hint = Notice.message(message.id)
            if !alreadySent.contains(hint) { return hint }
        }
        return nil
    }
    /// Keep the final PTY enqueue atomic with respect to acknowledgements and round changes.
    public func submitNotice(_ notice:Notice,member:UUID,process:UUID,manual:Bool,
                             at now:Date,queue:()->Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !closed, manual || state.automatic,
              let graphMember = state.engine.graph.members.first(where:{ $0.id == member }),
              manual || graphMember.binding?.hostID == nil,
              credentials[member]?.processIdentity == process,
              let status=state.availability[member],status.processIdentity == process,
              status.canRemainAssigned(at:now) else { return false }
        switch notice {
        case .introduction:
            guard !status.contractAcknowledged else { return false }
        case .task(let work,let ticket):
            guard status.contractAcknowledged,state.engine.runs[work]?.tickets.contains(where:{
                $0.id == ticket && $0.memberID == member && $0.processIdentity == process && $0.ownerConfirmed != true
            }) == true else { return false }
        case .message(let id):
            guard status.contractAcknowledged,let message=state.messages.first(where:{ $0.id == id }),
                  !message.stale,state.engine.runs[message.workID]?.round == message.round,
                  let receipt=message.deliveries[member],receipt != .acknowledged else { return false }
        }
        return queue()
    }

    /// Native owner only; this is deliberately not a board RPC/Agent verb.
    /// Reason and transition are written in the same atomic snapshot. A retry
    /// of an already committed request ID returns its receipt without replay.
    @discardableResult public func workAction(id:UUID=UUID(),kind:BoardWorkAction.Kind,work expected:CollaborationGraph.Work,
                                             run expectedRun:CollaborationEngine.Run,target:UUID?=nil,reason:String,
                                             shareWith expectedTarget:CollaborationGraph.Work?=nil,at now:Date) throws -> BoardWorkAction {
        lock.lock();defer { lock.unlock() }
        let shareReason = expectedTarget != nil
        guard !shareReason || (kind == .repair && expectedTarget?.id == target) else { throw CollaborationError.invalidConfiguration }
        guard !closed,BoardWorkAction.validReason(reason),now.timeIntervalSince1970.isFinite else { throw CollaborationError.invalidMessage }
        let reason=reason.trimmingCharacters(in:.whitespacesAndNewlines)
        if let existing=state.ownerActions?.first(where:{ $0.id==id }) {
            guard existing.kind==kind,existing.workID==expected.id,existing.round==expectedRun.round,
                  existing.targetID==target,existing.reason==reason,
                  (existing.sharedWithRepairTeam == true) == shareReason else { throw CollaborationError.invalidMessage }
            return existing
        }
        if let expectedTarget, state.engine.graph.work(expectedTarget.id) != expectedTarget { throw CollaborationError.staleRound }
        guard state.engine.graph.work(expected.id)==expected,state.engine.runs[expected.id]==expectedRun,
              expectedRun.phase != .passed,(state.ownerActions?.count ?? 0)<2000,
              (kind == .repair) == (target != nil),target.map({ state.engine.graph.work($0) != nil }) ?? true else { throw CollaborationError.staleRound }
        if kind == .invite {
            guard expected.kind == .review,expected.assignments.contains(where:{ $0.duty == .onDemand }),!expectedRun.manualIntervention else { throw CollaborationError.invalidConfiguration }
        }
        return try commit { snapshot in
            if kind == .invite { try snapshot.engine.invite(expected.id) }
            else { try snapshot.engine.humanDecision(expected.id,pass:kind == .approve,reason:reason,target:target,
                                                    sharedRepairID:shareReason ? id : nil) }
            guard let run=snapshot.engine.runs[expected.id] else { throw CollaborationError.invalidGraph }
            let action=BoardWorkAction(id:id,kind:kind,workID:expected.id,workName:expected.name,round:expectedRun.round,reason:reason,createdAt:now,
                                       targetID:target,targetName:target.flatMap { snapshot.engine.graph.work($0)?.name },
                                       sharedWithRepairTeam:shareReason ? true : nil,
                                       phaseBefore:expectedRun.phase,phaseAfter:run.phase,roundAfter:run.round)
            snapshot.ownerActions=(snapshot.ownerActions ?? [])+[action];return action
        }
    }
    /// Toggle only the manual gate. Connection, cooldown, contract and observed
    /// input state remain independent; resume never types or claims a task.
    public func setPaused(member expected:CollaborationGraph.Member,paused:Bool,at now:Date) throws {
        lock.lock();defer { lock.unlock() }
        guard now.timeIntervalSince1970.isFinite,state.engine.graph.members.first(where:{ $0.id==expected.id })==expected else { throw CollaborationError.staleRound }
        try commit { snapshot in
            var availability=snapshot.availability[expected.id] ?? AgentAvailability();availability.paused=paused
            snapshot.availability[expected.id]=availability;snapshot.engine.reconcile(availability:snapshot.availability,at:now)
        }
    }
    public func updateGraph(_ graph:CollaborationGraph) throws {
        lock.lock(); defer { lock.unlock() }
        let changed = Set(graph.members.filter { member in
            let previous=state.engine.graph.members.first { $0.id == member.id }
            return previous?.binding != member.binding || previous?.tool != member.tool
        }.map(\.id))
        try commit { snapshot in
            try snapshot.engine.updateGraph(graph)
            let ids = Set(graph.members.map(\.id)); snapshot.availability = snapshot.availability.filter { ids.contains($0.key) }
            for id in changed {
                snapshot.engine.invalidateTickets(for:id)
                snapshot.availability[id]?.connected = false; snapshot.availability[id]?.agentVerified = false
                snapshot.availability[id]?.contractAcknowledged = false; snapshot.availability[id]?.processIdentity = nil; snapshot.availability[id]?.input = .unknown
                snapshot.availability[id]?.remoteAgent = nil; snapshot.availability[id]?.remoteOrderingGap = nil
            }
        }
        credentials = credentials.filter { member,credential in
            !changed.contains(member) && state.engine.graph.members.contains { $0.id == member && $0.binding != nil } && state.availability[member]?.processIdentity == credential.processIdentity
        }
        let remaining = Set(graph.members.map(\.id))
        remoteApplied = remoteApplied.filter { remaining.contains($0.key) && !changed.contains($0.key) }
        remotePending = remotePending.filter { remaining.contains($0.key) && !changed.contains($0.key) }
        remoteLost = remoteLost.intersection(remaining).subtracting(changed)
        remoteUnreliable = remoteUnreliable.filter { remaining.contains($0.key) && !changed.contains($0.key) }
        remoteReplay = remoteReplay.filter { remaining.contains($0.key) && !changed.contains($0.key) }
        remoteLimited = remoteLimited.filter { remaining.contains($0.key) && !changed.contains($0.key) }
    }
    @discardableResult public func post(_ request:BoardPost,credential:Credential,at now:Date) throws -> BoardMessage {
        lock.lock(); defer { lock.unlock() }
        let member = try authenticate(credential); try request.validate()
        guard request.channel == state.engine.graph.id,let work = state.engine.graph.work(request.workID),let run = state.engine.runs[request.workID],
              work.assignments.contains(where:{ $0.memberID == member }),request.round <= run.round else { throw CollaborationError.unauthorized }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let requestHash = Self.hash(try encoder.encode(request))
        if let existing = state.messages.first(where:{ $0.id == request.id }) {
            guard existing.sender == member,existing.requestHash == requestHash else { throw CollaborationError.unauthorized }; return existing
        }
        let recipients:[UUID]
        switch request.audience {
        case .all: recipients = state.engine.graph.members.map(\.id).filter { $0 != member }
        case .work: recipients = work.assignments.map(\.memberID).filter { $0 != member }
        case .members:
            let allowed = Set(state.engine.graph.members.map(\.id))
            guard !request.recipients.isEmpty,request.recipients.allSatisfy({ allowed.contains($0) }) else { throw CollaborationError.unauthorized }
            recipients = request.recipients
        }
        if let reply = request.replyTo {
            guard state.messages.contains(where:{ $0.id == reply && $0.workID == request.workID && $0.visible(to:member) }) else { throw CollaborationError.unauthorized }
        }
        for item in request.evidence where item.kind == .message {
            guard let id = UUID(uuidString:item.location),state.messages.contains(where:{ $0.id == id && $0.visible(to:member) }) else { throw CollaborationError.unauthorized }
        }
        let stale = request.round < run.round
        let bytes = request.detail.map { Data($0.utf8) },detailHash = bytes.map(Self.hash)
        let message = BoardMessage(id:request.id,channel:request.channel,sender:member,workID:work.id,round:request.round,kind:request.kind,summary:request.summary,createdAt:now,
            recipients:recipients,replyTo:request.replyTo,evidence:request.evidence,stale:stale,requestHash:requestHash,detailHash:detailHash,detailBytes:bytes?.count ?? 0,
            deliveries:Dictionary(uniqueKeysWithValues:recipients.map { ($0,.queued) }))
        let created = try bytes.map { try storage.writeDetail($0,id:message.id) } ?? false
        do {
            return try commit { snapshot in
                if !stale,let result = try Self.completion(request,member:member,work:work) {
                    snapshot.engine.reconcile(availability:snapshot.availability,at:now)
                    guard let id = request.ticketID,let ticket = snapshot.engine.runs[work.id]?.tickets.first(where:{ $0.id == id && $0.memberID == member && $0.processIdentity == credential.processIdentity }) else { throw CollaborationError.staleRound }
                    try snapshot.engine.submit(result,ticket:ticket,adjudication:request.kind == .verdict)
                }
                snapshot.messages.append(message); return message
            }
        } catch { if created { storage.removeDetail(message.id) }; throw error }
    }
    private static func completion(_ request:BoardPost,member:UUID,work:CollaborationGraph.Work) throws -> CollaborationEngine.Result? {
        let verdict:CollaborationEngine.Verdict
        switch request.kind {
        case .propose,.question,.reply: return nil
        case .agree,.reject:
            guard work.kind == .discussion else { throw CollaborationError.invalidMessage }
            verdict = request.kind == .agree ? .pass : .fail
        case .deliver:
            guard work.kind == .execution || work.kind == .audit else { throw CollaborationError.invalidMessage }; verdict = request.result ?? .pass
        case .check,.verdict:
            guard work.kind == .review,let result = request.result else { throw CollaborationError.invalidMessage }; verdict = result
        case .blocked: verdict = .blocked
        }
        return .init(memberID:member,messageID:request.id,verdict:verdict,evidence:request.evidence.map { $0.kind.rawValue+":"+$0.location },responsibleWork:request.responsibleWork,blocker:request.blocker)
    }
    public func messages(_ credential:Credential) throws -> [BoardMessage] {
        lock.lock(); defer { lock.unlock() }; let member = try authenticate(credential)
        return state.messages.filter { $0.visible(to:member) }
    }
    public func status(_ credential:Credential) throws -> BoardStatus {
        lock.lock(); defer { lock.unlock() }; let member = try authenticate(credential)
        let works = state.engine.graph.works.filter { $0.assignments.contains { $0.memberID == member } }.compactMap { work -> BoardStatus.Work? in
            guard let run = state.engine.runs[work.id] else { return nil }
            return .init(id:work.id,name:work.name,kind:work.kind,round:run.round,phase:run.phase,ticket:run.tickets.first { $0.memberID == member })
        }
        return .init(channel:state.engine.graph.id,memberID:member,contractVersion:1,input:state.availability[member]?.input ?? .unknown,works:works)
    }
    public func task(_ id:UUID,credential:Credential) throws -> BoardTaskContext {
        lock.lock(); defer { lock.unlock() }; let member = try authenticate(credential)
        guard var work = state.engine.graph.work(id),let assignment = work.assignments.first(where:{ $0.memberID == member }) else { throw CollaborationError.unauthorized }
        let ticket=state.engine.runs[id]?.tickets.first { $0.memberID == member }
        // Other members' private role drafts are not part of this member's task.
        let others=work.assignments.filter { $0.memberID != member }
        work.assignments = [assignment]
        let frozen=ticket?.instructions
        var context=BoardTaskContext(work:frozen?.work ?? work,workspaceGoal:frozen?.workspaceGoal ?? state.engine.graph.goal,
                                     assignment:frozen?.assignment ?? assignment,ticket:ticket)
        guard ticket != nil else { return context }
        context.channel=state.engine.graph.id
        context.peerIDs=others.filter { $0.duty == .participant }.map(\.memberID)
        if work.kind == .review && context.assignment.duty == .participant {
            context.judgeIDs=others.filter { $0.duty == .onDemand }.map(\.memberID)
        }
        if let actionID = state.engine.runs[id]?.sharedRepairID {
            context.ownerRepairReason = state.ownerActions?.first {
                $0.id == actionID && $0.kind == .repair && $0.targetID == id && $0.sharedWithRepairTeam == true
            }?.reason
        }
        let graph=state.engine.graph
        func target(_ work:CollaborationGraph.Work) -> BoardTaskContext.Target {
            let participants=work.assignments.filter { $0.duty == .participant && $0.memberID != member }
            return .init(workID:work.id,memberIDs:participants.map(\.memberID))
        }
        let direct=Set(graph.edges.filter { $0.from == id }.map(\.to))
        context.deliveryTargets=graph.works.filter { direct.contains($0.id) }.map(target)
        context.repairTarget=work.reworkTarget.flatMap { graph.work($0) }.map(target)
        var upstream=Set<UUID>()
        for dependency in state.engine.graph.upstream(id) {
            guard let run=state.engine.runs[dependency], run.phase == .passed else { continue }
            upstream.formUnion(run.results.map(\.messageID))
            upstream.formUnion(run.verdicts.map(\.messageID))
        }
        let repairs=Set(state.engine.runs[id]?.repairMessageIDs ?? [])
        let judging=work.kind == .review && context.assignment.duty == .onDemand
        let checks=judging ? state.engine.runs[id]?.results ?? [] : []
        var decisions=[UUID:CollaborationEngine.Verdict]()
        for check in checks { decisions[check.messageID]=check.verdict }
        var visibleChecks=[UUID](), visibleDecisions=[String:CollaborationEngine.Verdict]()
        var inputs=[UUID](), feedback=[UUID](), pending=[UUID]()
        var summaries=[BoardTaskContext.InputSummary]()
        var remainingBytes=64*1024
        for message in state.messages where !message.stale && message.visible(to:member) {
            guard upstream.contains(message.id) || repairs.contains(message.id) || decisions[message.id] != nil else { continue }
            if let receipt=message.deliveries[member], receipt != .acknowledged {
                pending.append(message.id)
            }
            if let verdict=decisions[message.id] {
                visibleChecks.append(message.id)
                visibleDecisions[message.id.uuidString]=verdict
            }
            if upstream.contains(message.id) { inputs.append(message.id) }
            if repairs.contains(message.id) { feedback.append(message.id) }
            if summaries.count < 32, message.summary.utf8.count <= remainingBytes {
                summaries.append(.init(id:message.id,kind:message.kind,summary:message.summary,hasDetail:message.detailHash != nil))
                remainingBytes -= message.summary.utf8.count
            }
        }
        context.inputSummaries=summaries
        context.pendingInputIDs=pending
        if judging {
            context.reviewMessageIDs=visibleChecks
            context.reviewDecisions=visibleDecisions
        }
        context.upstreamMessageIDs=inputs
        context.repairMessageIDs=feedback
        return context
    }
    public func read(_ id:UUID,credential:Credential) throws -> (BoardMessage,String?) {
        lock.lock(); defer { lock.unlock() }; let member = try authenticate(credential)
        guard let message = state.messages.first(where:{ $0.id == id && $0.visible(to:member) }) else { throw CollaborationError.unauthorized }
        return (message,try message.detailHash.map { try storage.readDetail(id,hash:$0,size:message.detailBytes) })
    }
    @discardableResult public func acknowledge(_ id:UUID,credential:Credential) throws -> Bool {
        lock.lock(); defer { lock.unlock() }; let member = try authenticate(credential)
        guard let i = state.messages.firstIndex(where:{ $0.id == id && $0.recipients.contains(member) }) else { throw CollaborationError.unauthorized }
        guard state.messages[i].deliveries[member] != .acknowledged else { return false }
        try commit { $0.messages[i].deliveries[member] = .acknowledged }
        return true
    }
    public func delivered(_ id:UUID,to member:UUID) throws {
        lock.lock(); defer { lock.unlock() }
        guard let i = state.messages.firstIndex(where:{ $0.id == id && $0.recipients.contains(member) }) else { throw CollaborationError.invalidMessage }
        guard state.messages[i].deliveries[member] == .queued else { return }
        try commit { $0.messages[i].deliveries[member] = .delivered }
    }
    private static func hash(_ data:Data) -> String { SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() }
    public func close() {
        lock.lock(); defer { lock.unlock() }
        closed = true; credentials = [:]; remoteApplied = [:]; remotePending = [:]; remoteLost = []; remoteUnreliable = [:]; remoteReplay = [:]; remoteLimited = [:]; storage.releaseOwnership()
    }
    deinit { close() }
}

public final class CollaborationBoardStorage {
    public let directory:URL
    public static let maximumBytes = 16*1024*1024
    private var ownerFD:Int32 = -1
    public init(directory:URL) { self.directory=directory }
    public func read() throws -> CollaborationBoardSnapshot? {
        guard let bytes = try readFile("board-state.json",maximum:Self.maximumBytes) else { return nil }
        let state = try JSONDecoder().decode(CollaborationBoardSnapshot.self,from:bytes); try state.validate(); return state
    }
    fileprivate func write(_ snapshot:CollaborationBoardSnapshot) throws {
        try snapshot.validate(); let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(snapshot); guard bytes.count <= Self.maximumBytes else { throw SessionLayoutError.tooLarge }
        try writeFile(bytes,name:"board-state.json")
    }
    fileprivate func writeDetail(_ bytes:Data,id:UUID) throws -> Bool {
        let name = "detail-"+id.uuidString.lowercased()+".md"
        if let existing = try readFile(name,maximum:256*1024) {
            guard existing == bytes else { throw CollaborationError.storage }; return false
        }
        try writeFile(bytes,name:name); return true
    }
    fileprivate func removeDetail(_ id:UUID) { try? FileManager.default.removeItem(at:directory.appendingPathComponent("detail-"+id.uuidString.lowercased()+".md")) }
    fileprivate func readDetail(_ id:UUID,hash:String,size:Int) throws -> String {
        guard let bytes = try readFile("detail-"+id.uuidString.lowercased()+".md",maximum:256*1024),bytes.count == size,
              SHA256.hash(data:bytes).map({ String(format:"%02x",$0) }).joined() == hash,
              let text = String(data:bytes,encoding:.utf8) else { throw CollaborationError.storage }; return text
    }
    private func readFile(_ name:String,maximum:Int) throws -> Data? {
        let fd = open(directory.appendingPathComponent(name).path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK)
        if fd < 0 { if errno == ENOENT { return nil }; throw SessionLayoutError.file(errno) }
        defer { close(fd) }; var info = stat()
        guard fstat(fd,&info) == 0,info.st_mode & S_IFMT == S_IFREG,info.st_uid == geteuid(),info.st_mode & 0o077 == 0 else { throw CollaborationError.storage }
        guard info.st_size <= maximum else { throw SessionLayoutError.tooLarge }
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:false); var bytes = Data()
        while let chunk = try handle.read(upToCount:65536),!chunk.isEmpty { bytes.append(chunk); guard bytes.count <= maximum else { throw SessionLayoutError.tooLarge } }
        return bytes
    }
    private func writeFile(_ bytes:Data,name:String) throws {
        guard ownerFD >= 0 else { throw CollaborationError.storage }
        try ensureDirectory()
        let temporary = directory.appendingPathComponent(".board-"+UUID().uuidString)
        let fd = open(temporary.path,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0o600)
        guard fd >= 0 else { throw SessionLayoutError.file(errno) }
        defer { Darwin.close(fd); try? FileManager.default.removeItem(at:temporary) }
        try FileHandle(fileDescriptor:fd,closeOnDealloc:false).write(contentsOf:bytes)
        guard fsync(fd) == 0,rename(temporary.path,directory.appendingPathComponent(name).path) == 0 else { throw SessionLayoutError.file(errno) }
    }
    private func ensureDirectory() throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        var info = stat()
        guard lstat(directory.path,&info) == 0,info.st_mode & S_IFMT == S_IFDIR,info.st_uid == geteuid(),info.st_mode & 0o077 == 0 else { throw CollaborationError.storage }
    }
    fileprivate func takeOwnership() throws {
        try ensureDirectory()
        let fd = open(directory.appendingPathComponent(".board-owner").path,O_RDWR|O_CREAT|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK,0o600)
        guard fd >= 0 else { throw SessionLayoutError.file(errno) }
        var info = stat()
        guard fstat(fd,&info) == 0,info.st_mode & S_IFMT == S_IFREG,info.st_uid == geteuid(),info.st_mode & 0o077 == 0,
              flock(fd,LOCK_EX|LOCK_NB) == 0 else { Darwin.close(fd); throw CollaborationError.storage }
        ownerFD = fd
    }
    fileprivate func releaseOwnership() { if ownerFD >= 0 { Darwin.close(ownerFD); ownerFD = -1 } }
    deinit { releaseOwnership() }
}
