import CHarbor
import HarborKit

/// Describe the signal the engine actually observed, without inventing a command
/// or treating a quiet prompt as a confirmed successful process exit.
struct WatchNotice {
    let kind: String
    let title: String
    let body: String
    let badge: String
    let priorityHigh: Bool

    init(hit: hb_watch_hit, host: String, hostOnly: Bool) {
        let terminal = hit.signal == HB_WATCH_SIG_TERMNOTIFY
        let input = hit.signal == HB_WATCH_SIG_INPUT
        let bell = terminal && hit.rule?.str == "BEL"
        let idle = hit.signal == HB_WATCH_SIG_IDLE
        let unknownExit = hit.signal == HB_WATCH_SIG_EOF && hit.exit_code < 0
        kind = input ? "pending" : terminal ? (bell ? "ok" : "info") : idle ? "pending" : unknownExit ? "info" : (hit.ok ? "ok" : "err")
        badge = input ? "pending" : terminal ? (bell ? "ok" : "pending") : (idle || unknownExit) ? "pending" : (hit.ok ? "ok" : "err")
        priorityHigh = !input && !terminal && !idle && !unknownExit && !hit.ok
        let heading = input ? L("等待人工处理") : terminal ? L("终端通知") : idle ? L("会话可能已空闲") : unknownExit ? L("会话已结束") : (hit.ok ? L("会话任务完成") : L("任务失败"))
        if hostOnly {
            title = "\(heading) · \(host)"
            body = String(format: L("%@ 上的任务%@"), host,
                          input ? L("正在等待人工处理") : terminal ? L("有新通知") : idle ? L("可能已空闲") : unknownExit ? L("已结束，退出状态未知") : (hit.ok ? L("已完成") : L("失败")))
        } else if input {
            title = "\(heading) · \(host)"
            let reason = hit.rule?.str == "Codex question" ? L("Codex 正在等待你回答问题") : L("Codex 正在等待你确认或授权操作")
            body = [reason,hit.line?.str ?? ""].filter { !$0.isEmpty }.joined(separator:"\n")
        } else if terminal {
            title = "\((hit.title?.str).flatMap { $0.isEmpty ? nil : $0 } ?? heading) · \(host)"
            body = hit.line?.str ?? ""
        } else {
            title = "\(heading) · \(host)"
            var parts: [String] = []
            if let command = hit.command?.str, !command.isEmpty { parts.append(command) }
            let signal: String?
            switch hit.signal {
            case HB_WATCH_SIG_OSC133: signal = "OSC 133"
            case HB_WATCH_SIG_EOF: signal = L("会话结束（EOF）")
            case HB_WATCH_SIG_IDLE: signal = L("空闲启发式")
            default: signal = hit.rule?.str
            }
            if let signal, !signal.isEmpty {
                parts.append(String(format: hit.signal == HB_WATCH_SIG_RULES ? L("命中规则：%@") : L("信号：%@"), signal))
            }
            if hit.exit_code >= 0 { parts.append("exit \(hit.exit_code)") }
            let duration = WatchRoute.fmtDuration(hit.duration_ms)
            if !duration.isEmpty { parts.append(duration) }
            let suffix = idle ? L(" — 空闲推断（低置信度），请确认任务状态") : unknownExit ? L(" — 请确认会话状态") : L(" — 可以进行下一步了")
            body = parts.joined(separator: " · ") + suffix
        }
    }
}
