import AppKit
import CHarbor
import HarborKit

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "claude-hook" {
    ClaudeHook.forward(path:CommandLine.arguments[2])
    exit(0)
}

if CommandLine.arguments.dropFirst().first == "agent-video" {
    exit(AgentVideo.run())
}

if CommandLine.arguments.dropFirst().first == "board" {
    exit(BoardCommand.run(arguments:Array(CommandLine.arguments.dropFirst(2)),environment:ProcessInfo.processInfo.environment))
}

// OpenSSH's askpass child must never initialize NSApplication or the Vault.
if CommandLine.arguments.dropFirst().first == "--agent-askpass" || ProcessInfo.processInfo.environment["HARBOR_AGENT_ASKPASS"] == "1" {
    let env = ProcessInfo.processInfo.environment
    guard let path = env["HARBOR_AGENT_BROKER"],let token = env["HARBOR_AGENT_TOKEN"],
          let value = AgentAskpassSocket.request(path:path,token:token,
            prompt:CommandLine.arguments.dropFirst(CommandLine.arguments.dropFirst().first == "--agent-askpass" ? 2 : 1).joined(separator:" ")) else { exit(1) }
    FileHandle.standardOutput.write(Data((value + "\n").utf8))
    exit(0)
}

// ---------- 侧栏分区（保留既有九区索引，macOS 会话追加稳定路由）----------
struct Section { let id: String; let icon: String; let title: String }
// 与 linux/src/hb-vault-page.c 同 msgid：同一概念同一翻译源。
var kSections: [Section] { [
    .init(id: "hosts",      icon: "grid",      title: L("主机")),
    .init(id: "keychain",   icon: "key",       title: L("密钥链")),
    .init(id: "fwd",        icon: "fwd",       title: L("端口转发")),
    .init(id: "snippets",   icon: "braces",    title: L("代码片段")),
    .init(id: "knownhosts", icon: "fingerprint",    title: L("已知主机")),
    .init(id: "logs",       icon: "clock",     title: L("日志")),
    .init(id: "shared",     icon: "broadcast", title: L("共享会话")),
    .init(id: "appearance", icon: "palette",   title: L("外观与终端")),
    .init(id: "account",    icon: "cloud",     title: L("账号与同步")),
    .init(id: "sessions",   icon: "terminal",  title: L("会话")),
] }

_ = PerformanceRun.processEnteredAt
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
