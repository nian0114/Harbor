import Foundation
import CoreGraphics

/// Design metadata shared by the native canvas and the execution engine.
/// Positions never imply dependencies. Secrets and terminal output are absent.
public struct CollaborationGraph: Codable, Equatable {
    public enum Scenario: String, Codable, CaseIterable { case discussion, parallel, development, custom }
    public enum WorkKind: String, Codable, CaseIterable { case execution, discussion, review, audit }
    public enum Policy: String, Codable, CaseIterable { case majority, unanimous, human }
    public enum Duty: String, Codable { case participant, onDemand }
    public enum Intervention: String, Codable, CaseIterable { case disagreementOrBlocked,disagreement,manual }
    public enum Tool: String, Codable, CaseIterable {
        case claude, codex, kiro, agy, gemini, codebuddy, qoderCN = "qoder-cn", qoder, opencode, mimocode, custom

        public var commands:[String] { adapter.commands }
        var processNames:[String] { commands+adapter.aliases }
        public struct Capabilities {
            public let modelFlag:Bool, connectionProbe:Bool
            public var automaticInput:Bool { false }
        }
        public func capabilities(remote:Bool) -> Capabilities {
            let preset=adapter
            return .init(modelFlag:preset.modelFlag,connectionProbe:preset.probe && !remote)
        }
        public var acceptsModelFlag:Bool { capabilities(remote:false).modelFlag }
    }
    public enum Role: String, Codable, CaseIterable {
        case requirements, prd, leader, planning, frontend, backend, engine, integration, testing, adjudication, audit, discussion
    }
    public struct Point: Codable, Equatable {
        public var x:Double,y:Double
        public init(x:Double = 0,y:Double = 0) { self.x=x; self.y=y }
    }
    public struct Binding: Codable, Equatable, Hashable {
        public var tabID:UUID,paneID:UUID
        public var hostID:String?
        public init(tabID:UUID,paneID:UUID,hostID:String? = nil) { self.tabID=tabID; self.paneID=paneID; self.hostID=hostID }
    }
    public struct Member: Codable, Equatable {
        public var id:UUID,name:String,tool:Tool,binding:Binding?
        public var launch: AgentLaunchConfiguration
        public var capabilities:Tool.Capabilities { tool.capabilities(remote:binding?.hostID != nil) }
        public mutating func selectTool(_ next:Tool) {
            guard tool != next else { return }
            tool=next
            // Never carry provider-specific environment or executable flags into another CLI.
            let previous=launch
            launch = .init()
            launch.directory=previous.directory
            launch.hostID=previous.hostID
        }
        public init(id:UUID = UUID(),name:String,tool:Tool = .codex,binding:Binding? = nil,launch:AgentLaunchConfiguration = .init()) {
            self.id=id; self.name=name; self.tool=tool; self.binding=binding; self.launch=launch
        }
    }
    public struct Assignment: Codable, Equatable {
        public var memberID:UUID,duty:Duty,role:Role,prompt:String,templateVersion:Int
        public var templateID:UUID?,templateName:String?
        public init(memberID:UUID,duty:Duty = .participant,role:Role = .discussion,prompt:String = "",templateVersion:Int = 1,templateID:UUID? = nil,templateName:String? = nil) {
            self.memberID=memberID; self.duty=duty; self.role=role; self.prompt=prompt; self.templateVersion=templateVersion
            self.templateID=templateID; self.templateName=templateName
        }
    }
    public struct Work: Codable, Equatable {
        public var id:UUID,name:String,kind:WorkKind,position:Point
        public var goal = "",deliverable = "",acceptance = ""
        public var assignments:[Assignment] = []
        public var concurrency = 1,roundLimit = 3,retryLimit = 3
        public var policy:Policy = .unanimous
        public var intervention:Intervention?
        public var leaderID:UUID?,reworkTarget:UUID?
        public init(id:UUID = UUID(),name:String,kind:WorkKind = .execution,position:Point = .init()) {
            self.id=id; self.name=name; self.kind=kind; self.position=position
        }
        // Keep the symbol at the existing (160,112) offset in saved diagrams.
        package var designOffset:Point { kind == .discussion ? .init(x:8,y:-2) : .init() }
        public var designWidth:Double { kind == .discussion ? 304 : 196 }
        public var designHeight:Double { kind == .discussion ? 382 : kind == .review ? 156 : 124 }
    }
    public struct Edge: Codable, Equatable, Hashable {
        public var from:UUID,to:UUID
        public init(from:UUID,to:UUID) { self.from=from; self.to=to }
    }
    public var schema = 1
    public var id:UUID,scenario:Scenario,goal = ""
    public var members:[Member] = [],works:[Work] = [],edges:[Edge] = []
    public init(id:UUID = UUID(),scenario:Scenario = .custom) { self.id=id; self.scenario=scenario }
    public func work(_ id:UUID) -> Work? { works.first { $0.id == id } }
    public func upstream(_ id:UUID) -> Set<UUID> { Set(edges.filter { $0.to == id }.map(\.from)) }
    public func downstream(_ id:UUID) -> Set<UUID> {
        var found = Set<UUID>(),pending = [id]
        while let next = pending.popLast() {
            for edge in edges where edge.from == next && found.insert(edge.to).inserted { pending.append(edge.to) }
        }
        return found
    }
    public func topologicalOrder() throws -> [UUID] {
        guard Set(works.map(\.id)).count == works.count else { throw CollaborationError.invalidGraph }
        var remaining = Dictionary(uniqueKeysWithValues:works.map { ($0.id,upstream($0.id).count) })
        var queue = works.filter { remaining[$0.id] == 0 }.map(\.id),result:[UUID] = []
        while !queue.isEmpty {
            let next = queue.removeFirst(); result.append(next)
            for edge in edges where edge.from == next {
                guard let count = remaining[edge.to] else { throw CollaborationError.invalidGraph }
                remaining[edge.to] = count-1
                if count == 1 { queue.append(edge.to) }
            }
        }
        guard result.count == works.count else { throw CollaborationError.cycle }
        return result
    }
    public func validate() throws {
        func text(_ s:String,_ limit:Int) -> Bool { s.utf8.count <= limit && !s.contains("\u{0}") }
        let workIDs = Set(works.map(\.id)),memberIDs = Set(members.map(\.id))
        guard schema == 1,works.count <= 64,members.count <= 256,edges.count <= 1024,
              workIDs.count == works.count,memberIDs.count == members.count,text(goal,32768),
              Set(edges).count == edges.count,
              edges.allSatisfy({ $0.from != $0.to && workIDs.contains($0.from) && workIDs.contains($0.to) }) else { throw CollaborationError.invalidGraph }
        var bindings = Set<UUID>()
        for member in members {
            guard !member.name.isEmpty,text(member.name,512) else { throw CollaborationError.invalidGraph }
            if let binding = member.binding {
                guard bindings.insert(binding.paneID).inserted else { throw CollaborationError.duplicateBinding }
                if let hostID = binding.hostID { guard text(hostID,256) else { throw CollaborationError.invalidGraph } }
            }
            try member.launch.validate()
        }
        for work in works {
            guard !work.name.isEmpty,text(work.name,512),text(work.goal,32768),text(work.deliverable,32768),text(work.acceptance,32768),
                  work.position.x.isFinite,work.position.y.isFinite,abs(work.position.x) <= 1_000_000,abs(work.position.y) <= 1_000_000,
                  (1...256).contains(work.concurrency),(1...100).contains(work.roundLimit),(1...100).contains(work.retryLimit),
                  Set(work.assignments.map(\.memberID)).count == work.assignments.count,
                  work.assignments.allSatisfy({ memberIDs.contains($0.memberID) && text($0.prompt,65536) && $0.templateVersion > 0 && ($0.templateName.map({ text($0,512) }) ?? true) }),
                  work.kind == .review || work.assignments.allSatisfy({ $0.duty == .participant }),
                  work.leaderID.map({ leader in work.assignments.contains { $0.memberID == leader && $0.duty == .participant } }) ?? true,
                  work.reworkTarget.map({ workIDs.contains($0) }) ?? true else { throw CollaborationError.invalidGraph }
        }
        _ = try topologicalOrder()
    }
    /// All public mutations are atomic, including failed cycle checks.
    public mutating func transaction(_ body:(inout Self)throws->Void) throws {
        var draft = self; try body(&draft); try draft.validate(); self = draft
    }
    public mutating func connect(_ edge:Edge) throws {
        try transaction { if !$0.edges.contains(edge) { $0.edges.append(edge) } }
    }
    public mutating func reconnect(_ edge:Edge,to replacement:Edge) throws {
        guard edge != replacement else { return }
        try transaction { graph in
            guard let index=graph.edges.firstIndex(of:edge),!graph.edges.contains(replacement) else { throw CollaborationError.invalidGraph }
            graph.edges[index]=replacement
        }
    }
    public mutating func reconnectRework(_ edge:Edge,to replacement:Edge) throws {
        guard edge != replacement else { return }
        try transaction { graph in
            guard let source=graph.works.firstIndex(where:{ $0.id == edge.from }),graph.works[source].reworkTarget == edge.to,
                  let destination=graph.works.firstIndex(where:{ $0.id == replacement.from }),
                  source == destination || graph.works[destination].reworkTarget == nil else { throw CollaborationError.invalidGraph }
            graph.works[source].reworkTarget=nil; graph.works[destination].reworkTarget=replacement.to
        }
    }
    public mutating func removeWork(_ id:UUID) throws {
        try transaction { graph in
            graph.works.removeAll { $0.id == id }; graph.edges.removeAll { $0.from == id || $0.to == id }
            for i in graph.works.indices where graph.works[i].reworkTarget == id { graph.works[i].reworkTarget = nil }
        }
    }
    public mutating func removeMember(_ id:UUID) throws {
        try transaction { graph in
            graph.members.removeAll { $0.id == id }
            for i in graph.works.indices {
                graph.works[i].assignments.removeAll { $0.memberID == id }
                if graph.works[i].leaderID == id { graph.works[i].leaderID = nil }
            }
        }
    }
    public mutating func assign(_ member:UUID,to target:UUID,duty:Duty = .participant,from source:UUID? = nil,copy:Bool = false) throws {
        try transaction { graph in
            guard let index = graph.works.firstIndex(where:{ $0.id == target }),graph.members.contains(where:{ $0.id == member }) else { throw CollaborationError.invalidGraph }
            let existing = source.flatMap { graph.work($0)?.assignments.first { $0.memberID == member } }
            if source != nil,existing == nil { throw CollaborationError.invalidGraph }
            if let source,source != target,!copy,let old = graph.works.firstIndex(where:{ $0.id == source }) {
                graph.works[old].assignments.removeAll { $0.memberID == member }
                if graph.works[old].leaderID == member { graph.works[old].leaderID = nil }
            }
            var assignment = existing ?? Assignment(memberID:member); assignment.duty = duty
            if let current = graph.works[index].assignments.firstIndex(where:{ $0.memberID == member }) {
                // Moving between review duties never creates a second identity.
                graph.works[index].assignments[current].duty = duty
            } else { graph.works[index].assignments.append(assignment) }
            if duty == .onDemand,graph.works[index].leaderID == member { graph.works[index].leaderID = nil }
        }
    }
    public mutating func unassign(_ member:UUID,from work:UUID) throws {
        try transaction { graph in
            guard let i = graph.works.firstIndex(where:{ $0.id == work }) else { throw CollaborationError.invalidGraph }
            graph.works[i].assignments.removeAll { $0.memberID == member }
            if graph.works[i].leaderID == member { graph.works[i].leaderID = nil }
        }
    }
    /// Move an existing work onto a pass edge. Its previous neighbors are
    /// reconnected; rework references and assignment/prompt metadata survive.
    public mutating func insert(_ workID:UUID,on edge:Edge,at position:Point) throws {
        try transaction { graph in
            guard graph.edges.contains(edge),edge.from != workID,edge.to != workID,
                  let index = graph.works.firstIndex(where:{ $0.id == workID }) else { throw CollaborationError.invalidGraph }
            let before = graph.edges.filter { $0.to == workID }.map(\.from)
            let after = graph.edges.filter { $0.from == workID }.map(\.to)
            graph.edges.removeAll { $0 == edge || $0.from == workID || $0.to == workID }
            for a in before { for b in after where a != b {
                let bridge = Edge(from:a,to:b); if !graph.edges.contains(bridge) { graph.edges.append(bridge) }
            } }
            for new in [Edge(from:edge.from,to:workID),Edge(from:workID,to:edge.to)] where !graph.edges.contains(new) { graph.edges.append(new) }
            graph.works[index].position = position
        }
    }
    public mutating func arrange() throws {
        let order = try topologicalOrder()
        try transaction { graph in
            var levels:[UUID:Int] = [:], widths:[Int:Double] = [:]
            for id in order {
                let level = (graph.upstream(id).compactMap { levels[$0] }.max() ?? -1) + 1
                levels[id] = level
                if let work = graph.work(id) {
                    widths[level] = max(widths[level,default:0],work.designWidth + (work.kind == .discussion ? 92 : 70))
                }
            }
            var left = 0.0
            for level in widths.keys.sorted() {
                let width = widths[level]!
                var y = 0.0
                for id in order where levels[id] == level {
                    guard let i = graph.works.firstIndex(where:{ $0.id == id }) else { continue }
                    let work = graph.works[i]
                    let x = left + (width-work.designWidth)/2
                    graph.works[i].position = .init(x:x-work.designOffset.x,y:y-work.designOffset.y)
                    y += work.designHeight + (work.kind == .discussion ? 48 : 28)
                }
                left += width
            }
        }
    }
}

