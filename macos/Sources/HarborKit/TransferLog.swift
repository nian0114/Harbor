import Foundation
import CHarbor

/// Keep persistent logs and exports free of user paths and arbitrary error
/// payloads. Only the stable placeholder and ordinary error text remain.
public enum LogRedaction {
    public static let placeholder = "…"

    public static func path(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : placeholder
    }

    public static func paths(_ value: String) -> String {
        value.components(separatedBy: " → ").map(path).joined(separator: " → ")
    }

    public static func text(_ value: String) -> String {
        let chars = Array(value)
        var out = ""
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "'" || c == "\"" {
                var j = i + 1
                var closed = false
                while j < chars.count {
                    if chars[j] == "\\" { j += 2; continue }
                    if chars[j] == c { closed = true; break }
                    j += 1
                }
                if closed {
                    let inner = String(chars[(i + 1)..<j])
                    out.append(c)
                    out.append(inner.contains("/") ? placeholder : inner)
                    out.append(c)
                    i = j + 1
                    continue
                }
            }
            if c == "/" && (i == 0 || isDelimiter(chars[i - 1])) {
                out.append(placeholder)
                i += 1
                while i < chars.count && !isDelimiter(chars[i]) { i += 1 }
                continue
            }
            out.append(c)
            i += 1
        }
        return out
    }

    private static func isDelimiter(_ c: Character) -> Bool {
        c.isWhitespace || c == "'" || c == "\"" || c == "(" || c == ")"
            || c == "[" || c == "]" || c == "," || c == ";" || c == ":"
            || c == "<" || c == ">" || c == "="
    }
}

/// Final per-attempt results, separate from the carrier's connection log.
public struct TransferLog {
    public enum Outcome: String, CaseIterable {
        case completed = "ok", failed = "error", cancelled, skipped
    }
    public let user, host, hostID, paths: String
    public init(user: String, host: String, hostID: String?, paths: String) {
        self.user = user; self.host = LogRedaction.text(host); self.hostID = hostID ?? ""
        self.paths = LogRedaction.paths(paths)
    }
    @discardableResult
    public func append(to vault: OpaquePointer, outcome: Outcome,
                       duration: Int64, error: String? = nil) -> hb_err {
        let reason = error.map { paths + " · " + LogRedaction.text($0) } ?? paths
        let values = [user, host, hostID, "SFTP/Transfer", outcome.rawValue, reason].map { value in
            value.withCString { strdup($0) }
        }
        defer { values.forEach { free($0) } }
        var record = hb_log()
        record.user = values[0].map { UnsafePointer($0) }
        record.host = values[1].map { UnsafePointer($0) }
        record.host_id = values[2].map { UnsafePointer($0) }
        record.proto = values[3].map { UnsafePointer($0) }
        record.result = values[4].map { UnsafePointer($0) }
        record.reason = values[5].map { UnsafePointer($0) }
        record.duration_s = max(0, duration)
        return hb_vault_log_add(vault, &record, nil)
    }
}
