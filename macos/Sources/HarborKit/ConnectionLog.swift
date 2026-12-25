import Foundation
import CHarbor

/// One row per real connection attempt. Connected is successful while duration
/// remains ongoing; a final result is written at most once, including failure
/// followed by EXIT/disposal. The caller owns the vault for this object's life.
public final class ConnectionLog {
    private let vault: OpaquePointer
    private let clock: () -> TimeInterval
    private let started: TimeInterval
    public private(set) var id: Int64 = 0

    public init(vault: OpaquePointer, user: String, host: String, hostID: String?, proto: String,
                clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.vault = vault; self.clock = clock; started = clock()
        let strings = [user, host, hostID ?? "", proto, "connecting"].map { strdup($0) }
        defer { strings.forEach { free($0) } }
        var row = hb_log()
        row.user = strings[0].map { UnsafePointer($0) }
        row.host = strings[1].map { UnsafePointer($0) }
        row.host_id = strings[2].map { UnsafePointer($0) }
        row.proto = strings[3].map { UnsafePointer($0) }
        row.result = strings[4].map { UnsafePointer($0) }
        row.duration_s = -1
        _ = hb_vault_log_add(vault, &row, &id)
    }
    public func connected() {
        guard id > 0 else { return }
        _ = hb_vault_log_finish(vault, id, "ok", nil, -1)
    }
    public func finish(_ result: String, reason: String?) {
        guard id > 0 else { return }
        let duration = max(0, clock() - started)
        _ = hb_vault_log_finish(vault, id, result,
            reason.map(LogRedaction.text), Int64(duration))
        id = 0
    }

    public struct Summary {
        public let timestamp, duration: Int64
        public let result: String
    }
    /// One newest connection per immutable host ID, in one database pass.
    public static func latestByHost(in vault: OpaquePointer) -> [String: Summary] {
        final class Query { var rows: [String: Summary]=[:] }
        let query=Query()
        _ = hb_vault_log_foreach(vault,nil,true,{ row,context in
            guard let row,let context else { return true }
            let query=Unmanaged<Query>.fromOpaque(context).takeUnretainedValue()
            let host=row.pointee.host_id.map { String(cString: $0) } ?? ""
            let proto=row.pointee.proto.map { String(cString: $0) } ?? ""
            guard !host.isEmpty,query.rows[host]==nil,!proto.uppercased().hasSuffix("/TRANSFER") else { return true }
            query.rows[host]=Summary(timestamp: row.pointee.ts,duration: row.pointee.duration_s,result: row.pointee.result.map { String(cString: $0) } ?? "")
            return true
        },Unmanaged.passUnretained(query).toOpaque())
        return query.rows
    }
    /// Use immutable host identity, never its mutable/nonunique display name.
    /// File transfers have their own outcome rows and are not connections.
    public static func latest(for hostID: String, in vault: OpaquePointer) -> Summary? {
        guard !hostID.isEmpty else { return nil }
        final class Query {
            let hostID: String
            var summary: Summary?
            init(_ hostID: String) { self.hostID = hostID }
        }
        let query = Query(hostID)
        _ = hb_vault_log_foreach(vault, nil, true, { row, context in
            guard let row, let context else { return true }
            let query = Unmanaged<Query>.fromOpaque(context).takeUnretainedValue()
            guard row.pointee.host_id.map({ String(cString: $0) }) == query.hostID,
                  row.pointee.proto.map({ String(cString: $0).uppercased().hasSuffix("/TRANSFER") }) != true
            else { return true }
            query.summary = Summary(timestamp: row.pointee.ts, duration: row.pointee.duration_s,
                                    result: row.pointee.result.map { String(cString: $0) } ?? "")
            return false
        }, Unmanaged.passUnretained(query).toOpaque())
        return query.summary
    }
}
