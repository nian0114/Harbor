import CHarbor
import Foundation

/// Correlate raw signals before privacy filtering removes their distinguishing
/// text. A new engine or new user command always has a different task identity.
struct WatchNotificationEvent {
    let task: UInt64
    let category: String
    let rank: Int

    init(_ hit:hb_watch_hit) {
        task = hit.task_id
        let body = (hit.line.map { String(cString:$0) } ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let lower = body.lowercased()
        switch hit.signal {
        case HB_WATCH_SIG_OSC133: category = "completion"; rank = 100
        case HB_WATCH_SIG_RULES: category = "completion"; rank = 80
        case HB_WATCH_SIG_INPUT: category = "input:"+body; rank = 100
        case HB_WATCH_SIG_EOF: category = "session-exit"; rank = 100
        case HB_WATCH_SIG_IDLE: category = "idle"; rank = 10
        default:
            if lower == "devin finished" || lower == "codex turn complete" || lower.hasPrefix("agent turn complete") {
                category = "completion"; rank = hit.title == nil ? 60 : 65
            } else {
                // OSC 9 and OSC 777 can describe the same event with or without
                // an application title. Distinct bodies remain independent.
                category = "terminal:"+body; rank = hit.title == nil ? 20 : 30
            }
        }
    }
    func matches(_ other:Self) -> Bool { task != 0 && task == other.task && category == other.category }
}
