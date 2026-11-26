import Foundation

/// Only targets that the current connection routes can actually consume.
public enum NewTabTargets {
    public enum Kind: String { case ssh, rdp, vnc }
    public static func kind(of host: HostRec, hosts: [HostRec]) -> Kind? {
        if HostRoutes.isSSH(host) {
            return HostRoutes.validate([host.id], targetID: nil, hosts: hosts) == nil ? .ssh : nil
        }
        guard let kind = Kind(rawValue: host.proto), kind != .ssh,
              !host.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (0...65535).contains(host.port) else { return nil }
        if host.tunnel == "ssh" {
            guard !host.via.isEmpty,
                  HostRoutes.validate([host.via], targetID: host.id, hosts: hosts) == nil else { return nil }
        }
        return kind
    }
}
