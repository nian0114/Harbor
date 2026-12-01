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
        let leading = String(input.drop(while: { $0.isWhitespace }))
        let hasSSH = leading.hasPrefix("ssh ") || leading.hasPrefix("ssh\t")
        let query = (hasSSH ? String(leading.dropFirst(3)) : leading)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = visible ?? hosts
        // This is an optional command prefix, not a shell command line. Only
        // the validated target reaches ConnCtl; options/commands stay invalid.
        if hasSSH && (query.isEmpty || query.unicodeScalars.contains(where: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        })) { return nil }
        if query.isEmpty {
            guard let selectedID, shown.contains(where: { $0.id == selectedID }) else { return nil }
            return .saved(selectedID)
        }
        let lower = query.lowercased()
        if let host = hosts.first(where: { $0.label.lowercased() == lower }) {
            return .saved(host.id)
        }
        if let host = shown.first(where: { $0.label.lowercased().contains(lower) })
            ?? hosts.first(where: { $0.label.lowercased().contains(lower) }) {
            return .saved(host.id)
        }
        if let host = shown.first(where: { $0.match(query) }) {
            return .saved(host.id)
        }
        guard !query.unicodeScalars.contains(where: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }), query.filter({ $0 == "@" }).count <= 1 else { return nil }
        var user: UnsafeMutablePointer<CChar>?
        var host: UnsafeMutablePointer<CChar>?
        var port: Int32 = 0
        defer { free(user); free(host) }
        guard hb_ssh_parse_target(query, &user, &host, &port) == HB_OK,
              let host else { return nil }
        let address = String(cString: host)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_:%"))
        guard address.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        let hostPart = query.split(separator: "@", omittingEmptySubsequences: false).last.map(String.init) ?? query
        let explicitPort = hostPart.hasPrefix("[")
            ? hostPart.contains("]:") : hostPart.filter({ $0 == ":" }).count == 1
        guard !explicitPort || port > 0 else { return nil }
        return .quick(query)
    }
}
