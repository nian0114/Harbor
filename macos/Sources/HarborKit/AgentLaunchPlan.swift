import Foundation

public enum AgentLaunchError:Error,Equatable {
    case remoteRequiresSSH,missingProfile,missingExecutable,directoryUnavailable,unsupportedModel,unsupportedEffort,missingCredential,invalidArguments
}

/// Resolved only for an explicit launch, never encoded into graph/board/history.
public struct AgentLaunchPlan:CustomDebugStringConvertible {
    public let tool:CollaborationGraph.Tool
    public let arguments:[String],environment:[String:String],directory:String
    public var debugDescription:String { "AgentLaunchPlan(resolved, environment redacted)" }
    public static func terminalEnvironment(_ inherited:[String:String]) -> [String:String] {
        var result=inherited
        result["TERM"]="xterm-256color"; result["COLORTERM"]="truecolor"; result["TERM_PROGRAM"]="Harbor"
        return result
    }
    public static func prepare(tool:CollaborationGraph.Tool,configuration:AgentLaunchConfiguration,inherited:[String:String],
                               profile:[AgentLaunchConfiguration.Variable]? = nil,home:String = NSHomeDirectory(),
                               secret:(String)throws->String) throws -> Self {
        try configuration.validate()
        guard configuration.hostID == nil else { throw AgentLaunchError.remoteRequiresSSH }
        guard configuration.profileID == nil || profile != nil else { throw AgentLaunchError.missingProfile }
        var args=try launchArguments(tool,configuration)
        let directory=configuration.directory.isEmpty ? home : configuration.directory
        var flag:ObjCBool=false
        guard directory.hasPrefix("/"),FileManager.default.fileExists(atPath:directory,isDirectory:&flag),flag.boolValue,
              FileManager.default.isReadableFile(atPath:directory) else { throw AgentLaunchError.directoryUnavailable }
        let environment=try configuration.environment(inherited:terminalEnvironment(inherited),profile:profile ?? [],secret:secret)
        guard environment.allSatisfy({ !$0.key.isEmpty && !$0.key.contains("=") && !$0.key.contains("\u{0}") && !$0.value.contains("\u{0}") && $0.value.utf8.count <= 65536 }) else { throw AgentLaunchError.invalidArguments }
        let executable=args[0]
        let candidates:[String]
        if executable.hasPrefix("/") { candidates=[executable] }
        else if executable.contains("/") { candidates=[URL(fileURLWithPath:directory,isDirectory:true).appendingPathComponent(executable).path] }
        else {
            let directories=(environment["PATH"] ?? "/usr/bin:/bin").components(separatedBy:":").map { component in
                let base=component.hasPrefix("/") ? component : URL(fileURLWithPath:directory,isDirectory:true).appendingPathComponent(component).path
                return URL(fileURLWithPath:base,isDirectory:true)
            }
            candidates=([executable] + tool.commands.dropFirst()).flatMap { command in
                directories.map { $0.appendingPathComponent(command).path }
            }
        }
        guard let path=candidates.first(where:{ path in
            var directory:ObjCBool=false
            return FileManager.default.fileExists(atPath:path,isDirectory:&directory) && !directory.boolValue && FileManager.default.isExecutableFile(atPath:path)
        }) else { throw AgentLaunchError.missingExecutable }
        args[0]=path
        return .init(tool:tool,arguments:args,environment:environment,directory:directory)
    }

    public static func remoteCommand(tool:CollaborationGraph.Tool,configuration:AgentLaunchConfiguration) throws -> String {
        try configuration.validate()
        let args=try launchArguments(tool,configuration)
        guard !args[0].hasPrefix("-"), args.allSatisfy({ $0.rangeOfCharacter(from:.controlCharacters) == nil }) else {
            throw AgentLaunchError.invalidArguments
        }
        let command=args.map { "'" + $0.replacingOccurrences(of:"'",with:"'\\''") + "'" }.joined(separator:" ")
        if tool.commands.count > 1 {
            let fallback=tool.commands[1]
            let suffix=args.dropFirst().map { " '" + $0.replacingOccurrences(of:"'",with:"'\\''") + "'" }.joined()
            return "if command -v "+args[0]+" >/dev/null 2>&1; then "+command+"; else '"+fallback+"'"+suffix+"; fi"
        }
        return command
    }

    private static func launchArguments(_ tool:CollaborationGraph.Tool,_ configuration:AgentLaunchConfiguration) throws -> [String] {
        // Unknown CLI/model capabilities preserve their default. No invented
        // cross-provider effort levels or implicit API/approval flags.
        guard configuration.effort.isEmpty else { throw AgentLaunchError.unsupportedEffort }
        var args=Array(tool.commands.prefix(1))
        args += tool.adapter.initialArguments
        if !configuration.modelID.isEmpty {
            guard tool.acceptsModelFlag else { throw AgentLaunchError.unsupportedModel }
            args += ["--model",configuration.modelID]
        }
        args += configuration.customArguments
        guard !args.isEmpty,!args[0].isEmpty,args.count <= 256,args.allSatisfy({ !$0.contains("\u{0}") }) else { throw AgentLaunchError.invalidArguments }
        // Extra model switches would silently override the selected source.
        if tool != .custom,!configuration.modelID.isEmpty,configuration.customArguments.contains(where:{ $0 == "-m" || $0 == "--model" || $0.hasPrefix("--model=") || $0 == "-c" || $0 == "--config" || $0.hasPrefix("--config=") }) {
            throw CollaborationError.modelConflict
        }
        return args
    }
}
