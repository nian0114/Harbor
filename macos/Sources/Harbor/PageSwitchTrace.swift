import AppKit
import os.log

/// Instruments intervals contain only stage names, numeric sequence IDs and
/// durations. Never include terminal contents, host names or account data.
enum PageSwitchTrace {
    static let log = OSLog(subsystem: "dev.harbor.Harbor", category: "PageSwitch")
    private static var sequence: UInt64 = 0
    struct Span {
        let name: StaticString
        let id: OSSignpostID?
        func end() {
            guard let id else { return }
            os_signpost(.end, log: PageSwitchTrace.log, name: name, signpostID: id)
        }
    }
    static func begin(_ name: StaticString) -> Span {
        guard log.signpostsEnabled else { return Span(name: name, id: nil) }
        let id = OSSignpostID(log: log)
        os_signpost(.begin, log: log, name: name, signpostID: id)
        return Span(name: name, id: id)
    }
    static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let span = begin(name); defer { span.end() }
        return try body()
    }
    static func requested() -> UInt64 {
        sequence &+= 1
        guard log.signpostsEnabled else { return sequence }
        let event = NSApp?.currentEvent
        let inputAge = event.map { max(0, ProcessInfo.processInfo.systemUptime - $0.timestamp) * 1000 } ?? -1
        os_signpost(.event, log: log, name: "SwitchRequested", "sequence=%{public}llu currentEventAge_ms=%{public}.3f", sequence, inputAge)
        return sequence
    }
    static func presented(switchSequence: UInt64, frame: UInt64, time: TimeInterval) {
        guard time > 0, log.signpostsEnabled else { return }
        os_signpost(.event, log: log, name: "TerminalPresented", "sequence=%{public}llu frame=%{public}llu presentedTime=%{public}.6f", switchSequence, frame, time)
    }
}