extension CollaborationReturns {
    /// Adapt the bottom-exit router to side ports. Keep each real endpoint in
    /// the group so drawing, hit testing and reconnect handles share a path.
    package static func sidePortLayout(_ nodes:[Node]) -> [Group] {
        var ports:[UUID:CGPoint] = [:]
        let exits = nodes.map { node -> Node in
            guard node.target != nil else { return node }
            let p=node.outgoing
            ports[node.id]=p
            let gap=nodes.filter { $0.id != node.id && $0.rect.minX >= p.x &&
                $0.rect.maxY >= p.y && $0.rect.minY <= node.rect.maxY+20 }
                .map { $0.rect.minX-p.x }.min() ?? 100
            let exit=CGPoint(x:p.x+min(24,gap/2),y:p.y)
            return Node(id:node.id,rect:node.rect,outgoing:exit,incoming:node.incoming,target:node.target)
        }
        return layout(exits).map { group in
            var branches=group.branches
            for (source,path) in group.branches {
                if let port=ports[source] { branches[source]=CollaborationRouter.compact([port]+path) }
            }
            return Group(target:group.target,branches:branches,inlet:group.inlet,trunk:group.trunk,lane:group.lane)
        }
    }
}

public enum CollaborationError: Error { case invalidGraph,cycle,duplicateBinding,invalidConfiguration,modelConflict,invalidMessage,unauthorized,staleRound,storage }

