import Foundation

/// Line boundaries include LF so CRLF, normalization and missing final newlines survive a merge.
struct SnapshotText {
    struct Edit {
        let range: Range<Int>
        let lines: [Data]
    }
    struct Region {
        let range: Range<Int>
        let source: [Data]
        let target: [Data]
        let conflict: Bool
    }
    let base: [Data]
    let regions: [Region]

    static func lines(_ data: Data) -> [Data]? {
        guard data.count <= 1024*1024, !data.contains(0), String(data:data,encoding:.utf8) != nil else { return nil }
        var lines = [Data](), start = data.startIndex
        for i in data.indices where data[i] == 10 {
            lines.append(Data(data[start...i]))
            start = i+1
            if lines.count > 20000 { return nil }
        }
        if start < data.endIndex { lines.append(Data(data[start...])) }
        return lines
    }

    static func edits(_ old: [Data], _ new: [Data]) -> [Edit]? {
        var start = 0, end = old.count, limit = new.count
        while start < min(end,limit), old[start] == new[start] { start += 1 }
        while end > start, limit > start, old[end-1] == new[limit-1] { end -= 1; limit -= 1 }
        if start == end && start == limit { return [] }
        if start == end || start == limit { return [Edit(range:start..<end,lines:Array(new[start..<limit]))] }
        guard end-start+limit-start <= 4000 else { return nil }
        let changes = new[start..<limit].difference(from:old[start..<end])
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in changes {
            switch change {
            case .remove(let i,_,_): removed.insert(i+start)
            case .insert(let i,_,_): inserted.insert(i+start)
            }
        }
        var result = [Edit](), i = start, j = start
        while i < end || j < limit {
            let a = i, b = j
            while removed.contains(i) { i += 1 }
            while inserted.contains(j) { j += 1 }
            if i != a || j != b { result.append(Edit(range:a..<i,lines:Array(new[b..<j]))) }
            if i == end && j == limit { break }
            guard i < end, j < limit, old[i] == new[j] else { return nil }
            i += 1
            j += 1
        }
        return result
    }

    init?(base original: Data, source: Data, target: Data) {
        guard let old = Self.lines(original), let a = Self.lines(source), let b = Self.lines(target),
              let left = Self.edits(old,a), let right = Self.edits(old,b) else { return nil }
        base = old
        let edits = (left.map { ($0,true) } + right.map { ($0,false) }).sorted {
            ($0.0.range.lowerBound,$0.0.range.upperBound) < ($1.0.range.lowerBound,$1.0.range.upperBound)
        }
        var groups = [Region](), index = 0
        while index < edits.count {
            let first = index, start = edits[first].0.range.lowerBound
            var end = edits[first].0.range.upperBound
            index += 1
            while index < edits.count {
                let next = edits[index].0.range
                guard next.lowerBound < end || (end == start && next.isEmpty && next.lowerBound == start) else { break }
                end = max(end,next.upperBound)
                index += 1
            }
            func apply(_ fromSource: Bool) -> [Data]? {
                var output = [Data](), cursor = start, changed = false
                for (edit,side) in edits[first..<index] where side == fromSource {
                    changed = true
                    output += old[cursor..<edit.range.lowerBound]
                    output += edit.lines
                    cursor = edit.range.upperBound
                }
                return changed ? output + old[cursor..<end] : nil
            }
            let l = apply(true), r = apply(false)
            guard let chosen = l ?? r else { return nil }
            groups.append(Region(range:start..<end,source:chosen,target:r ?? chosen,
                                 conflict:l != nil && r != nil && l != r))
        }
        regions = groups
    }

    func resolved(usingSource choices: Set<Int>) -> Data {
        var data = Data(), cursor = 0
        for (i,region) in regions.enumerated() {
            for line in base[cursor..<region.range.lowerBound] { data.append(line) }
            for line in choices.contains(i) ? region.source : region.target { data.append(line) }
            cursor = region.range.upperBound
        }
        for line in base[cursor...] { data.append(line) }
        return data
    }
}
