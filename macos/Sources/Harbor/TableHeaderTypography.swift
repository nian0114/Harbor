import AppKit
import CoreFoundation
import CoreText

/// The table header has its own text role, independent of form captions.
enum TableHeaderTypography {
    struct Line {
        let text: CTLine
        let size: NSSize
        let ascent: CGFloat
    }
    struct Layout {
        let lines: [Line]
        var size: NSSize {
            NSSize(width: lines.map { $0.size.width }.max() ?? 0,
                   height: lines.reduce(0) { $0+$1.size.height })
        }
        func draw(in rect: NSRect, flipped: Bool) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.setShouldSmoothFonts(false)
            let height = size.height
            var top: CGFloat = 0
            for line in lines {
                context.saveGState()
                context.textMatrix = .identity
                let baseline = flipped ? rect.midY-height/2+top+line.ascent
                    : rect.midY+height/2-top-line.ascent
                context.translateBy(x: rect.minX, y: baseline)
                if flipped { context.scaleBy(x: 1, y: -1) }
                CTLineDraw(line.text, context)
                context.restoreGState()
                top += line.size.height
            }
        }
    }
    static let font: NSFont = SystemFaceTypography.font(size: 12, weight: 600)
    static func text(_ title: String) -> NSAttributedString {
        vSystemText(title, font: font,
            fallbackFont: NSFont(name: "PingFangSC-Semibold", size: 12) ?? font)
    }
    static func size(_ title: String) -> NSSize {
        layout(title, width: .greatestFiniteMagnitude).size
    }
    static func layout(_ title: String, width: CGFloat, color: NSColor? = nil) -> Layout {
        // ICU line-break boundaries keep Latin words and parenthesized hashes
        // intact while permitting the normal CJK/whitespace opportunities.
        let value = title.isEmpty ? " " : title, string = value as NSString
        let attributed = NSMutableAttributedString(attributedString: text(value))
        if let color { attributed.addAttribute(.foregroundColor, value: color,
            range: NSRange(location: 0, length: attributed.length)) }
        let tokenizer = CFStringTokenizerCreate(kCFAllocatorDefault, value as CFString,
            CFRange(location: 0, length: string.length), kCFStringTokenizerUnitLineBreak, nil)
        var ends: [Int] = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer).rawValue != 0 {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            ends.append(range.location+range.length)
        }
        if ends.last != string.length { ends.append(string.length) }
        let strut = CTLineCreateWithAttributedString(NSAttributedString(string: " ", attributes: [.font: font]))
        var strutAscent: CGFloat = 0, strutDescent: CGFloat = 0
        CTLineGetTypographicBounds(strut, &strutAscent, &strutDescent, nil)
        let spaces = CharacterSet.whitespacesAndNewlines as NSCharacterSet
        func line(from start: Int, to end: Int) -> Line {
            var start = start, end = end
            while start < end, spaces.characterIsMember(string.character(at: start)) { start += 1 }
            while end > start, spaces.characterIsMember(string.character(at: end-1)) { end -= 1 }
            let value = start == end ? NSAttributedString(string: " ", attributes: [.font: font])
                : attributed.attributedSubstring(from: NSRange(location: start, length: end-start))
            let ctLine = CTLineCreateWithAttributedString(value)
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let advance = CTLineGetTypographicBounds(ctLine, &ascent, &descent, nil)
            ascent = max(strutAscent.rounded(), ascent.rounded())
            descent = max(strutDescent.rounded(), descent.rounded())
            return Line(text: ctLine,
                size: NSSize(width: title.isEmpty ? 0 : ceil(advance*64)/64, height: ascent+descent), ascent: ascent)
        }
        var start = 0, lines: [Line] = []
        while start < string.length {
            var chosenEnd = start, chosenLine: Line?
            for end in ends where end > start {
                let candidate = line(from: start, to: end)
                if chosenLine != nil, candidate.size.width > max(1, width) { break }
                chosenEnd = end; chosenLine = candidate
                if candidate.size.width > max(1, width) { break }
            }
            guard let chosenLine, chosenEnd > start else { break }
            lines.append(chosenLine); start = chosenEnd
        }
        return Layout(lines: lines)
    }
    static func height(for table: NSTableView, border: CGFloat = 0.5) -> CGFloat {
        let line = table.tableColumns.map {
            layout($0.headerCell.stringValue, width: max(1, $0.width-28)).size.height
        }.max() ?? size(" ").height
        return line + 22 + border
    }
}
