import Foundation
import QuartzCore

private struct LatencyWindow {
    private var samples: [(delay:Double,error:Double)]
    private(set) var count = 0

    init(preallocate capacity: Int = 0) {
        // Touch the diagnostic buffer before RSS sampling starts.
        samples = Array(repeating:(-1,-1),count:capacity)
    }

    mutating func append(_ delay:Double, error:Double) {
        if count < samples.count { samples[count] = (delay,error) }
        else { samples.append((delay,error)) }
        count += 1
    }

    func percentile95() -> (estimate:Double,lower:Double,upper:Double)? {
        guard count > 0 else { return nil }
        let samples = self.samples.prefix(count)
        let rank = Int(ceil(Double(count)*0.95))-1
        // Clock uncertainty can change which picture occupies the 95th percentile.
        return (samples.map { $0.delay }.sorted()[rank],
                samples.map { max(0,$0.delay-$0.error) }.sorted()[rank],
                samples.map { $0.delay+$0.error }.sorted()[rank])
    }
}

struct AgentLinkStats {
    private(set) var encoder: UInt8 = 0
    private(set) var tier: UInt8 = 0
    private(set) var probe: Double?
    private var lastProbe = -Double.infinity
    private typealias ClockSample = (offset:Double,error:Double,time:Double)
    private var clockSamples = [ClockSample]()
    private var sync: ClockSample? { clockSamples.first }
    private var captures = [UInt64:Double]()
    private var last: UInt64 = 0
    private var start: Double?
    private var presentationStart: Double?
    private var firstBoundSerial: UInt64?
    private var bytes = 0, frames = 0
    private var delays = LatencyWindow()
    private(set) var fps = 0.0, mbps = 0.0
    private(set) var p95: Double?
    private(set) var p95Error: Double?
    var uncertainty: Double? { sync?.error }
    func pressureOffset(at time: Double) -> Double? {
        // Keep clock uncertainty small compared with the 15 ms congestion threshold.
        guard let sync, sync.error <= 0.003, hasRecentSync(at:time) else { return nil }
        return sync.offset
    }
    #if DEBUG
    var clockOffset: Double? { sync?.offset }
    #endif
    func hasRecentSync(at time: Double) -> Bool {
        // Five seconds for offset selection plus one outstanding heartbeat.
        guard let sync else { return false }
        return abs(time-sync.time) <= 6
    }

    mutating func beginProbe(at now: Double) -> Bool {
        guard probe == nil, now-lastProbe >= 0.39 else { return false }
        probe = now
        lastProbe = now
        return true
    }
    func expired(at now: Double) -> Bool {
        guard let probe else { return false }
        return now-probe >= 1
    }

    mutating func accept(_ data: Data, at now: Double) -> Bool {
        guard let sent = probe, now >= sent, !expired(at:now), data.count == 16,
              data.first == 2, data.dropFirst(3).prefix(5).allSatisfy({ $0 == 0 }) else { return false }
        let kind = data[data.startIndex+1], rate = data[data.startIndex+2]
        guard (kind == 0 && rate == 0) || ((kind == 1 || kind == 2) && [30,60,120].contains(rate)) else { return false }
        let remote = data.withUnsafeBytes { Double(UInt64(littleEndian:$0.loadUnaligned(fromByteOffset:8,as:UInt64.self))) / 1e9 }
        guard remote > 0 else { return false }
        let error = (now-sent)/2
        // A newer, faster probe outlives every slower candidate it replaces.
        clockSamples.removeAll { now-$0.time > 5 || $0.error >= error }
        clockSamples.append((sent+error-remote,error,now))
        probe = nil
        encoder = kind
        tier = rate
        return true
    }

    mutating func decoded(serial: UInt64, capture: Double?, size: Int) {
        bytes += size
        captures[serial] = capture
        if captures.count > 32 { captures = captures.filter { serial-$0.key < 16 } }
    }

    mutating func bindPresentation(first serial: UInt64, at now: Double) {
        firstBoundSerial = serial
        presentationStart = now
        frames = 0
        fps = 0
        delays = LatencyWindow()
        p95 = nil
        p95Error = nil
    }

