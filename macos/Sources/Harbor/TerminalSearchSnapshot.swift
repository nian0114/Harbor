import Foundation
import CHarbor

/// The worker owns compact immutable code points, never a borrowed live VT.
/// Only one worker scan runs at a time; each terminal coalesces newer requests.
final class TerminalSearchSnapshot {
    typealias Hit = (abs: Int64, col: Int, len: Int)
    static let queue = DispatchQueue(label: "harbor.terminal.search", qos: .userInitiated)
    let info: hb_vt_search_info
    private let native: OpaquePointer
    init?(vt: OpaquePointer) {
        var metadata = hb_vt_search_info()
        guard let captured = PageSwitchTrace.measure("SearchCapture", { hb_vt_search_snapshot_new(vt, &metadata) }) else { return nil }
        native = captured; info = metadata
    }
    deinit { hb_vt_search_snapshot_free(native) }
    func matches(_ query: String) -> [Hit] {
        let span = PageSwitchTrace.begin("SearchScan"); defer { span.end() }
        var result: UnsafeMutablePointer<hb_vt_match>?
        let count = hb_vt_search_snapshot_find(native, query, true, &result)
        defer { free(result) }
        var seen = Set<Int64>()
        return (0..<count).compactMap { index in
            let match = result![index]
            let row = Int64(info.total_pushed) + Int64(match.row)
            guard seen.insert(row).inserted else { return nil }
            return (row, Int(match.col), Int(match.len))
        }
    }
}
