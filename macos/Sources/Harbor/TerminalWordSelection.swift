import Foundation
import NaturalLanguage

/// Word boundaries use VT columns, including CJK/emoji continuation cells.
/// Natural-language segmentation is local; technical tokens retain punctuation.
final class TerminalWordSelection {
    struct Cell { let column: Int; let width: Int; let text: String }
    private struct Entry { let cell: Cell; let range: NSRange }
    private let entries: [Entry]
    private let text: String
    private let tokenizer: NLTokenizer

    init(cells: [Cell]) {
        var value = "", mapped: [Entry] = []
        for cell in cells where cell.width > 0 {
            let content = cell.text.isEmpty ? " " : cell.text
            mapped.append(Entry(cell:cell,range:NSRange(location:value.utf16.count,length:content.utf16.count)))
            value += content
        }
        entries = mapped; text = value
        tokenizer = NLTokenizer(unit:.word);tokenizer.string = value
        // Chinese terminal prose commonly mixes Latin product names and Han.
        if value.unicodeScalars.contains(where:Self.isHan) { tokenizer.setLanguage(.simplifiedChinese) }
    }

    func columns(at column: Int) -> Range<Int> {
        guard let index = entries.firstIndex(where: { column >= $0.cell.column && column < $0.cell.column+$0.cell.width }) else {
            return max(0,column)..<(max(0,column)+1)
        }
        let entry = entries[index]
        func whitespace(_ entry: Entry) -> Bool { entry.cell.text.unicodeScalars.allSatisfy { $0.properties.isWhitespace } }
        func separator(_ entry: Entry) -> Bool {
            whitespace(entry) || entry.cell.text.unicodeScalars.contains {
                $0.value > 127 && CharacterSet.punctuationCharacters.contains($0)
            }
        }
        func span(_ lower: Int, _ upper: Int) -> Range<Int> {
            entries[lower].cell.column..<(entries[upper].cell.column+entries[upper].cell.width)
        }
        var lower = index, upper = index
        if whitespace(entry) {
            while lower > 0 && whitespace(entries[lower-1]) { lower -= 1 }
            while upper+1 < entries.count && whitespace(entries[upper+1]) { upper += 1 }
            return span(lower,upper)
        }
        if separator(entry) { return span(index,index) }
        while lower > 0 && !separator(entries[lower-1]) { lower -= 1 }
        while upper+1 < entries.count && !separator(entries[upper+1]) { upper += 1 }
        let range = NSRange(location:entries[lower].range.location,
                            length:NSMaxRange(entries[upper].range)-entries[lower].range.location)
        let token = (text as NSString).substring(with:range)
        let hasCJK = token.unicodeScalars.contains { Self.isHan($0) || (0x3040...0x30ff).contains($0.value) || (0xac00...0xd7af).contains($0.value) }
        let technical = token.contains("/") || token.contains("\\") || token.contains("@") ||
            token.range(of:"\\.[A-Za-z0-9]{1,12}$",options:.regularExpression) != nil ||
            (token.contains("_") && token.unicodeScalars.contains { $0.isASCII && CharacterSet.letters.contains($0) })
        if technical || (!hasCJK && !entry.cell.text.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation })) {
            return span(lower,upper)
        }
        guard let stringIndex = Range(entry.range,in:text)?.lowerBound else { return span(index,index) }
        let word = NSRange(tokenizer.tokenRange(at:stringIndex),in:text)
        let selected = entries.enumerated().filter { NSIntersectionRange($0.element.range,word).length > 0 }
        guard let first = selected.first?.offset, let last = selected.last?.offset,
              first <= index, index <= last else { return span(index,index) }
        return span(max(lower,first),min(upper,last))
    }

    private static func isHan(_ scalar: UnicodeScalar) -> Bool {
        (0x3400...0x9fff).contains(scalar.value) || (0x20000...0x323af).contains(scalar.value)
    }
}
