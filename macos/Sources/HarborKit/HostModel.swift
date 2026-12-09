import Foundation

/// 主机对象字段（与 linux hb-store.c / hb-host-form.c 一致）。
public struct HostRec {
    public var id: String
    public var name = ""
    public var proto = "ssh"
    public var address = ""
    public var port = 22
    public var user = ""
    public var domain = ""     // RDP 域
    public var tunnel = ""     // "ssh" = 经 SSH 隧道
    public var via = ""        // 隧道经由的 ssh host id
    public var group = ""
    public var tags: [String] = []
    public var color = ""
    public var os = ""
    public var osPretty = ""
    public var auth = "auto"
    public var keyId = ""
    public var credentialId = ""
    public var identityFile = ""
    public var certificateFile = ""
    public var jumps: [String] = []
    public var sessionMode = "ssh" // "persistent" explicitly permits the remote host component
    public var keepalive = -1     // -1=默认30 0=关
    public var snippetId = ""
    public var lastConnected: Int64 = 0
    public var remote = RemoteDesktopSettings()

    public init(id: String) { self.id = id }

    public var label: String { name.isEmpty ? address : name }

    /// 模糊匹配：query 的字符按序出现在 hay 中（大小写不敏感）。
    public static func fuzzy(_ q: String, _ hay: String) -> Bool {
        if q.isEmpty { return true }
        var it = hay.lowercased().makeIterator()
        for qc in q.lowercased() {
            var ok = false
            while let hc = it.next() {
                if hc == qc { ok = true; break }
            }
            if !ok { return false }
        }
        return true
    }
    /// 按 PRD 在主机字段上模糊匹配；首尾空白不参与查询。
    public func match(_ q: String) -> Bool {
        let query = q.trimmingCharacters(in: .whitespacesAndNewlines)
        return HostRec.fuzzy(query, name) || HostRec.fuzzy(query, address)
            || tags.contains { HostRec.fuzzy(query, $0) }
            || HostRec.fuzzy(query, group) || HostRec.fuzzy(query, user)
            || HostRec.fuzzy(query, proto)
    }
}
