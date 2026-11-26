import Foundation
import CHarbor

/// Final per-attempt results, separate from the carrier's connection log.
public struct TransferLog {
    public enum Outcome: String, CaseIterable {
        case completed = "ok", failed = "error", cancelled, skipped
    }
    public let user, host, hostID, paths: String
    public init(user: String, host: String, hostID: String?, paths: String) {
        self.user = user; self.host = host; self.hostID = hostID ?? ""; self.paths = paths
    }
    @discardableResult
    public func append(to vault: OpaquePointer, outcome: Outcome,
                       duration: Int64, error: String? = nil) -> hb_err {
        let reason = error.map { paths + " · " + $0 } ?? paths
        let values = [user, host, hostID, "SFTP/Transfer", outcome.rawValue, reason].map { strdup($0) }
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
