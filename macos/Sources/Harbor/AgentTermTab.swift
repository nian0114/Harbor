import AppKit
import CHarbor
import HarborKit

extension Error {
    var agentLaunchMessage:String {
        let error:any Error=self
        switch error {
        case AgentLaunchError.missingExecutable:return L("未找到可执行工具，请检查安装及 PATH")
        case AgentLaunchError.directoryUnavailable:return L("工作目录不可用，请选择现有的绝对路径")
        case AgentLaunchError.remoteRequiresSSH:return L("远端成员需要通过原 SSH 会话启动")
        case AgentLaunchError.missingProfile:return L("连接配置不可用，请重新选择")
        case AgentLaunchError.unsupportedModel:return L("此工具的模型参数尚未适配，请沿用 CLI 当前配置")
        case AgentLaunchError.unsupportedEffort:return L("尚未确认此工具与模型支持的思考等级，请沿用默认")
        case AgentLaunchError.missingCredential:return L("凭据不可用，请在保险库中重新选择")
        case CollaborationError.modelConflict:return L("模型参数与环境变量或额外参数冲突，请选择一种来源")
        default:return L("无法启动成员，请检查参数与环境变量配置")
        }
    }
}

/// Explicitly created process. Saved configuration contains references only;
/// secrets resolve for each requested start and are never held by the tab.
final class AgentTermTab:TermTab {
    let channel:UUID,memberID:UUID
    private(set) var claudeHook:ClaudeHook?
    var hookExecutable = Bundle.main.executablePath
    private(set) var tool:CollaborationGraph.Tool,configuration:AgentLaunchConfiguration
    init(channel:UUID,member:CollaborationGraph.Member) {
        self.channel=channel; memberID=member.id; tool=member.tool; configuration=member.launch
        super.init(title:member.name,view:NSView()); setupLocalTerminal(); _=rename(member.name)
    }
    func configure(_ member:CollaborationGraph.Member) { guard member.id == memberID else { return }; tool=member.tool; configuration=member.launch }
    static var library:AgentLibraryStore { .init(directory:Vault.shared.dataDir.appendingPathComponent("agent-library")) }
    static var inheritedEnvironment:[String:String] {
        var inherited=ProcessInfo.processInfo.environment
        if let path=SSHAgentService.shared.terminalSocketPath { inherited["SSH_AUTH_SOCK"]=path }
        return inherited
    }
    static func credential(_ id:String) throws -> String {
        guard let object=Vault.shared.get(id) else { throw AgentLaunchError.missingCredential }
        defer { hb_obj_free(object) }
        guard hb_obj_type(object).str == "cred",!hb_obj_tombstone(object),let value=Vault.shared.secret(id,"password") else { throw AgentLaunchError.missingCredential }
        return value
    }
    static func plan(tool:CollaborationGraph.Tool,configuration:AgentLaunchConfiguration,library:AgentLibrary? = nil) throws -> AgentLaunchPlan {
        let profile:AgentConnectionProfile?
        if configuration.profileID != nil { profile=try (library ?? Self.library.read()).profile(configuration.profileID,tool:tool) } else { profile=nil }
        var configuration=configuration
        if configuration.estimatedCooldownSeconds == nil { configuration.estimatedCooldownSeconds=profile?.estimatedCooldownSeconds }
        return try AgentLaunchPlan.prepare(tool:tool,configuration:configuration,inherited:inheritedEnvironment,profile:profile?.variables,secret:credential)
    }
    func startPrepared(_ plan:AgentLaunchPlan,reuse:OpaquePointer? = nil) {
        guard session?.alive != true,let term else { if let reuse { hb_vt_free(reuse) }; return }
        resetExit(); statusDot=Theme.dotOk
        let grid=term.sessionGrid(),scrollback=Int32(Vault.shared.setting("scrollback") ?? "10000") ?? 10000
        var program = plan
        claudeHook = nil
        if tool.capabilities(remote:false).integration == .claudeHooks, let executable = hookExecutable,
           let hook = try? ClaudeHook(), let configured = try? hook.configure(plan,executable:executable) {
            claudeHook = hook
            program = configured
        }
        let next=Session(program:program,rows:Int32(grid.rows),cols:Int32(grid.cols),scrollback:scrollback,reuse:reuse)
        guard next.sess != nil else { statusDot=Theme.dotErr; showExit(code:127,reason:L("无法启动成员，请检查参数与环境变量配置")); return }
        installLocalSession(next)
    }
    override func start(reuse:OpaquePointer? = nil) {
        guard session?.alive != true else { if let reuse { hb_vt_free(reuse) }; return }
        do { startPrepared(try Self.plan(tool:tool,configuration:configuration),reuse:reuse) }
        catch { if let reuse { hb_vt_free(reuse) }; resetExit(); statusDot=Theme.dotErr; showExit(code:127,reason:error.agentLaunchMessage) }
    }
    override func restart() {
        guard session?.alive != true else { return }
        let vt=session?.stealVt(); session?.free_(); start(reuse:vt)
    }
    override var wakeReconnectable:Bool { false }
    override var requiresExplicitRestoredStart:Bool { true }
    override func kill() { claudeHook = nil; super.kill() }
}
