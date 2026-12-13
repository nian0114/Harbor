import Foundation
import CHarbor

/// FR-08 Snippet `{{var}}` 解析/渲染 —— 薄封装 core hb_snippet_*，
/// 供 UI 与单测共用（core 是唯一实现，保证与 Linux 逐字节一致）。
public enum SnipKit {
    /// (name, default?)，按出现顺序去重（与 core 一致）。
    public static func vars(of body: String) -> [(name: String, def: String?)] {
        var names: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
        var defs: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
        let n = body.withCString { hb_snippet_vars($0, &names, &defs) }
        var out: [(String, String?)] = []
        for i in 0..<n {
            out.append((names?[i].map { String(cString: $0) } ?? "",
                        defs?[i].map { String(cString: $0) }))
        }
        if let names { hb_strfreev(names, n) }
        if let defs { hb_strfreev(defs, n) }
        return out
    }
    /// values 里缺省/空串 → 该变量传 NULL，core 回退默认值。
    public static func render(_ body: String,
                              values: [String: String]) -> String {
        let vs = vars(of: body)
        if vs.isEmpty { return body }
        var names: [UnsafePointer<CChar>?] = vs.map {
            UnsafePointer(strdup($0.name))
        }
        var vals: [UnsafePointer<CChar>?] = vs.map { v in
            let s = values[v.name] ?? ""
            return s.isEmpty ? nil : UnsafePointer(strdup(s))
        }
        defer {
            for p in names { free(UnsafeMutablePointer(mutating: p)) }
            for p in vals { free(UnsafeMutablePointer(mutating: p)) }
        }
        guard let r = body.withCString({
            hb_snippet_render($0, &names, &vals, vs.count) })
        else { return body }
        defer { free(r) }
        return String(cString: r)
    }
    /// UI labels include the scope kind; the stored wire value is unchanged.
    public static func scopeLabel(_ scope: String, hostName: (String) -> String?) -> String {
        if scope.hasPrefix("host:") {
            let id = String(scope.dropFirst(5))
            return String(format: L("主机: %@"), hostName(id) ?? id)
        }
        if scope.hasPrefix("group:") { return String(format: L("分组: %@"), String(scope.dropFirst(6))) }
        return L("全局")
    }
    /// Match the visible localized scope as well as legacy raw scope queries.
    public static func matches(query: String, title: String, body: String, scope: String,
                               hostName: (String) -> String?) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty { return true }
        return [title, body, scopeLabel(scope, hostName: hostName), scope]
            .joined(separator: " ").lowercased().contains(query)
    }
}

/// FR-10 日志展示映射 —— 对齐 linux/src/hb-logs-view.c 的
/// result_disp/reason_disp/dur_disp。
public enum LogFormat {
    /// (文本, css 类名等价物)：run/on/off/err。
    public static func result(_ r: String, durationS: Int64) -> (String, String) {
        if r == "connecting" || (r.isEmpty && durationS < 0) { return (L("进行中"), "run") }
        // Result and duration are independent: a connected session is already
        // successful while its elapsed duration is still ongoing. Keep legacy
        // desktop 'closed' rows successful without rewriting stored evidence.
        if r == "ok" || r == "closed" { return (L("成功"), "on") }
        if r == "cancelled" { return (L("已取消"), "off") }
        if r == "skipped" { return (L("已跳过"), "off") }
        if r == "interrupted" { return (L("中断"), "wait") }
        return (L("失败"), "err")
    }
    private static func knownReason(_ code: String) -> String? {
        switch code {
        case "auth_failed": return L("认证失败")
        case "unreachable": return L("无法连接")
        case "resolve": return L("无法连接")
        case "refused": return L("无法连接")
        case "hostkey_changed": return L("主机密钥变更")
        case "hostkey_rejected": return L("主机密钥被拒绝")
        case "timeout": return L("超时")
        case "cancelled": return L("已取消")
        case "skipped": return L("已跳过")
        case "interrupted": return L("中断")
        case "process exited": return L("进程已退出")
        case "key confirm denied": return L("已取消")
        case "closed": return L("已关闭")
        case "ok": return ""
        case "connecting": return L("进行中")
        default: return nil
        }
    }
    public static func reason(_ reason: String, result: String) -> String {
        let code = reason.isEmpty ? result : reason
        return knownReason(code) ?? code
    }
    public static func duration(_ s: Int64) -> String {
        if s < 0 { return L("进行中") }
        if s < 60 { return "\(s)s" }
        if s >= 3600 { return String(format: "%lldh %02lldm", s / 3600, s % 3600 / 60) }
        if s % 60 == 0 { return "\(s / 60)m" }
        return "\(s / 60)m \(s % 60)s"
    }
    /// Keep the stored outcome intact while exposing recognized failures in the pill.
    public static func displayResult(_ result: String, reason: String, durationS: Int64) -> (String, String) {
        let base = self.result(result, durationS: durationS)
        guard base.1 == "err", let label = knownReason(reason) ?? knownReason(result),
              !label.isEmpty else { return base }
        return (label, base.1)
    }
    public static func matches(query: String, user: String, host: String, proto: String,
                               result: String, reason: String, durationS: Int64) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty { return true }
        let visible = [host, user, proto, displayResult(result, reason: reason, durationS: durationS).0]
        if visible.joined(separator: " ").lowercased().contains(query) { return true }
        return [user, host, proto, result, reason,
            self.result(result, durationS: durationS).0,
            self.reason(reason, result: result)].joined(separator: " ").lowercased().contains(query)
    }
    /// ms 时间戳 → "yyyy-MM-dd HH:mm"（本地时区，对齐 Linux strftime）。
    public static func date(_ ms: Int64) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: Date(timeIntervalSince1970:
                                    TimeInterval(ms) / 1000))
    }
    /// ms → "yyyy-MM-dd"（known added 列）。
    public static func dateOnly(_ ms: Int64) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date(timeIntervalSince1970:
                                    TimeInterval(ms) / 1000))
    }
}

/// FR-09 known_hosts 主机名展示 —— 对齐 Linux host_disp：
/// hashed `|1|` 主机显示 "（hashed）|1|前12字符…"。
public enum KnownFormat {
    public static func hostDisp(_ host: String) -> String {
        if host.hasPrefix("|1|") {
            return L("（已哈希）") + String(host.prefix(12)) + "…"
        }
        return host
    }
}
