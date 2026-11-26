import Foundation

/// Tracks the original IDs independently of the forwarding page. Main-thread
/// state changes drive completion; a deadline reports pending connections honestly.
final class ForwardBatch {
    struct Snapshot {
        let total: Int
        var listening = 0
        var pending = 0
        var failed = 0
        var stopped = 0
        var failureMessage: String?
    }
    let ids: [String]
    private let status: (String) -> FwdStatus
    private let execute: (String) -> Void
    private let report: (Snapshot, Bool, Bool) -> Void
    private let clock: () -> TimeInterval
    private let timeout: TimeInterval
    private var deadline: TimeInterval = 0
    private var timer: Timer?
    private var submitting = true
    private var finished = false
    private var reportedPending = false

    init(ids: [String], timeout: TimeInterval = 30,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         status: @escaping (String) -> FwdStatus,
         execute: @escaping (String) -> Void,
         report: @escaping (Snapshot, Bool, Bool) -> Void) {
        var seen = Set<String>()
        self.ids = ids.filter { seen.insert($0).inserted }
        self.timeout = timeout; self.clock = clock
        self.status = status; self.execute = execute; self.report = report
    }
    func begin() {
        guard submitting, !finished else { return }
        deadline = clock() + timeout
        // Store writes and manager callbacks can reenter update while some IDs
        // have not been submitted yet. Only aggregate after the entire loop.
        for id in ids { execute(id) }
        submitting = false
        update()
        guard !finished else { return }
        let timer = Timer(timeInterval: timeout, repeats: false) { [weak self] _ in self?.update() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    func update() {
        guard !submitting, !finished else { return }
        var snapshot = Snapshot(total: ids.count)
        for id in ids {
            let value = status(id)
            switch value.state {
            case .listening: snapshot.listening += 1
            case .connecting, .reconnecting: snapshot.pending += 1
            case .stopped: snapshot.stopped += 1
            case .failed:
                snapshot.failed += 1
                if snapshot.failureMessage == nil { snapshot.failureMessage = value.message }
            }
        }
        let timedOut = snapshot.pending > 0 && clock() >= deadline
        let final = snapshot.pending == 0 || timedOut
        if final {
            finished = true
            timer?.invalidate(); timer = nil
        }
        guard final || !reportedPending else { return }
        reportedPending = true
        report(snapshot, final, timedOut)
    }
    func cancel() {
        finished = true
        timer?.invalidate(); timer = nil
    }
    deinit { timer?.invalidate() }
}
