import Foundation
import CHarbor

public struct DesktopQuickTarget: Equatable, CustomStringConvertible {
    public let proto: String
    public let address: String
    public let port: Int
    public let user: String
    public let password: String?
    public var description: String { "\(proto.uppercased()) \(address):\(port)" }
    public var host: HostRec {
        var record = HostRec(id:"")
        record.proto = proto
        record.address = address
        record.name = address
        record.port = port
        record.user = user
        record.auth = "password"
        return record
    }

    public init?(_ raw:String) {
        guard !raw.contains(where: { $0.isWhitespace }),
              let url = URLComponents(string:raw), let scheme = url.scheme?.lowercased(),
              ["rdp","vnc"].contains(scheme), url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/", let name = url.host, !name.isEmpty,
              !raw.dropLast(url.path.count).hasSuffix(":"), raw.filter({ $0 == "@" }).count <= 1,
              let parsed = SSHQuickTarget(name), parsed.user.isEmpty else { return nil }
        let port = url.port ?? (scheme == "rdp" ? 3389 : 5900)
        guard (1...65535).contains(port),
              [url.user,url.password].compactMap({ $0 }).allSatisfy({
                  $0.rangeOfCharacter(from:.controlCharacters) == nil
              }) else { return nil }
        self.proto = scheme
        self.address = parsed.address
        self.port = port
        self.user = url.user ?? ""
        self.password = url.password
    }
}

/// Resolve the quickbar before touching a session or a persistent host record.
/// Saved names take priority; a raw target stays temporary, like ConnCtl's path.
public enum HostConnectIntent: Equatable {
    case saved(String)
    case quick(String)
    case desktop(DesktopQuickTarget)

    public var temporaryHost: HostRec? {
        switch self {
        case .saved: return nil
        case .quick(let raw): return SSHQuickTarget(raw)?.host
        case .desktop(let target): return target.host
        }
    }

    public static func resolve(_ input: String, hosts: [HostRec],
                               visible: [HostRec]? = nil,
                               selectedID: String? = nil) -> HostConnectIntent? {
        let (query,hasSSH) = SSHQuickTarget.normalized(input)
        if !hasSSH, query.contains("://") { return DesktopQuickTarget(query).map(Self.desktop) }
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
