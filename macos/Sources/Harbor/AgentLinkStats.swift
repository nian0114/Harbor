import Foundation

struct AgentLinkStats {
    private(set) var encoder: UInt8 = 0
    private(set) var tier: UInt8 = 0
    private(set) var probe: Double?
    private var lastProbe = -Double.infinity
    private var sync: (offset:Double,error:Double,time:Double)?
    private var captures = [UInt64:Double]()
    private var last: UInt64 = 0
    private var start: Double?
    private var bytes = 0, frames = 0
    private var delays = [Double]()
    private(set) var fps = 0.0, mbps = 0.0
    private(set) var p95: Double?
    var uncertainty: Double? { sync?.error }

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
        if error < (sync?.error ?? .infinity) || now-(sync?.time ?? 0) > 5 {
            sync = (sent+error-remote,error,now)
        }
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

    mutating func presented(_ serial: UInt64, at now: Double) {
        guard serial > last, now > 0 else { return }
        frames += 1
        last = serial
        if let capture = captures.removeValue(forKey:serial), let sync {
            let delay = now-capture-sync.offset
            if delay >= 0 { delays.append(delay) }
        }
    }

    mutating func sample(at now: Double) {
        guard let start else { self.start = now; return }
        let elapsed = now-start
        guard elapsed >= 1 else { return }
        fps = Double(frames)/elapsed
        mbps = Double(bytes)*8e-6/elapsed
        p95 = delays.isEmpty ? nil : delays.sorted()[Int(ceil(Double(delays.count)*0.95))-1]
        frames = 0
        bytes = 0
        delays.removeAll(keepingCapacity:true)
        self.start = now
    }
}
