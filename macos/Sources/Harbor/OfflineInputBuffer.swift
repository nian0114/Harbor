import Foundation
import CHarbor

/// In-memory, bounded, per-tab input. It never broadcasts or replays on its own.
final class OfflineInputBuffer {
    let limit: Int
    private(set) var entries: [MirrorEv] = []
    private(set) var bytes = 0
    private(set) var revision: UInt64 = 0
    private(set) var full = false
    init(limit: Int = 16 * 1024) { self.limit = limit }
    private func cost(_ event: MirrorEv) -> Int {
        switch event {
        case .key: return 8
        case .unichar(let value, _): return UnicodeScalar(value).map { String($0).utf8.count + 2 } ?? 1
        case .paste(let text): return max(1,text.utf8.count)
        case .raw(let data): return max(1,data.count)
        }
    }
    @discardableResult func append(_ event: MirrorEv) -> Bool {
        let count = cost(event)
        guard count <= limit - bytes else { full = true; revision &+= 1; return false }
        entries.append(event); bytes += count; revision &+= 1
        return true
    }
    func clear() { entries.removeAll(); bytes = 0; full = false; revision &+= 1 }
    @discardableResult func replay(to session: Session, revision expected: UInt64) -> Bool {
        guard revision == expected, session.alive,
              session.inputContext(pane: UUID()).allowed else { return false }
        var submitted = 0
        defer {
            if submitted > 0 {
                // Dispatched commands must not be offered a second time if
                // the connection dies partway through an explicit replay.
                bytes -= entries.prefix(submitted).reduce(0) { $0+cost($1) }
                entries.removeFirst(submitted); full = false; revision &+= 1
            }
        }
        for event in entries {
            guard session.alive else { return false }
            switch event {
            case .key(let key, let mods): hb_session_key(session.sess, hb_key(rawValue: UInt32(key)), mods)
            case .unichar(let value, let mods): hb_session_unichar(session.sess, value, mods)
            case .paste(let text): text.withCString { hb_session_paste(session.sess, $0) }
            case .raw(let data): data.withUnsafeBytes { ptr in
                if let base = ptr.baseAddress { hb_session_write(session.sess, base.assumingMemoryBound(to: CChar.self), data.count) }
            }
            }
            submitted += 1
        }
        return true
    }
}
