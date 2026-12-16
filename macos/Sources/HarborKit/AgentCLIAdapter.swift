import Foundation

/// A preset describes capabilities, never a live process or permission to type.
public struct AgentCLIAdapter {
    public let commands:[String]
    let aliases:[String]
    let initialArguments:[String]
    let modelFlag:Bool
    let probe:Bool

    fileprivate init(_ command:String?=nil,fallback:[String]=[],aliases:[String]=[],arguments:[String]=[],
                     model:Bool=false,probe:Bool=false) {
        commands=command.map { [$0]+fallback } ?? []
        self.aliases=aliases
        initialArguments=arguments
        modelFlag=model
        self.probe=probe
    }
}

extension CollaborationGraph.Tool {
    public var adapter:AgentCLIAdapter {
        switch self {
        case .claude: return .init(rawValue,aliases:["claude.exe"],model:true,probe:true)
        case .codex: return .init(rawValue,aliases:["codex-aarch64-apple-darwin","codex-x86_64-apple-darwin"],
                                  model:true,probe:true)
        case .opencode: return .init(rawValue,aliases:["opencode.exe"],model:true)
        case .codebuddy: return .init(rawValue,model:true)
        case .gemini: return .init(rawValue,model:true,probe:true)
        case .kiro: return .init("kiro-cli",aliases:["kiro"],arguments:["chat"])
        case .agy: return .init("agy-cli",fallback:["agy"])
        case .qoder: return .init(rawValue,fallback:["qodercli"])
        case .qoderCN: return .init(rawValue,fallback:["qodercn","qoderclicn"])
        case .mimocode: return .init(rawValue,fallback:["mimo"],aliases:[".mimocode"])
        case .custom: return .init()
        }
    }
}
