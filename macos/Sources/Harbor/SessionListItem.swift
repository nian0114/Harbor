import Foundation
import HarborKit

enum SessionListState: Equatable {
    case connecting, reconnecting, ready, idle, busy, sensitive, ended, failed
    var label: String {
        switch self {
        case .connecting: return L("连接中…")
        case .reconnecting: return L("正在重连…")
        case .ready: return L("终端已连接")
        case .idle: return L("空闲 · 等待输入")
        case .busy: return L("任务运行中")
        case .sensitive: return L("等待安全输入")
        case .ended: return L("已结束")
        case .failed: return L("连接失败")
        }
    }
    var color: Theme.RGBA {
        switch self {
        case .connecting, .reconnecting, .busy, .sensitive: return Theme.amber
        case .ended: return Theme.text3
        case .failed: return Theme.red
        default: return Theme.green
        }
    }
}

struct SessionListItem: Equatable {
    let id: UUID
    let title, detail, icon: String
    let state: SessionListState
    let shared: Bool
    static func collect(_ tabs: [TermTab]) -> [SessionListItem] {
        tabs.filter { $0.closable && !($0 is NewTab) }.map {
            SessionListItem(id: $0.id, title: $0.title, detail: $0.sessionListDetail,
                            icon: $0.sessionListIcon, state: $0.sessionListState,
                            shared: $0.sessionListShared)
        }
    }
}
