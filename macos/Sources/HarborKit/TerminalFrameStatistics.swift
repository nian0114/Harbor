import Foundation

/// Actual drawable presentation timestamps, never network/VT notification FPS.
public final class TerminalFrameStatistics {
    private let lock = NSLock()
    private var times: [Double] = []
    private var serialTimes: [(UInt64,Double)] = []
    public init() {}
    public func reset() { lock.lock(); times.removeAll(); serialTimes.removeAll(); lock.unlock() }
    public func presented(at time: Double, serial: UInt64 = 0) {
        guard time > 0, time.isFinite else { return }
        lock.lock(); defer { lock.unlock() }
        if times.count < 20000 { times.append(time); serialTimes.append((serial,time)) }
    }
    public func firstPresentation(atOrAfter serial: UInt64) -> Double? {
        lock.lock(); defer { lock.unlock() }
        return serialTimes.lazy.filter { $0.0 >= serial }.map { $0.1 }.min()
    }
    public var latestPresentation: Double? {
        lock.lock(); defer { lock.unlock() }; return times.max()
    }
    public func snapshot(targetHz: Double, since: Double = 0, until: Double = .infinity) -> [String: Double] {
        let targetHz = targetHz.isFinite && targetHz > 0 ? targetHz : 60
        lock.lock(); let values = times.filter { $0 >= since && $0 <= until }.sorted(); lock.unlock()
        let intervals = zip(values.dropFirst(),values).map { $0.0 - $0.1 }.filter { $0 > 0 }
        guard let first = values.first, let last = values.last, last > first, !intervals.isEmpty else {
            return ["presentations":Double(values.count),"fps":0,"droppedRatio":0,"targetHz":targetHz]
        }
        let missing = intervals.reduce(0) { $0 + max(0, Int(($1*targetHz).rounded())-1) }
        return ["presentations":Double(values.count),"fps":Double(intervals.count)/(last-first),
            "droppedRatio":Double(missing)/Double(intervals.count+missing),"targetHz":targetHz,
            "p95IntervalMs":intervals.sorted()[min(intervals.count-1,Int(Double(intervals.count)*0.95))]*1000]
    }
}
