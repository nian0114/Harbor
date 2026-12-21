import AppKit
import CHarbor

/// A bounded projection of the visible VT cells. AX offsets use UTF-16, while
/// screen selection and geometry use terminal cells (including wide glyphs).
struct TerminalAccessibleScreen {
    struct Glyph {
        var range: NSRange
        let row: Int
        let column: Int
        let width: Int
    }
    let generation: UInt64
    let text: String
    let lines: [NSRange]
    let firstRow: Int
    let columns: Int
    let cursorRow: Int
    let cursorColumn: Int
    let glyphs: [Glyph]

    init(vt: OpaquePointer?, visibleRows: Int, scrollOffset: Int) {
        let span = PageSwitchTrace.begin("AXProjection"); defer { span.end() }
        guard let vt, visibleRows > 0 else {
            generation = 0
            text = ""; lines = []; glyphs = []; firstRow = 0; columns = 0
            cursorRow = 0; cursorColumn = 0
            return
        }
        hb_vt_lock(vt)
        generation = hb_vt_generation(vt)
        var rows: Int32 = 0, cols: Int32 = 0
        hb_vt_size(vt, &rows, &cols)
        var cr: Int32 = 0, cc: Int32 = 0, shape: Int32 = 0
        var visible = false, blink = false
        hb_vt_cursor(vt, &cr, &cc, &visible, &blink, &shape)
        cursorRow = Int(cr); cursorColumn = Int(cc)
        columns = Int(cols)
        firstRow = -min(max(0, scrollOffset), Int(hb_vt_scrollback_count(vt)))
        let count = min(Int(rows), visibleRows)
        // Only copy native cells under the VT lock. Unicode conversion and
        // range construction must not block the session's feed thread.
        var snapshot = [hb_cell](repeating: hb_cell(), count: count * columns)
        let first = Int32(firstRow)
        let copied = snapshot.withUnsafeMutableBufferPointer {
            hb_vt_copy_cells(vt, first, Int32(count), cols, $0.baseAddress, $0.count)
        }
        let wraps = (0..<count).map { hb_vt_line_wrapped(vt, first + Int32($0)) }
        hb_vt_unlock(vt)
        var result = "", ranges: [NSRange] = [], cells: [Glyph] = []
        var resultLength = 0
        for row in firstRow..<(firstRow + count) {
            let start = resultLength
            var line = "", rowGlyphs: [Glyph] = []
            var lineLength = 0
            var column = 0
            while column < Int(cols) {
                guard copied else { break }
                let index = (row - firstRow) * columns + column
                let cell = snapshot[index]
                guard cell.width != 0 else { column += 1; continue }
                let span = Int(cell.tab_span)
                let tab = span > 0 && column + span <= columns &&
                    snapshot[index..<(index + span)].allSatisfy { $0.width == 1 && $0.chars.0 == 0 }
                let width = tab ? span : Int(cell.width)
                let characters = (cell.chars.0, cell.chars.1, cell.chars.2,
                                  cell.chars.3, cell.chars.4, cell.chars.5)
                // Concealed output is also hidden from assistive clients.
                let hidden = cell.attrs & UInt16(HB_ATTR_CONCEAL) != 0
                var value = hidden ? String(repeating: " ", count: width) : ""
                if !hidden {
                    for cp in [characters.0, characters.1, characters.2, characters.3, characters.4, characters.5] where cp != 0 {
                        if let scalar = UnicodeScalar(cp) { value.unicodeScalars.append(scalar) }
                    }
                }
                let content = tab ? "\t" : (value.isEmpty ? " " : value)
                rowGlyphs.append(Glyph(range: NSRange(location: start + lineLength,
                                                      length: content.utf16.count),
                                       row: row, column: column, width: width))
                line += content
                lineLength += content.utf16.count
                column += tab ? span : 1
            }
            while line.last == " " { line.removeLast(); lineLength -= 1 }
            let end = start + lineLength
            for var glyph in rowGlyphs where glyph.range.location < end {
                glyph.range.length = min(glyph.range.length, end - glyph.range.location)
                cells.append(glyph)
            }
            result += line
            resultLength += lineLength
            if row < firstRow + count - 1 && !wraps[row - firstRow] {
                result += "\n"; resultLength += 1
            }
            ranges.append(NSRange(location: start, length: resultLength - start))
        }
        text = result; lines = ranges; glyphs = cells
    }

    var length: Int { text.utf16.count }
    func valid(_ range: NSRange) -> Bool {
        range.location != NSNotFound && range.location >= 0 && range.length >= 0 &&
            range.location <= length && range.length <= length - range.location
    }
    func substring(_ range: NSRange) -> String? {
        guard valid(range) else { return nil }
        return (text as NSString).substring(with: range)
    }
    func line(for index: Int) -> Int {
        guard index >= 0, index <= length, !lines.isEmpty else { return NSNotFound }
        return lines.lastIndex { $0.location <= index } ?? 0
    }
    func range(forLine line: Int) -> NSRange {
        lines.indices.contains(line) ? lines[line] : NSRange(location: NSNotFound, length: 0)
    }
    func offset(row: Int, column: Int) -> Int? {
        let index = row - firstRow
        guard lines.indices.contains(index) else { return nil }
        let line = lines[index]
        if let glyph = glyphs.first(where: { $0.row == row && column < $0.column + $0.width }) {
            return glyph.range.location
        }
        // Do not put the caret after a line's newline.
        let newline = line.length > 0 && (text as NSString).character(at: NSMaxRange(line) - 1) == 10 ? 1 : 0
        return line.location + line.length - newline
    }
    func position(at index: Int) -> (row: Int, column: Int, width: Int)? {
        guard index >= 0, index <= length else { return nil }
        if let glyph = glyphs.first(where: { NSLocationInRange(index, $0.range) }) {
            return (glyph.row, glyph.column, glyph.width)
        }
        let row = line(for: index)
        guard lines.indices.contains(row) else { return nil }
        let column = glyphs.last(where: { $0.row == row + firstRow })
            .map { $0.column + $0.width } ?? 0
        return (row + firstRow, min(column, max(0, columns)), 1)
    }
}
