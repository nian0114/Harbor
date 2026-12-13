import Foundation

/// Times are monotonic seconds. Only a verified source marker can establish
/// how many distinct input frames reached the display.
struct FramePacingStats {
    struct Times: Codable {
        var tier: Int?
        var capture: Double?
        var encode: Double?
        var send: Double?
        var receive: Double?
        var decode: Double?
        var submit: Double?
        var present: Double?
    }

    struct Report: Codable {
        let targetFPS: Int
        let sourceVerified: Bool
        let shown, measured, longIntervals, rejected: Int
        let seconds, fps, longIntervalRatio, maxIntervalMS: Double
        let beforeMaxInterval, afterMaxInterval: UInt64?
        let sourceFrames: UInt64?
        let lostFrames: UInt64?
        let lossRatio: Double?
        let lastTimes: Times

        func json() throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return String(decoding:try encoder.encode(self),as:UTF8.self)
        }
    }

    private(set) var targetFPS: Int
    let sourceVerified: Bool
    private var firstTime: Double?
    private var start: Double?
    private var lastSerial: UInt64?
    private var lastTimes = Times()
    private var gaps: UInt64 = 0
    private var maxIntervalMS = 0.0
    private var beforeMaxInterval: UInt64?
    private(set) var afterMaxInterval: UInt64?
    private var shown = 0, measured = 0, longIntervals = 0, rejected = 0

    init(targetFPS: Int, sourceVerified: Bool) {
        precondition(targetFPS > 0)
        self.targetFPS = targetFPS
        self.sourceVerified = sourceVerified
    }

    @discardableResult
    mutating func record(serial: UInt64?, at time: Double, times: Times = Times()) -> Bool {
        let previous = lastTimes.present ?? 0
        guard time.isFinite, time > previous, !sourceVerified || serial != nil else {
            rejected += 1
            return false
        }
        var step: UInt64 = 1
        if sourceVerified, let serial, let lastSerial {
            // Serial arithmetic permits rollover but rejects stale callbacks.
            step = serial &- lastSerial
            guard step != 0, step <= UInt64.max/2 else {
                rejected += 1
                return false
            }
        }
        let previousSerial = lastSerial
        lastSerial = serial
        if let tier = times.tier, [30,60,120].contains(tier) { targetFPS = tier }
        lastTimes = times
        lastTimes.present = time
        shown += 1
        if firstTime == nil { firstTime = time }
        guard let firstTime, time >= firstTime+1 else { return false }
        if start == nil {
            start = time
        } else {
            let interval = (time-previous)*1000
            if interval > maxIntervalMS {
                maxIntervalMS = interval
                beforeMaxInterval = previousSerial
                afterMaxInterval = serial
            }
            if time > previous + 1.5/Double(targetFPS) { longIntervals += 1 }
            gaps += step-1
        }
        measured += 1
        return true
    }

    var report: Report { report(through:nil) }

    func report(through end: UInt64?) -> Report {
        let seconds = (lastTimes.present ?? 0) - (start ?? lastTimes.present ?? 0)
        let intervals = Double(max(0,measured-1))
        let tail = end.map { $0 &- (lastSerial ?? $0) } ?? 0
        let lost = gaps + (tail <= UInt64.max/2 ? tail : 0)
        let expected = sourceVerified && measured > 0 ? UInt64(measured)+lost : nil
        return Report(targetFPS:targetFPS,sourceVerified:sourceVerified,shown:shown,
                      measured:measured,longIntervals:longIntervals,rejected:rejected,
                      seconds:seconds,fps:seconds > 0 ? intervals/seconds : 0,
                      longIntervalRatio:intervals > 0 ? Double(longIntervals)/intervals : 0,
                      maxIntervalMS:maxIntervalMS,
                      beforeMaxInterval:beforeMaxInterval,afterMaxInterval:afterMaxInterval,
                      sourceFrames:expected,lostFrames:expected == nil ? nil : lost,
                      lossRatio:expected.map { Double(lost)/Double($0) },lastTimes:lastTimes)
    }
}
