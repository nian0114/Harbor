import Foundation
import Darwin

/// Display metadata follows the selected protocol without copying prototype
/// placeholder addresses or persisting derived card subtitles in the vault.
public enum HostPresentation {
    public static func os(for proto: String, previousProtocol: String?, previousOS: String) -> String {
        if ["rdp", "vnc", "local"].contains(proto) { return proto }
        let wasSSH = previousProtocol == nil || previousProtocol == "" || previousProtocol == "ssh"
        return wasSSH && !previousOS.isEmpty ? previousOS : "generic"
    }

    public static func localShellName(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        // Same fallback order as core/src/pty.c's pick_shell for default Local.
        let inherited = environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 }
        let login = getpwuid(getuid()).flatMap { entry in
            entry.pointee.pw_shell.map { String(cString: $0) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        return URL(fileURLWithPath: inherited ?? login ?? "/bin/sh").lastPathComponent
    }

    public static func subtitle(_ host: HostRec, viaName: String? = nil, shellName: String? = nil) -> String {
        let base: String
        if host.proto == "local" {
            base = String(format: L("本机 shell · %@"), shellName ?? localShellName())
        } else if host.tunnel == "ssh" {
            if let viaName, !viaName.isEmpty {
                base = String(format: L("%@ · 经由 %@ 隧道"), host.proto, viaName)
            } else { base = host.proto + " · " + L("经由 SSH 隧道") }
        } else { base = host.user.isEmpty ? host.proto + " · " + L("连接时输入") : host.proto + ", " + host.user }
        return host.group.isEmpty ? base : base + " · " + host.group
    }
}
