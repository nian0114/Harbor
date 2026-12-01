import Foundation
import CHarbor

/// Resolve the quickbar before touching a session or a persistent host record.
/// Saved names take priority; a raw target stays temporary, like ConnCtl's path.
public enum HostConnectIntent: Equatable {
    case saved(String)
    case quick(String)

    public static func resolve(_ input: String, hosts: [HostRec],
                               visible: [HostRec]? = nil,
                               selectedID: String? = nil) -> HostConnectIntent? {
        let (query,hasSSH) = SSHQuickTarget.normalized(input)
        let shown = visible ?? hosts
        // This is an optional command prefix, not a shell command line. Only
        // the validated target reaches ConnCtl; options/commands stay invalid.
        if hasSSH && SSHQuickTarget(input) == nil { return nil }
        if query.isEmpty {
            guard let selectedID, shown.contains(where: { $0.id == selectedID }) else { return nil }
            return .saved(selectedID)
        }
        let lower = query.lowercased()
        if let host = hosts.first(where: { $0.label.lowercased() == lower }) {
            return .saved(host.id)
        }
        let explicit = hasSSH || query.contains("@") || query.contains(":")
        if explicit { return SSHQuickTarget(query).map { _ in .quick(query) } }
        if let host = shown.first(where: { $0.label.lowercased().contains(lower) })
            ?? hosts.first(where: { $0.label.lowercased().contains(lower) }) {
            return .saved(host.id)
        }
        if let host = shown.first(where: { $0.match(query) }) {
            return .saved(host.id)
        }
        return SSHQuickTarget(query).map { _ in .quick(query) }
    }
}
