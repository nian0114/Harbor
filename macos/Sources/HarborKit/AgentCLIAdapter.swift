import Foundation

/// These raw values are part of the v1 local hook and SSH state protocols.
public enum AgentLifecycleEvent:String,Codable,CaseIterable {
    case start, working, toolActivity, permission, idle, notification, unknown, completed, rateLimit, ended

    /// Identity, ordering, idle expiration and per-turn deduplication belong to the source.
    func transition(from input:AgentAvailability.Input,ambiguous:Bool=false,
                    suppressToolActivity:Bool=false) -> AgentAvailability.Input {
        guard input != .ended else { return .ended }
        switch self {
        case .start,.notification: return input == .idle ? .unknown : input
        case .working: return .working
        case .toolActivity: return suppressToolActivity ? input : .working
        case .permission: return .permission
        case .idle: return !ambiguous && input == .unknown ? .idle : input
        case .completed: return input == .working ? .unknown : input
        case .unknown,.rateLimit: return .unknown
        case .ended: return .ended
        }
    }
}

/// A preset describes capabilities, never a live process or permission to type.
public struct AgentCLIAdapter {
    public let commands:[String]
    let aliases:[String]
    let initialArguments:[String]
    let modelFlag:Bool
    let probe:Bool
    let integration:CollaborationGraph.Tool.Integration
    let batchOperation:BoardRPCRequest.Operation?
    let retryTiming:Bool

    fileprivate init(_ command:String?=nil,fallback:[String]=[],aliases:[String]=[],arguments:[String]=[],
                     model:Bool=false,probe:Bool=false,hooks:Bool=false,
                     batch:BoardRPCRequest.Operation?=nil,retryTiming:Bool=false) {
        commands=command.map { [$0]+fallback } ?? []
        self.aliases=aliases
        initialArguments=arguments
        modelFlag=model
        self.probe=probe
        integration=hooks ? .claudeHooks : .manual
        batchOperation=batch
        self.retryTiming=retryTiming
    }
    public var supportsBatch:Bool { batchOperation != nil }
    public var observesLocalHooks:Bool { integration == .claudeHooks || batchOperation == .codebuddyLimit }
}

extension CollaborationGraph.Tool {
    public var adapter:AgentCLIAdapter {
        switch self {
        case .claude: return .init(rawValue,aliases:["claude.exe"],model:true,probe:true,hooks:true)
        case .codex: return .init(rawValue,aliases:["codex-aarch64-apple-darwin","codex-x86_64-apple-darwin"],
                                  model:true,probe:true,batch:.codexLimit)
        case .opencode: return .init(rawValue,model:true,batch:.opencodeLimit,retryTiming:true)
        case .codebuddy: return .init(rawValue,model:true,batch:.codebuddyLimit)
        case .gemini: return .init(rawValue,model:true,probe:true)
        case .kiro: return .init("kiro-cli",aliases:["kiro"],arguments:["chat"])
        case .agy: return .init("agy-cli",fallback:["agy"])
        case .qoder,.qoderCN,.mimocode: return .init(rawValue)
        case .custom: return .init()
        }
    }
}

extension BoardRPCRequest.Operation {
    var batchTool:CollaborationGraph.Tool? {
        CollaborationGraph.Tool.allCases.first { $0.adapter.batchOperation == self }
    }
    var requiresID:Bool { self == .read || self == .ack || self == .task || batchTool != nil }
}
