import Foundation
import XCTest
@testable import HarborKit

final class AgentLaunchPlanTests:XCTestCase {
    func testAdapterLookupIsUnambiguousAndPreservesWireOperations() throws {
        var names=Set<String>(),operations=Set<String>()
        for tool in CollaborationGraph.Tool.allCases {
            for name in tool.processNames { XCTAssertTrue(names.insert(name.lowercased()).inserted,name) }
            XCTAssertEqual(tool.adapter.legacyBatchOperationAvailable,[.codex,.opencode,.codebuddy].contains(tool))
            if let operation=tool.adapter.batchOperation {
                XCTAssertTrue(operations.insert(operation.rawValue).inserted)
                XCTAssertEqual(operation.batchTool,tool)
                XCTAssertTrue(operation.requiresID)
                XCTAssertEqual(operation.rawValue,tool.rawValue+"Limit")
                XCTAssertEqual(tool.adapter.retryTiming,tool == .opencode)
            }
        }
        XCTAssertNil(BoardRPCRequest.Operation.state.batchTool)
        XCTAssertFalse(BoardRPCRequest.Operation.hello.requiresID)
        XCTAssertFalse(CollaborationGraph.Tool.custom.capabilities(remote:false).automaticInput)
    }
    func testRemoteToolsDoNotInheritLocalProbesOrInput() {
        for tool in CollaborationGraph.Tool.allCases {
            let local=tool.capabilities(remote:false),remote=tool.capabilities(remote:true)
            XCTAssertFalse(remote.automaticInput)
            XCTAssertFalse(remote.connectionProbe)
            XCTAssertFalse(local.automaticInput)
            XCTAssertEqual(local.connectionProbe,[.claude,.codex,.gemini].contains(tool))
            XCTAssertEqual(local.modelFlag,[.claude,.codex,.gemini,.opencode,.codebuddy].contains(tool))
        }
    }
    func testSwitchingToolsRetainsOnlyLocationAndBinding() {
        var config=config()
        config.hostID="remote"
        config.modelID="old"
        config.profileID=UUID()
        config.variables=[.init(key:"TOKEN",secretID:"test")]
        config.customArguments=["old-cli"]
        let binding=CollaborationGraph.Binding(tabID:UUID(),paneID:UUID(),hostID:"remote")
        var member=CollaborationGraph.Member(name:"test",tool:.custom,binding:binding,launch:config)
        member.selectTool(.custom)
        XCTAssertEqual(member.launch,config)
        member.selectTool(.opencode)
        var expected=AgentLaunchConfiguration()
        expected.hostID=config.hostID
        expected.directory=config.directory
        XCTAssertEqual(member.launch,expected)
        XCTAssertEqual(member.binding,binding)
    }
    func testRemoteCommandUsesRemotePathAndQuotesLiteralArguments() throws {
        var configuration=config()
        configuration.directory="/absent/local/directory"
        configuration.variables=[.init(key:"LOCAL_ONLY",value:"excluded")]
        XCTAssertEqual(try AgentLaunchPlan.remoteCommand(tool:.kiro,configuration:configuration),"'kiro-cli' 'chat'")
        let literal="space 'quote' $(printf expanded) ; $HOME"
        configuration.customArguments=["printf","%s",literal]
        let command=try AgentLaunchPlan.remoteCommand(tool:.custom,configuration:configuration)
        let process=Process(), output=Pipe()
        process.executableURL=URL(fileURLWithPath:"/bin/sh")
        process.arguments=["-c",command]
        process.standardOutput=output
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus,0)
        XCTAssertEqual(output.fileHandleForReading.readDataToEndOfFile(),Data(literal.utf8))
        configuration.customArguments=["one\ntwo"]
        XCTAssertThrowsError(try AgentLaunchPlan.remoteCommand(tool:.opencode,configuration:configuration))
    }
    func testPresetsRoundTripAndResolveIndependently() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let tools:[CollaborationGraph.Tool:String]=[
            .claude:"claude",.codex:"codex",.kiro:"kiro-cli",.agy:"agy-cli",.gemini:"gemini",
            .codebuddy:"codebuddy",.qoderCN:"qoder-cn",.qoder:"qoder",.opencode:"opencode",.mimocode:"mimocode"
        ]
        XCTAssertEqual(Set(tools.keys),Set(CollaborationGraph.Tool.allCases).subtracting([.custom]))
        for name in Array(tools.values)+["agy"] {
            try FileManager.default.createSymbolicLink(atPath:root.appendingPathComponent(name).path,withDestinationPath:"/usr/bin/true")
        }
        let env=["PATH":root.path]
        for (tool,name) in tools {
            let encoded=try JSONEncoder().encode(tool)
            XCTAssertEqual(try JSONDecoder().decode(CollaborationGraph.Tool.self,from:encoded),tool)
            let observation=try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:1,birth:1,name:name))
            XCTAssertEqual(observation.suggestedTool,tool)
            var configuration=config()
            configuration.customArguments=["one argument"]
            if tool.acceptsModelFlag { configuration.modelID="provider/model" }
            let plan=try AgentLaunchPlan.prepare(tool:tool,configuration:configuration,inherited:env,secret:{ _ in "" })
            var expected=[root.appendingPathComponent(name).path]
            if tool == .kiro { expected.append("chat") }
            if tool.acceptsModelFlag { expected += ["--model","provider/model"] }
            XCTAssertEqual(plan.arguments,expected+configuration.customArguments)
        }
        try FileManager.default.removeItem(at:root.appendingPathComponent("agy-cli"))
        let fallback=try AgentLaunchPlan.prepare(tool:.agy,configuration:config(),inherited:env,secret:{ _ in "" })
        XCTAssertEqual(fallback.arguments,[root.appendingPathComponent("agy").path])
        try FileManager.default.removeItem(at:root.appendingPathComponent("qoder-cn"))
        XCTAssertThrowsError(try AgentLaunchPlan.prepare(tool:.qoderCN,configuration:config(),inherited:env,secret:{ _ in "" }))
        try FileManager.default.removeItem(at:root.appendingPathComponent("qoder"))
        try FileManager.default.removeItem(at:root.appendingPathComponent("mimocode"))
        let aliases:[String:CollaborationGraph.Tool]=["mimo":.mimocode,"qodercn":.qoderCN,"qoderclicn":.qoderCN,"qodercli":.qoder]
        for (name,tool) in aliases {
            let file=root.appendingPathComponent(name)
            try FileManager.default.createSymbolicLink(atPath:file.path,withDestinationPath:"/usr/bin/true")
            let plan=try AgentLaunchPlan.prepare(tool:tool,configuration:config(),inherited:env,secret:{ _ in "" })
            XCTAssertEqual(plan.arguments,[file.path])
            XCTAssertEqual(AgentProcessObservation(sessionID:UUID(),pid:1,birth:1,name:name)?.suggestedTool,tool)
            try FileManager.default.removeItem(at:file)
        }
    }
    private func config() -> AgentLaunchConfiguration {
        var value=AgentLaunchConfiguration(); value.directory=NSTemporaryDirectory(); return value
    }
    func testCustomProgramKeepsLiteralArgumentsAndSecretEnvironmentOutOfMetadata() throws {
        var configuration=config(); configuration.customArguments=["/usr/bin/printf","%s","space 'quote' $(echo no); `echo no`\nline"]
        configuration.variables=[.init(key:"TOKEN",secretID:"credential-id"),.init(key:"REMOVE",removed:true),.init(key:"MEMBER",value:"override")]
        let plan=try AgentLaunchPlan.prepare(tool:.custom,configuration:configuration,inherited:["REMOVE":"inherited","MEMBER":"inherited"],profile:[.init(key:"MEMBER",value:"profile")]) { id in
            XCTAssertEqual(id,"credential-id"); return "private-token"
        }
        XCTAssertEqual(plan.arguments,configuration.customArguments)
        XCTAssertEqual(plan.environment,["TOKEN":"private-token","MEMBER":"override","TERM":"xterm-256color","COLORTERM":"truecolor","TERM_PROGRAM":"Harbor"])
        XCTAssertFalse(plan.debugDescription.contains("private-token"))
        XCTAssertFalse(String(decoding:try JSONEncoder().encode(configuration),as:UTF8.self).contains("private-token"))
    }
    func testToolLookupUsesMergedPathAndCustomModelIsOneArgument() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let file=root.appendingPathComponent("codex"); try Data("fixture".utf8).write(to:file)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:file.path)
        var configuration=config(); configuration.modelID="third party/model 'quoted'"; configuration.variables=[.init(key:"PATH",value:root.path)]
        let plan=try AgentLaunchPlan.prepare(tool:.codex,configuration:configuration,inherited:["PATH":"/nonexistent"],secret:{ _ in "" })
        XCTAssertEqual(plan.arguments,[file.path,"--model",configuration.modelID])
        configuration.customArguments=["--model=another"]
        XCTAssertThrowsError(try AgentLaunchPlan.prepare(tool:.codex,configuration:configuration,inherited:[:],secret:{ _ in "" }))
    }
    func testRemoteUnknownCapabilitiesMissingProfileAndInvalidDirectoryFailBeforeSecretResolution() throws {
        var configuration=config(); var resolved=false
        let secret:(String)throws->String={ _ in resolved=true; return "token" }
        configuration.hostID="remote"
        XCTAssertThrowsError(try AgentLaunchPlan.prepare(tool:.codex,configuration:configuration,inherited:[:],secret:secret)) { XCTAssertEqual($0 as? AgentLaunchError,.remoteRequiresSSH) }
        configuration.hostID=nil; configuration.effort="invented-cross-provider-level"
        XCTAssertThrowsError(try AgentLaunchPlan.prepare(tool:.codex,configuration:configuration,inherited:[:],secret:secret)) { XCTAssertEqual($0 as? AgentLaunchError,.unsupportedEffort) }
        configuration.effort=""; configuration.profileID=UUID()
        XCTAssertThrowsError(try AgentLaunchPlan.prepare(tool:.codex,configuration:configuration,inherited:[:],secret:secret)) { XCTAssertEqual($0 as? AgentLaunchError,.missingProfile) }
        configuration.profileID=nil; configuration.modelID="custom"
        XCTAssertThrowsError(try AgentLaunchPlan.prepare(tool:.agy,configuration:configuration,inherited:[:],secret:secret)) { XCTAssertEqual($0 as? AgentLaunchError,.unsupportedModel) }
        configuration.modelID=""; configuration.directory="/Harbor-test-missing-directory"
        XCTAssertThrowsError(try AgentLaunchPlan.prepare(tool:.codex,configuration:configuration,inherited:[:],secret:secret)) { XCTAssertEqual($0 as? AgentLaunchError,.directoryUnavailable) }
        XCTAssertFalse(resolved)
    }
    func testTerminalDefaultsAreMergedBeforeMemberOverridesAndRemovals() throws {
        var configuration=config(); configuration.customArguments=["/usr/bin/true"]
        var plan=try AgentLaunchPlan.prepare(tool:.custom,configuration:configuration,inherited:["TERM":"ambient"],secret:{ _ in "" })
        XCTAssertEqual(plan.environment["TERM"],"xterm-256color"); XCTAssertEqual(plan.environment["TERM_PROGRAM"],"Harbor")
        configuration.variables=[.init(key:"TERM",value:"member-term"),.init(key:"COLORTERM",removed:true)]
        plan=try AgentLaunchPlan.prepare(tool:.custom,configuration:configuration,inherited:["TERM":"ambient"],secret:{ _ in "" })
        XCTAssertEqual(plan.environment["TERM"],"member-term"); XCTAssertNil(plan.environment["COLORTERM"])
    }
}
