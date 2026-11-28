import Foundation
import HarborKit

/// Local revocation is immediate. Only the DELETE response confirms server cleanup.
/// Retain waiters while that request is pending so duplicate stops share one result.
final class ShareStopOperation {
    enum Result: Equatable {
        case confirmed
        case localOnly(status: Int)
        case alreadyStopped

        var message: String {
            switch self {
            case .confirmed: return L("共享已停止，服务端已确认结束。")
            case .localOnly: return L("本机已停止共享；服务端尚未确认结束，请检查网络或账号状态。")
            case .alreadyStopped: return L("本机已无此共享；未重新确认服务端状态。")
            }
        }
        var isWarning: Bool {
            if case .localOnly = self { return true }
            return false
        }
    }
    private var waiters: [(Result) -> Void] = []
    private var result: Result?

    func observe(_ completion: ((Result) -> Void)?) {
        guard let completion else { return }
        if let result { completion(result) }
        else { waiters.append(completion) }
    }
    func finish(status: Int) {
        guard result == nil else { return }
        let value: Result = status == 200 ? .confirmed : .localOnly(status: status)
        result = value
        let callbacks = waiters; waiters = []
        callbacks.forEach { $0(value) }
    }
}
