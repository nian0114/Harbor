import Foundation
import CHarbor
import HarborKit

/// Defer presentation/connection changes until the current Core drain returns.
/// The owning attempt must still be current when the scheduled action executes.
final class RemoteAppFallbackController {
    private let schedule: (@escaping () -> Void) -> Void
    private let isCurrent: () -> Bool
    private let fallback: (RemoteAppFallbackReason) -> Void
    private var scheduled = false
    private var cancelled = false
    init(schedule: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute:$0) },
         isCurrent: @escaping () -> Bool, fallback: @escaping (RemoteAppFallbackReason) -> Void) {
        self.schedule = schedule; self.isCurrent = isCurrent; self.fallback = fallback
    }
    func receive(_ event: hb_rd_event) {
        guard !scheduled, !cancelled, event.type == HB_RD_EV_RAIL, event.code == Int32(HB_RD_RAIL_UNAVAILABLE.rawValue),
              let text = event.text, let reason = RemoteAppFallbackReason(rawValue:String(cString:text)) else { return }
        scheduled = true
        schedule { [weak self] in
            guard let self, !self.cancelled, self.isCurrent() else { return }
            self.cancelled = true; self.fallback(reason)
        }
    }
    func cancel() { cancelled = true }
}