    @discardableResult
    mutating func presented(_ serial: UInt64, at now: Double, bound: Bool = false) -> Bool {
        guard bound == (firstBoundSerial != nil), serial >= (firstBoundSerial ?? 1),
              serial > last, now > 0 else { return false }
        frames += 1
        last = serial
        if let capture = captures.removeValue(forKey:serial), let sync, hasRecentSync(at:now) {
            let delay = now-capture-sync.offset
            if delay >= 0 { delays.append(delay,error:sync.error) }
        }
        return true
    }

    mutating func sample(at now: Double) {
        guard let start else { self.start = now; presentationStart = presentationStart ?? now; return }
        let elapsed = now-start
        if elapsed >= 1 {
            mbps = Double(bytes)*8e-6/elapsed
            bytes = 0
            self.start = now
        }
        let presentationElapsed = now-(presentationStart ?? start)
        guard presentationElapsed >= 1 else { return }
        fps = Double(frames)/presentationElapsed
        let bounds = delays.percentile95()
        p95 = bounds?.estimate
        p95Error = bounds.map { max($0.estimate-$0.lower,$0.upper-$0.estimate) }
        frames = 0
        delays = LatencyWindow()
        presentationStart = now
    }
}

#if DEBUG
import AppKit
struct MarkerResources {
    struct Sample: Encodable {
        let seconds: Double
        let residentBytes: UInt64
        let cpuSeconds: Double
        let rdpBytes, agentBytes: UInt64?
        let railWindows: Int?
    }
    private var origin: Double?
    private var next = 0.0
    private(set) var samples = [Sample]()

    mutating func observe(at time: Double, rdpBytes: UInt64?, agentBytes: UInt64? = nil, session: RdSession? = nil) {
        guard time >= next, samples.count < 750 else { return }
        next = time+5
        var info = proc_taskinfo()
        var usage = rusage()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(getpid(),PROC_PIDTASKINFO,0,&info,size) == size,
              getrusage(RUSAGE_SELF,&usage) == 0 else { return }
        func seconds(_ value: timeval) -> Double {
            Double(value.tv_sec) + Double(value.tv_usec)/1e6
        }
        let now = ProcessInfo.processInfo.systemUptime
        if origin == nil { origin = now }
        let count = session.map { owner in
            MainActor.assumeIsolated {
                NSApp.windows.filter { window in
                    window is RemoteAppWindow && window.isVisible &&
                    (window.contentView as? RemoteAppCanvasView)?.source.session === owner
                }.count
            }
        }
        samples.append(Sample(seconds:now-(origin ?? now),residentBytes:info.pti_resident_size,
                              cpuSeconds:seconds(usage.ru_utime)+seconds(usage.ru_stime),
                              rdpBytes:rdpBytes,agentBytes:agentBytes,railWindows:count))
    }
}

struct PairedFrameSample {
    private static let reports = DispatchQueue(label:"harbor.agent.marker-reports",qos:.utility)

    func enqueueReport(write: @escaping (String) -> Void = { print($0) }) {
        Self.reports.async {
            guard let bytes = try? JSONEncoder().encode(self.report) else { return }
            write("RemoteApp marker " + String(decoding:bytes,as:UTF8.self))
        }
    }

    static func flushReports() { reports.sync {} }

    static func logRecovery(_ id: UUID, phase: String, time: Double, cause: AgentFallback.Cause? = nil) {
        struct Event: Encodable {
            let id: UUID, phase: String, time: Double, detected: Double?
            let cause: String?
        }
        let event = Event(id:id,phase:phase,time:time,detected:phase == "start" ? CACurrentMediaTime() : nil,
                          cause:cause?.rawValue)
        reports.async {
            guard let data = try? JSONEncoder().encode(event) else { return }
            print("RemoteApp recovery " + String(decoding:data,as:UTF8.self))
        }
    }

