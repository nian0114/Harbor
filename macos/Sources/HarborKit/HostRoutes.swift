import Foundation

/// Shared editor rules for ordered SSH jumps and desktop tunnel dependencies.
public enum HostRoutes {
    public enum Issue: Equatable { case unavailable(String), cycle }

    public static func isSSH(_ host: HostRec) -> Bool {
        (host.proto.isEmpty || host.proto == "ssh")
            && !host.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (0...65535).contains(host.port)
    }
    public static func jumps(for host: HostRec) -> [String] {
        if !host.jumps.isEmpty { return host.jumps }
        return (host.proto.isEmpty || host.proto == "ssh") && !host.via.isEmpty ? [host.via] : []
    }
    public static func validate(_ jumps: [String], targetID: String?, hosts: [HostRec]) -> Issue? {
        let byID = Dictionary(hosts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if Set(jumps).count != jumps.count { return .cycle }
        var complete = Set<String>()
        func visit(_ id: String, path: Set<String>) -> Issue? {
            if id == targetID || path.contains(id) { return .cycle }
            if complete.contains(id) { return nil }
            guard let host = byID[id], isSSH(host) else { return .unavailable(id) }
            var next = path; next.insert(id)
            for dependency in self.jumps(for: host) {
                if let issue = visit(dependency, path: next) { return issue }
            }
            complete.insert(id)
            return nil
        }
        for id in jumps {
            if let issue = visit(id, path: []) { return issue }
        }
        return nil
    }
}