/// Undo is for design changes only. It never rewinds a PTY, a message, or a
/// running execution. Scene editors keep independent history and identity.
public final class CollaborationEditor {
    public private(set) var graph:CollaborationGraph
    private var undoStack:[CollaborationGraph] = [],redoStack:[CollaborationGraph] = []
    public var canUndo:Bool { !undoStack.isEmpty }
    public var canRedo:Bool { !redoStack.isEmpty }
    public init(_ graph:CollaborationGraph) throws { try graph.validate(); self.graph = graph }
    public func edit(_ body:(inout CollaborationGraph)throws->Void) throws {
        var next = graph; try next.transaction(body)
        guard next != graph else { return }
        undoStack.append(graph); if undoStack.count > 100 { undoStack.removeFirst() }
        graph = next; redoStack = []
    }
    public func undo() { guard let prior = undoStack.popLast() else { return }; redoStack.append(graph); graph = prior }
    public func redo() { guard let next = redoStack.popLast() else { return }; undoStack.append(graph); graph = next }
}

/// Values marked sensitive have only a Vault reference in design metadata.
public struct AgentLaunchConfiguration: Codable, Equatable {
    public struct Variable: Codable, Equatable {
        public var key:String,value:String?,secretID:String?,removed:Bool,enabled:Bool
        public init(key:String,value:String? = nil,secretID:String? = nil,removed:Bool = false,enabled:Bool = true) {
            self.key=key; self.value=value; self.secretID=secretID; self.removed=removed; self.enabled=enabled
        }
    }
    public var profileID:UUID?,hostID:String?,directory = "",modelID = "",effort = ""
    public var variables:[Variable] = []
    public var customArguments:[String] = []
    public var estimatedCooldownSeconds:Double?
    public init() {}
    public func validate() throws {
        let regex = #"^[A-Za-z_][A-Za-z0-9_]*$"#
        guard directory.utf8.count <= 4096,!directory.contains("\u{0}"),modelID.utf8.count <= 512,!modelID.contains("\u{0}"),effort.utf8.count <= 128,
              variables.count <= 128,Set(variables.map(\.key)).count == variables.count,customArguments.count <= 64,
              customArguments.allSatisfy({ $0.utf8.count <= 4096 && !$0.contains("\u{0}") }),
              estimatedCooldownSeconds.map({ $0.isFinite && (1...31_536_000).contains($0) }) ?? true else { throw CollaborationError.invalidConfiguration }
        for variable in variables {
            let secretKey = variable.key.range(of:#"(?i)(?:^|_)(?:TOKEN|PASSWORD|SECRET|API_KEY|AUTH_KEY|CREDENTIALS?)(?:_|$)"#,options:.regularExpression) != nil
            guard variable.key.utf8.count <= 256,variable.key.range(of:regex,options:.regularExpression) != nil,
                  !(variable.value != nil && variable.secretID != nil),
                  !secretKey || variable.value == nil,
                  !variable.removed || (variable.value == nil && variable.secretID == nil),
                  variable.value.map({ $0.utf8.count <= 65536 && !$0.contains("\u{0}") }) ?? true,
                  variable.secretID.map({ !$0.isEmpty && $0.utf8.count <= 256 }) ?? true else { throw CollaborationError.invalidConfiguration }
        }
        if !modelID.isEmpty,variables.contains(where:{ $0.enabled && !$0.removed && $0.key.uppercased().contains("MODEL") }) { throw CollaborationError.modelConflict }
    }
    public func environment(inherited:[String:String],profile:[Variable] = [],secret:(String)throws->String) throws -> [String:String] {
        try validate()
        var profileConfiguration = self; profileConfiguration.variables = profile
        // Validate profiles by the same schema before resolving any secrets.
        // A member may explicitly remove a profile's model variable below.
        profileConfiguration.modelID = ""; try profileConfiguration.validate()
        // Select the final source for every key before touching the Vault.
        // A removed/overridden profile credential is not needed for launch.
        var effective = Dictionary(uniqueKeysWithValues:inherited.map { ($0.key,Variable(key:$0.key,value:$0.value)) })
        for variable in profile+variables where variable.enabled {
            guard variable.key.range(of:#"^[A-Za-z_][A-Za-z0-9_]*$"#,options:.regularExpression) != nil else { throw CollaborationError.invalidConfiguration }
            if variable.removed { effective.removeValue(forKey:variable.key) }
            else if variable.secretID != nil || variable.value != nil { effective[variable.key] = variable }
        }
        if !modelID.isEmpty,effective.keys.contains(where:{ $0.uppercased().contains("MODEL") }) { throw CollaborationError.modelConflict }
        var result:[String:String]=[:]
        for key in effective.keys.sorted() {
            guard let variable=effective[key] else { continue }
            if let id=variable.secretID { result[key]=try secret(id) }
            else if let value=variable.value { result[key]=value }
        }
        return result
    }
}

extension CollaborationGraph {
    /// Preset members are unbound plans, never simulated running processes.
    /// The host supplies localized role labels and editable template bodies.
    public static func preset(_ scenario:Scenario,id:UUID = UUID(),label:(Role)->String = { $0.rawValue },prompt:(Role)->String = { _ in "" },goal:(Role)->String = { _ in "" }) throws -> Self {
        var graph = Self(id:id,scenario:scenario)
        func person(_ role:Role,_ suffix:String = "",_ tool:Tool = .codex) -> UUID {
            let member = Member(name:label(role)+suffix,tool:tool); graph.members.append(member); return member.id
        }
        func task(_ role:Role,_ kind:WorkKind = .execution,_ people:[UUID],_ suffix:String = "") -> UUID {
            var work = Work(name:label(role)+suffix,kind:kind)
            work.goal=goal(role)
            work.assignments = people.map { Assignment(memberID:$0,role:role,prompt:prompt(role)) }
            graph.works.append(work); return work.id
        }
        func link(_ from:UUID,_ to:UUID) { graph.edges.append(.init(from:from,to:to)) }
        switch scenario {
        case .custom: break
        case .discussion:
            let people = [person(.discussion," A",.claude),person(.discussion," B"),person(.discussion," C",.gemini)]
            _ = task(.discussion,.discussion,people); graph.works[0].policy = .majority
        case .parallel:
            let root = task(.requirements,.execution,[person(.requirements,"",.claude)])
            for role in [Role.frontend,.backend] { link(root,task(role,.execution,[person(role)])) }
        case .development:
            let root = task(.requirements,.execution,[person(.requirements,"",.claude)])
            let product = [person(.prd," A",.claude),person(.prd," B"),person(.prd," C",.gemini)]
            let prd = task(.prd,.discussion,product)
            graph.works[1].leaderID = product[0]
            let planning = task(.planning,.execution,[person(.planning,"",.claude)])
            link(root,prd); link(prd,planning)
            let standby = person(.backend," C",.claude)
            var branches:[UUID] = []
            for role in [Role.frontend,.backend] { for suffix in [" A"," B"] {
                let primary = person(role,suffix)
                let work = task(role,.execution,role == .backend ? [primary,standby] : [primary],suffix)
                link(planning,work); branches.append(work)
            } }
            let engine = task(.engine,.execution,[person(.engine)]); link(planning,engine); branches.append(engine)
            let review = task(.testing,.review,[person(.testing," A",.gemini),person(.testing," B")])
            let judge = person(.adjudication,"",.claude)
            graph.works[8].concurrency = 2
            graph.works[8].assignments.append(.init(memberID:judge,duty:.onDemand,role:.adjudication,prompt:prompt(.adjudication)))
            graph.works[8].reworkTarget = branches[2]
            for branch in branches { link(branch,review) }
            let audit = task(.audit,.audit,[person(.audit,"",.claude)]); link(review,audit)
            graph.works[9].reworkTarget = prd
        }
        try graph.arrange(); return graph
    }
}