    struct Display: Encodable {
        private(set) var samples = 0
        private(set) var ids = Set<UInt32>()
        private(set) var minimumMaxHz: Int?
        private(set) var external = false, missing = false, clipped = false
        private(set) var hidden = false, lowPower = false
        var eligible: Bool {
            samples > 0 && ids.count == 1 && (minimumMaxHz ?? 0) >= 120 &&
                !external && !missing && !clipped && !hidden && !lowPower
        }

        mutating func observe(id: UInt32?, builtin: Bool, maxHz: Int, contained: Bool,
                              visible: Bool, powerSaving: Bool) {
            samples += 1
            hidden = hidden || !visible
            lowPower = lowPower || powerSaving
            guard let id, id != 0 else { missing = true; return }
            ids.insert(id)
            minimumMaxHz = min(minimumMaxHz ?? maxHz,maxHz)
            external = external || !builtin
            clipped = clipped || !contained
        }
    }
    var display = Display()
    struct Encoding: Encodable {
        private(set) var hardware = 0, software = 0, unknown = 0
        private(set) var changes = 0, downshifts = 0, unconfirmed = 0
        private(set) var tiers = Set<UInt8>()
        private(set) var lastEncoder: UInt8?
        private(set) var lastTier: UInt8?

        mutating func observe(encoder: UInt8, tier: UInt8, capability: AgentCapability?) {
            guard [1,2].contains(encoder), [30,60,120].contains(tier) else {
                unknown += 1
                return
            }
            if encoder == 1 { hardware += 1 } else { software += 1 }
            if let lastEncoder, lastEncoder != encoder { changes += 1 }
            if let lastTier, tier < lastTier { downshifts += 1 }
            if capability?.encoder != encoder || capability?.tier != tier { unconfirmed += 1 }
            tiers.insert(tier)
            lastEncoder = encoder
            lastTier = tier
        }
    }
    var encoding = Encoding()
    enum LatencyVerdict: String, Encodable { case withinLimit, overLimit, inconclusive }
    enum ReceiverIssue: String, Encodable {
        case display, hardware, tier, resolution, marker, duration, fps, loss, longIntervals, latency
    }
    struct GapPresentation: Encodable {
        let marker: UInt32
        let present, offset, uncertainty: Double
    }
    private var gapPresentation: GapPresentation?
    struct Report: Encodable {
        let gapPresentation: GapPresentation?
        let macResources: [MarkerResources.Sample]
        let firstMarker, lastMarker: UInt32?
        let firstCaptureSeconds, lastCaptureSeconds: Double?
        let receiverIssues: [ReceiverIssue]
        let display: Display
        let encoding: Encoding
        let displayEligible: Bool
        let pacing: FramePacingStats.Report
        let unreadable, wrongSize, latencyCount: Int
        let p95MS, maxClockErrorMS: Double?
        let p95LowerMS, p95UpperMS: Double?
        let latencyVerdict: LatencyVerdict
    }
    private var pacing: FramePacingStats
    private var firstMarker, lastMarker: UInt32?
    private var resources = MarkerResources()
    private var firstCaptureSeconds, lastCaptureSeconds: Double?
    private var pending = [UInt64:(UInt32?,FramePacingStats.Times)]()
    private var lastStream: UInt64 = 0
    private var started = false
    private var unreadable = 0, wrongSize = 0
    private static let latencyLimit = 500_000
    private var delays: LatencyWindow
    private var maxError: Double?
    private var latencyOverflow = false

    init?(target: Int?) {
        guard let target, [60,120].contains(target) else { return nil }
        delays = LatencyWindow(preallocate:Self.latencyLimit)
        pacing = FramePacingStats(targetFPS:target,sourceVerified:true)
    }

    mutating func submit(_ serial: UInt64, marker: UInt32?, hd: Bool, times: FramePacingStats.Times) {
        if !hd { wrongSize += 1 }
        pending[serial] = (marker,times)
        if pending.count > 64 { pending = pending.filter { $0.key > serial &- 32 } }
    }

