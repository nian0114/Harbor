import Foundation
import HarborKit

enum CollaborationMemberAvailability {
    static func text(_ state:AgentAvailability?,at now:Date)->String {
        let state=state ?? AgentAvailability();var lines=[String]()
        if state.paused { lines.append(L("已手动暂停")) }
        if !state.connected { lines.append(L("未连接")) }
        if state.remoteOrderingGap == true { lines.append(L("状态乱序，请重连或重新启动 Claude")) }
        if state.input == .ended { lines.append(L("进程已退出")) }
        else if state.input == .permission { lines.append(L("等待权限确认")) }
        else if !state.agentVerified || state.input == .unknown { lines.append(L("输入状态待验证")) }
        else { lines.append(state.input == .idle ? L("已确认空闲") : L("工作中")) }
        let formatter=DateFormatter();formatter.dateStyle = .medium;formatter.timeStyle = .medium
        if let last=state.cooldown.last429At {
            lines.append(String(format:L("最近 429：%@"),formatter.string(from:last)))
            if let until=state.cooldown.availableAt {
                let remaining=until.timeIntervalSince(now)
                if remaining>0,remaining.isFinite,remaining<Double(Int64.max) {
                    lines.append(String(format:L("冷却剩余 %lld 秒 · %@"),Int64(ceil(remaining)),state.cooldown.estimated ? L("预计恢复") : L("明确恢复时间")))
                    lines.append(formatter.string(from:until))
                } else if remaining>0 { lines.append(L("冷却中：恢复时间超出显示范围")) }
                else { lines.append(L("冷却已到期；仍需满足其他接收条件")) }
            }
            if let source=state.cooldown.source {
                let value:String;switch source { case .structured:value=L("结构化事件");case .log:value=L("错误日志");case .terminal:value=L("终端错误") }
                lines.append(String(format:L("限流依据：%@"),value))
            }
        }
        return lines.joined(separator:"\n")
    }
}
