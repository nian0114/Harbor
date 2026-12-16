import Foundation
import CHarbor
import HarborKit

/// Defer presentation/connection changes until the current Core drain returns.
/// The owning attempt must still be current when the scheduled action executes.
final class RemoteAppFallbackController {
    private let schedule: (@escaping () -> Void) -> Void
    private let isCurrent: () -> Bool
    private let blocked: () -> Bool
    private var waiting: RemoteAppFallbackReason?
    private let fallback: (RemoteAppFallbackReason) -> Void
    private var scheduled = false
    private var cancelled = false
    private var negotiated = false
    private var connected = false
    private var awaitingReadiness = true
    init(schedule: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute:$0) },
         isCurrent: @escaping () -> Bool, blocked: @escaping () -> Bool = { false },
         fallback: @escaping (RemoteAppFallbackReason) -> Void) {
        self.blocked = blocked
        self.schedule = schedule; self.isCurrent = isCurrent; self.fallback = fallback
    }
    func receive(_ event: hb_rd_event) {
        guard !cancelled else { return }
        // A launch result supersedes a queued readiness failure, even behind a sheet.
        if event.type == HB_RD_EV_RAIL {
            switch event.code {
            case Int32(HB_RD_RAIL_READY.rawValue), Int32(HB_RD_RAIL_APP_STARTED.rawValue), Int32(HB_RD_RAIL_EXEC_FAILED.rawValue):
                awaitingReadiness = false
                if scheduled { cancel() }
                return
            default: break
            }
        }
        guard !scheduled else { return }
        let reason: RemoteAppFallbackReason
        switch event.type {
        case HB_RD_EV_CONNECTED:
            connected = true
            return
        case HB_RD_EV_ERROR:
            // Some peers disconnect before the ARC timeout can report desktop_not_ready.
            guard event.code == Int32(HB_RD_ERR_DISCONNECTED.rawValue), connected, negotiated, awaitingReadiness else {
                awaitingReadiness = false
                return
            }
            reason = .desktopNotReady
        case HB_RD_EV_RAIL:
            switch event.code {
            case Int32(HB_RD_RAIL_NEGOTIATED.rawValue):
                negotiated = true
                return
            case Int32(HB_RD_RAIL_UNAVAILABLE.rawValue):
                awaitingReadiness = false
                guard let text = event.text, let reported = RemoteAppFallbackReason(rawValue:String(cString:text)) else { return }
                reason = reported
            default: return
            }
        default: return
        }
        scheduled = true
        enqueue(reason)
    }
    func modalDismissed() {
        guard !cancelled, let reason = waiting else { return }
        waiting = nil
        enqueue(reason)
    }
    private func enqueue(_ reason: RemoteAppFallbackReason) {
        schedule { [weak self] in
            guard let self, !self.cancelled, self.isCurrent() else { return }
            if self.blocked() { self.waiting = reason; return }
            self.cancelled = true; self.fallback(reason)
        }
    }
    func cancel() { cancelled = true }
}