    mutating func sampleResources(at time:Double, rdpBytes:UInt64?, agentBytes:UInt64, session:RdSession? = nil) {
        guard firstMarker != nil else { return }
        resources.observe(at:time,rdpBytes:rdpBytes,agentBytes:agentBytes,session:session)
    }

    mutating func presented(_ serial: UInt64, at time: Double, link: AgentLinkStats,
                            rdpBytes: UInt64? = nil, agentBytes: UInt64? = nil, session:RdSession? = nil) {
        guard time > 0, serial > lastStream,
              let (marker,raw) = pending.removeValue(forKey:serial) else { return }
        lastStream = serial
        guard let marker else { unreadable += 1; return }
        // HarborProbe --source keeps moving while the operator binds the window.
        if !started && marker == UInt32.max { return }
        started = true
        var times = raw
        times.tier = nil // Keep the requested threshold even if the sender steps down.
        guard pacing.record(serial:UInt64(marker),at:time,times:times) else { return }
        if pacing.afterMaxInterval == UInt64(marker) {
            gapPresentation = nil
            if link.hasRecentSync(at:time), let offset = link.clockOffset, let error = link.uncertainty {
                gapPresentation = GapPresentation(marker:marker,present:time,offset:offset,uncertainty:error)
            }
        }
        resources.observe(at:time,rdpBytes:rdpBytes,agentBytes:agentBytes,session:session)
        if firstMarker == nil {
            firstMarker = marker
            firstCaptureSeconds = times.capture
        }
        lastMarker = marker
        lastCaptureSeconds = times.capture
        guard link.hasRecentSync(at:time), let capture = times.capture, let offset = link.clockOffset,
              let error = link.uncertainty else { return }
        let delay = (time-capture-offset)*1000
        guard delay >= 0 else { return }
        guard delays.count < Self.latencyLimit else { latencyOverflow = true; return }
        delays.append(delay,error:error*1000)
        maxError = max(maxError ?? 0,error*1000)
    }

    var report: Report {
        let summary = pacing.report
        let bounds = latencyOverflow ? nil : delays.percentile95()
        let lower = bounds?.lower
        let upper = bounds?.upper
        var verdict = LatencyVerdict.inconclusive
        if let lower, let upper, delays.count == summary.measured, unreadable == 0, wrongSize == 0 {
            if upper <= 50 { verdict = .withinLimit }
            else if lower > 50 { verdict = .overLimit }
        }
        var issues = [ReceiverIssue]()
        if !display.eligible { issues.append(.display) }
        if encoding.hardware == 0 || encoding.software > 0 || encoding.unknown > 0 || encoding.unconfirmed > 0 {
            issues.append(.hardware)
        }
        if encoding.tiers != [UInt8(summary.targetFPS)] { issues.append(.tier) }
        if wrongSize > 0 { issues.append(.resolution) }
        if unreadable > 0 || summary.rejected > 0 || !summary.sourceVerified { issues.append(.marker) }
        // 60 seconds includes warmup. The final frame precedes the end by one period.
        if summary.seconds + 1.0/Double(summary.targetFPS) < 59 { issues.append(.duration) }
        if summary.fps < Double(summary.targetFPS)-0.5 { issues.append(.fps) }
        if (summary.lossRatio ?? 1) >= 0.01 { issues.append(.loss) }
        if summary.longIntervalRatio >= 0.01 { issues.append(.longIntervals) }
        if verdict != .withinLimit { issues.append(.latency) }
        return Report(gapPresentation:gapPresentation,macResources:resources.samples,firstMarker:firstMarker,lastMarker:lastMarker,
                      firstCaptureSeconds:firstCaptureSeconds,lastCaptureSeconds:lastCaptureSeconds,
                      receiverIssues:issues,display:display,encoding:encoding,displayEligible:display.eligible,
                      pacing:summary,unreadable:unreadable,wrongSize:wrongSize,
                      latencyCount:delays.count,p95MS:bounds?.estimate,maxClockErrorMS:maxError,
                      p95LowerMS:lower,p95UpperMS:upper,latencyVerdict:verdict)
    }
}
#endif
