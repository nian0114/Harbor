import Foundation

/// Deterministic runtime rules. The native controller supplies verified process
/// availability and persists changes before actually dispatching any input.
public struct CollaborationEngine: Codable, Equatable {
    public enum Verdict:String,Codable { case pass,fail,blocked }
    public enum Phase:String,Codable { case waiting,running,blocked,adjudication,human,passed }
    public enum HumanReason:String,Codable { case missingMembers,missingTarget,missingJudges,tie,disagreement,roundLimit,allFailed,exhaustedParticipant,policy,blocker,changedConfiguration }
    public struct Result: Codable, Equatable {
        public let memberID:UUID,messageID:UUID,verdict:Verdict,evidence:[String],responsibleWork:UUID?,blocker:Bool
        public init(memberID:UUID,messageID:UUID = UUID(),verdict:Verdict,evidence:[String] = [],responsibleWork:UUID? = nil,blocker:Bool = false) {
            self.memberID=memberID; self.messageID=messageID; self.verdict=verdict; self.evidence=evidence; self.responsibleWork=responsibleWork; self.blocker=blocker
        }
    }
    public struct Ticket: Codable, Equatable {
        public let id:UUID,workID:UUID,memberID:UUID,round:Int,processIdentity:UUID
        public let instructions:TaskInstructions?
        public internal(set) var ownerConfirmed:Bool?
        public init(id:UUID = UUID(),workID:UUID,memberID:UUID,round:Int,processIdentity:UUID,instructions:TaskInstructions? = nil) {
            self.id=id; self.workID=workID; self.memberID=memberID; self.round=round; self.processIdentity=processIdentity
            self.instructions=instructions
        }
    }
    /// Immutable per-dispatch text. Other members' drafts and launch credentials
    /// never enter this record. Optional on old tickets for schema-1 decoding.
    public struct TaskInstructions:Codable,Equatable {
        public let work:CollaborationGraph.Work,workspaceGoal:String,assignment:CollaborationGraph.Assignment
        init(work:CollaborationGraph.Work,workspaceGoal:String,assignment:CollaborationGraph.Assignment) {
            var own=work; own.assignments=[assignment]
            self.work=own; self.workspaceGoal=workspaceGoal; self.assignment=assignment
        }
        func validate(member:UUID,workID:UUID) throws {
            guard work.id == workID,assignment.memberID == member,work.assignments == [assignment] else { throw CollaborationError.invalidGraph }
            var sample=CollaborationGraph(),own=work
            own.leaderID=nil; own.reworkTarget=nil
            sample.goal=workspaceGoal; sample.members=[.init(id:member,name:"Task member")]; sample.works=[own]
            try sample.validate()
        }
    }
    public struct RoundRecord: Codable, Equatable {
        public let round:Int,results:[Result],verdicts:[Result],phase:Phase
        public var dispatched:[Ticket]?
    }
    public struct Run: Codable, Equatable {
        public var round = 1
        public var discussionRound = 1
        public var phase:Phase = .waiting
        public var humanReason:HumanReason?
        public var tickets:[Ticket] = [],executors:[UUID] = [],results:[Result] = [],verdicts:[Result] = []
        public var failures:[UUID:Int] = [:]
        public var history:[RoundRecord] = []
        public var dispatched:[Ticket]?
        public var repairs:[UUID] = []
        public var repairMessageIDs:[UUID]?
        var sharedRepairID:UUID?
        public var manualIntervention = false
        public init() {}
        fileprivate mutating func removeTickets(where predicate:(Ticket) -> Bool) {
            tickets.removeAll(where:predicate)
            if tickets.isEmpty && phase == .running { phase = .waiting }
        }
        fileprivate mutating func nextRound(discussing:Bool = false) {
            history.append(.init(round:round,results:results,verdicts:verdicts,phase:phase,dispatched:dispatched))
            round += 1; phase = .waiting; humanReason = nil
            discussionRound = discussing ? discussionRound+1 : 1
            tickets = []; executors = []; results = []; verdicts = []; manualIntervention = false
            dispatched=nil
            repairMessageIDs=nil
            sharedRepairID=nil
        }
    }
    public enum Decision: Equatable {
        case waiting,blocked,assist,passed,nextRound,rework([UUID]),human(HumanReason)
    }
    public private(set) var graph:CollaborationGraph
    public private(set) var runs:[UUID:Run]
    public init(graph:CollaborationGraph) throws {
        try graph.validate(); self.graph=graph; runs = Dictionary(uniqueKeysWithValues:graph.works.map { ($0.id,Run()) })
    }
    public static func decision(work:CollaborationGraph.Work,run:Run) -> Decision {
        let participants = work.assignments.filter { $0.duty == .participant }.map(\.memberID)
        let judges = work.assignments.filter { $0.duty == .onDemand }.map(\.memberID)
        guard !participants.isEmpty else { return .human(.missingMembers) }
        let relevant = run.results.filter { participants.contains($0.memberID) }
        if relevant.contains(where:{ $0.blocker }) ||
            run.verdicts.contains(where:{ $0.blocker && judges.contains($0.memberID) }) {
            return .human(.blocker)
        }
        if relevant.contains(where:{ $0.verdict == .blocked }) {
            let invited = work.intervention == nil || work.intervention == .disagreementOrBlocked || run.manualIntervention
            let missing = judges.contains { id in !run.verdicts.contains { $0.memberID == id } }
            return work.kind == .review && invited && missing ? .assist : .blocked
        }
        let required = work.kind == .execution || work.kind == .audit ? run.executors : participants
        guard !required.isEmpty,required.allSatisfy({ id in relevant.contains { $0.memberID == id } }) else { return .waiting }
        let results = relevant.filter { required.contains($0.memberID) }
        func rework(_ failures:[Result]) -> Decision {
            let targets = failures.compactMap { $0.responsibleWork ?? work.reworkTarget }
            guard targets.count == failures.count,!targets.isEmpty else { return .human(.missingTarget) }
            return .rework(Array(Set(targets)).sorted { $0.uuidString < $1.uuidString })
        }
        func vote(_ votes:[Result],_ policy:CollaborationGraph.Policy) -> Decision {
            if policy == .human { return .human(.policy) }
            let pass = votes.filter { $0.verdict == .pass }.count,fail = votes.filter { $0.verdict == .fail }.count
            if policy == .unanimous { return pass == votes.count ? .passed : fail == votes.count ? rework(votes) : .human(.disagreement) }
            if pass > votes.count/2 { return .passed }
            if fail > votes.count/2 { return rework(votes.filter { $0.verdict == .fail }) }
            return .human(.tie)
        }
        switch work.kind {
        case .execution,.audit:
            return results.allSatisfy { $0.verdict == .pass } ? .passed : rework(results.filter { $0.verdict == .fail })
        case .discussion:
            if work.policy == .human { return .human(.policy) }
            let passes = results.filter { $0.verdict == .pass }.count
            let accepted = work.policy == .unanimous ? passes == participants.count : passes > participants.count/2
            if accepted { return .passed }
            return run.discussionRound < work.roundLimit ? .nextRound : .human(.roundLimit)
        case .review:
            if results.allSatisfy({ $0.verdict == .pass }) { return .passed }
            if results.allSatisfy({ $0.verdict == .fail }) { return rework(results) }
            guard !judges.isEmpty else { return .human(.missingJudges) }
            guard judges.allSatisfy({ id in run.verdicts.contains { $0.memberID == id } }) else {
                return work.intervention == .manual && !run.manualIntervention ? .human(.policy) : .assist
            }
            return vote(run.verdicts.filter { judges.contains($0.memberID) },work.policy)
        }
    }
    mutating func submitTerminal(_ result:Result,work:CollaborationGraph.Work) throws {
        runs[work.id]?.results.append(result)
        if work.kind == .execution || work.kind == .audit {
            runs[work.id]?.executors=work.assignments.filter { $0.duty == .participant }.map(\.memberID)
        }
        try evaluate(work.id)
    }
    /// No automatic action can turn a human gate into a pass.
    public mutating func evaluate(_ workID:UUID) throws {
        guard let work = graph.work(workID),var run = runs[workID] else { throw CollaborationError.invalidGraph }
        guard run.phase != .passed,run.phase != .human else { return }
        switch Self.decision(work:work,run:run) {
        case .waiting: break
        case .blocked: run.phase = .blocked
        case .assist: run.phase = .adjudication
        case .human(let reason): run.phase = .human; run.humanReason = reason; run.tickets = []
        case .nextRound: run.nextRound(discussing:true)
        case .passed:
            run.phase = .passed; run.tickets = []
            // Reset an implementer's failure streak only after acceptance of
            // the repair, never merely after its next unverified delivery.
            for target in run.repairs {
                if var repaired = runs[target] { for id in repaired.executors { repaired.failures[id] = 0 }; runs[target] = repaired }
            }
            run.repairs = []
        case .rework(let targets):
            guard targets.allSatisfy({ graph.work($0) != nil }) else { throw CollaborationError.invalidMessage }
            runs[workID] = run
            try returnForRepair(from:workID,targets:targets)
            return
        }
        runs[workID] = run
    }
    private mutating func returnForRepair(from source:UUID,targets:[UUID]) throws {
        var affected = Set<UUID>()
        for target in targets { affected.insert(target); affected.formUnion(graph.downstream(target)) }
        affected.insert(source)
        // Count the actual previous executors once per returned attempt.
        for target in targets {
            if var run = runs[target] { for member in run.executors { run.failures[member,default:0] += 1 }; runs[target] = run }
        }
        let fallback = graph.work(source)?.reworkTarget
        let feedback = (runs[source]?.results ?? []) + (runs[source]?.verdicts ?? [])
        for id in affected { runs[id]?.nextRound() }
        for target in targets {
            runs[target]?.repairMessageIDs = feedback.filter {
                $0.verdict == .fail && ($0.responsibleWork ?? fallback) == target
            }.map(\.messageID)
        }
        runs[source]?.repairs = targets
    }
    /// Supply the exact ticket with every completion. A delayed result from a
    /// replaced/offline process cannot complete its replacement's assignment.
    public mutating func submit(_ result:Result,ticket:Ticket,adjudication:Bool = false) throws {
        guard var run = runs[ticket.workID],let work = graph.work(ticket.workID),run.phase != .human,run.phase != .passed,
              ticket.round == run.round,ticket.memberID == result.memberID,run.tickets.contains(ticket),
              let assignment = work.assignments.first(where:{ $0.memberID == result.memberID }),
              (assignment.duty == .onDemand) == adjudication,
              result.evidence.count <= 32,result.evidence.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 4096 }),
              result.verdict == .pass || !result.evidence.isEmpty,
              !result.blocker || !result.evidence.isEmpty,
              result.responsibleWork.map({ graph.work($0) != nil }) ?? true else { throw CollaborationError.invalidMessage }
        if adjudication {
            guard result.verdict != .blocked else { throw CollaborationError.invalidMessage }
            run.verdicts.removeAll { $0.memberID == result.memberID }; run.verdicts.append(result)
            let judges = work.assignments.filter { $0.duty == .onDemand }.map(\.memberID)
            if judges.allSatisfy({ id in run.verdicts.contains { $0.memberID == id } }) { run.manualIntervention = false }
        } else {
            if work.kind == .review {
                let judges=Set(work.assignments.filter { $0.duty == .onDemand }.map(\.memberID))
                if !run.verdicts.isEmpty || run.tickets.contains(where:{ judges.contains($0.memberID) }) {
                    // A new primary result changes the evidence being judged.
                    // Earlier assistance and in-flight verdicts cannot decide it.
                    run.verdicts=[];run.tickets.removeAll { judges.contains($0.memberID) };run.manualIntervention=false
                    run.phase=run.tickets.contains(where:{ $0.id != ticket.id }) ? .running : .waiting
                }
            }
            run.results.removeAll { $0.memberID == result.memberID }; run.results.append(result)
        }
        run.removeTickets { $0.id == ticket.id }
        runs[ticket.workID] = run; try evaluate(ticket.workID)
    }
    /// Claims reserve one work per member, and never assume that an idle PTY
    /// is a verified Agent. on-demand members do not replace primary reviewers.
    public mutating func reconcile(availability:[UUID:AgentAvailability],at now:Date) {
        for id in runs.keys {
            runs[id]?.removeTickets { ticket in
                guard let state = availability[ticket.memberID] else { return true }
                if ticket.ownerConfirmed == true {
                    return !state.connected || !state.contractAcknowledged || state.paused ||
                        state.input == .ended || state.cooldown.active(at:now) || state.processIdentity != ticket.processIdentity
                }
                return !state.canRemainAssigned(at:now) || state.processIdentity != ticket.processIdentity
            }
        }
    }
    public mutating func claim(availability:[UUID:AgentAvailability],at now:Date,only member:UUID? = nil) throws -> [Ticket] {
        try claim(availability:availability,at:now,only:member,ownerConfirmed:false)
    }
    mutating func claim(availability:[UUID:AgentAvailability],at now:Date,only member:UUID?,ownerConfirmed:Bool) throws -> [Ticket] {
        reconcile(availability:availability,at:now)
        var occupied = Set(runs.values.flatMap { $0.tickets.map(\.memberID) }),claimed:[Ticket] = []
        for id in try graph.topologicalOrder() {
            guard let work = graph.work(id),var run = runs[id],run.phase != .passed,run.phase != .human,
                  graph.upstream(id).allSatisfy({ runs[$0]?.phase == .passed }) else { continue }
            let decision = Self.decision(work:work,run:run)
            let assisting = decision == .assist || run.manualIntervention
            let candidates = work.assignments.filter { ($0.duty == .onDemand) == assisting }
            if candidates.isEmpty {
                if !assisting { run.phase = .human; run.humanReason = .missingMembers; runs[id] = run }
                continue
            }
            let finished = Set((assisting ? run.verdicts : run.results).filter { $0.verdict != .blocked }.map(\.memberID))
            let active = Set(run.tickets.map(\.memberID))
            let limit = assisting ? candidates.count : work.concurrency
            let candidateIDs=Set(candidates.map(\.memberID))
            var capacity = max(0,limit-run.tickets.filter { candidateIDs.contains($0.memberID) }.count)
            if !assisting,candidates.allSatisfy({ run.failures[$0.memberID,default:0] >= work.retryLimit }) {
                run.phase = .human; run.humanReason = .allFailed; runs[id] = run; continue
            }
            if !assisting,(work.kind == .discussion || work.kind == .review),
               candidates.contains(where:{ run.failures[$0.memberID,default:0] >= work.retryLimit }) {
                run.phase = .human; run.humanReason = .exhaustedParticipant; runs[id] = run; continue
            }
            var vacancies = Set<UUID>()
            if !assisting,work.kind == .execution || work.kind == .audit {
                // Keep outstanding deliveries required until a replacement actually claims them.
                vacancies = Set(run.executors).subtracting(active).subtracting(finished)
                capacity = max(0,limit - (run.executors.count - vacancies.count))
            }
            for assignment in candidates where capacity > 0 && !finished.contains(assignment.memberID) && !occupied.contains(assignment.memberID) {
                if let member, assignment.memberID != member { continue }
                guard let state = availability[assignment.memberID],let process = state.processIdentity,
                      assisting || work.kind == .discussion || work.kind == .review || run.failures[assignment.memberID,default:0] < work.retryLimit else { continue }
                if ownerConfirmed {
                    guard member == assignment.memberID, state.connected, state.contractAcknowledged,
                          !state.paused, !state.cooldown.active(at:now), state.remoteOrderingGap != true,
                          state.input == .unknown || state.input == .idle else { continue }
                } else if graph.members.first(where:{ $0.id == assignment.memberID })?.binding?.hostID != nil
                            || !state.canReceive(at:now) { continue }
                let instructions=TaskInstructions(work:work,workspaceGoal:graph.goal,assignment:assignment)
                var ticket = Ticket(workID:id,memberID:assignment.memberID,round:run.round,processIdentity:process,instructions:instructions)
                if ownerConfirmed { ticket.ownerConfirmed = true }
                run.tickets.append(ticket); claimed.append(ticket); occupied.insert(assignment.memberID); capacity -= 1
                run.dispatched=(run.dispatched ?? [])+[ticket]
                if !assisting {
                    if let index = run.executors.firstIndex(of:assignment.memberID) ??
                        run.executors.firstIndex(where:vacancies.contains) {
                        let previous = run.executors[index]
                        if vacancies.remove(previous) != nil, previous != assignment.memberID {
                            run.results.removeAll { $0.memberID == previous && $0.verdict == .blocked }
                        }
                        run.executors[index] = assignment.memberID
                    } else {
                        run.executors.append(assignment.memberID)
                    }
                }
            }
            if !run.tickets.isEmpty { run.phase = assisting ? .adjudication : .running }
            runs[id] = run
        }
        return claimed
    }
    public mutating func release(_ ticket:Ticket) { runs[ticket.workID]?.removeTickets { $0 == ticket } }
    /// A replaced remote CLI instance cannot keep tickets issued to its predecessor.
    mutating func invalidateTickets(for member:UUID) {
        for id in Array(runs.keys) { runs[id]?.removeTickets { $0.memberID == member } }
    }
    public mutating func invite(_ workID:UUID) throws {
        guard graph.work(workID)?.kind == .review,runs[workID]?.phase != .passed,
              runs[workID]?.humanReason != .blocker else { throw CollaborationError.invalidGraph }
        runs[workID]?.manualIntervention = true
        if runs[workID]?.phase == .human { runs[workID]?.phase = .adjudication; runs[workID]?.humanReason = nil }
    }
    public mutating func humanDecision(_ workID:UUID,pass:Bool,reason:String,target:UUID? = nil,sharedRepairID:UUID? = nil) throws {
        guard var run = runs[workID],!reason.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,reason.utf8.count <= 4096 else { throw CollaborationError.invalidMessage }
        // The durable board layer records the human's reason before this call.
        if pass {
            for target in run.repairs {
                if var repaired = runs[target] { for id in repaired.executors { repaired.failures[id] = 0 }; runs[target] = repaired }
            }
            run.repairs = []; run.phase = .passed; run.humanReason = nil; run.tickets = []; runs[workID] = run
        }
        else if let target {
            guard graph.work(target) != nil else { throw CollaborationError.invalidGraph }
            try returnForRepair(from:workID,targets:[target])
            runs[target]?.sharedRepairID = sharedRepairID
        }
        else { run.phase = .human; run.humanReason = .missingTarget; runs[workID] = run }
    }
    /// Reconfiguration invalidates the edited work and its real downstream
    /// results. Moving/renaming a card alone does not discard execution state.
    public mutating func updateGraph(_ next:CollaborationGraph) throws {
        try next.validate(); guard next.id == graph.id else { throw CollaborationError.invalidGraph }
        var affected = Set<UUID>()
        for work in next.works {
            guard var old = graph.work(work.id) else { runs[work.id] = Run(); continue }
            var candidate = work; old.position = .init(); candidate.position = .init(); old.name = ""; candidate.name = ""
            // Role text/version edits are future dispatch configuration. The
            // live ticket keeps its original instruction snapshot; policies,
            // duties, participants and work inputs still invalidate results.
            for i in old.assignments.indices { old.assignments[i].role = .discussion; old.assignments[i].prompt=""; old.assignments[i].templateVersion=1; old.assignments[i].templateID=nil; old.assignments[i].templateName=nil }
            for i in candidate.assignments.indices { candidate.assignments[i].role = .discussion; candidate.assignments[i].prompt=""; candidate.assignments[i].templateVersion=1; candidate.assignments[i].templateID=nil; candidate.assignments[i].templateName=nil }
            if old != candidate || graph.upstream(work.id) != next.upstream(work.id) { affected.insert(work.id) }
            for assignment in work.assignments {
                let prior = graph.members.first { $0.id == assignment.memberID }?.binding
                let current = next.members.first { $0.id == assignment.memberID }?.binding
                // Starting a planned standby for the first time does not replace
                // an existing terminal or invalidate the current handoff.
                if prior != nil && prior != current { affected.insert(work.id) }
            }
        }
        for id in Array(affected) { affected.formUnion(next.downstream(id)); affected.formUnion(graph.downstream(id)) }
        runs = runs.filter { next.work($0.key) != nil }
        for id in affected where runs[id] != nil { runs[id]?.nextRound() }
        graph = next
    }
}
