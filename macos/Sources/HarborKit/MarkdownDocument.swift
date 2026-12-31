import Foundation

/// A bounded, inert Markdown document. HTML and images remain text: native
/// readers never run scripts, load remote assets or mutate the terminal VT.
public struct MarkdownDocument: Equatable {
    public static let maximumBytes = 256*1024
    public enum Block: Equatable {
        case heading(Int,String), paragraph(String), quote(String), list(String)
        case task(checked: Bool, text: String)
        case code(language:String,source:String), table([[String]]), rule
    }
    public let source: String
    public let blocks: [Block]
    public init?(_ source:String) {
        guard source.utf8.count <= Self.maximumBytes,!source.contains("\0") else { return nil }
        self.source = source
        var result:[Block] = [],paragraph:[String] = []
        let lines = source.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n"); var i = 0
        func flush() { if !paragraph.isEmpty { result.append(.paragraph(paragraph.joined(separator:"\n"))); paragraph = [] } }
        func cells(_ line:String) -> [String] {
            var text = line.trimmingCharacters(in:.whitespaces)
            if text.hasPrefix("|") { text.removeFirst() }; if text.hasSuffix("|") { text.removeLast() }
            return text.components(separatedBy:"|").map { $0.trimmingCharacters(in:.whitespaces) }
        }
        while i < lines.count {
            let line = lines[i],trim = line.trimmingCharacters(in:.whitespaces)
            if trim.hasPrefix("```") || trim.hasPrefix("~~~") {
                flush(); let fence = String(trim.prefix(3)),language = String(trim.dropFirst(3)).trimmingCharacters(in:.whitespaces)
                var code:[String] = []; i += 1
                while i < lines.count,!lines[i].trimmingCharacters(in:.whitespaces).hasPrefix(fence) { code.append(lines[i]); i += 1 }
                result.append(.code(language:language,source:code.joined(separator:"\n")))
                i += 1
                continue
            }
            if line.contains("|"),i+1 < lines.count {
                let separator = cells(lines[i+1])
                if separator.count >= 2,separator.allSatisfy({ $0.replacingOccurrences(of:":",with:"").count >= 3 && $0.allSatisfy { $0 == "-" || $0 == ":" } }) {
                    flush(); var rows = [cells(line)]; i += 2
                    while i < lines.count,lines[i].contains("|"),!lines[i].trimmingCharacters(in:.whitespaces).isEmpty {
                        rows.append(cells(lines[i])); i += 1
                    }
                    result.append(.table(rows)); continue
                }
            }
            if trim.isEmpty { flush() }
            else if ["---","***","___"].contains(trim) { flush(); result.append(.rule) }
            else if trim.hasPrefix("#"),let space = trim.firstIndex(of:" "),(1...6).contains(trim.distance(from:trim.startIndex,to:space)),trim[..<space].allSatisfy({ $0 == "#" }) {
                flush(); result.append(.heading(trim.distance(from:trim.startIndex,to:space),String(trim[trim.index(after:space)...])))
            } else if trim.hasPrefix(">") {
                flush()
                var quote: [String] = []
                while i < lines.count {
                    let next = lines[i].drop(while: { $0.isWhitespace })
                    guard next.first == ">" else { break }
                    quote.append(String(next.dropFirst(next.hasPrefix("> ") ? 2 : 1)))
                    i += 1
                }
                result.append(.quote(quote.joined(separator:"\n")))
                continue
            } else if let marker = trim.range(of:#"^[-*+]\s+\[[ xX]\]\s+"#,options:.regularExpression) {
                flush()
                let checked = trim[marker].contains("x") || trim[marker].contains("X")
                result.append(.task(checked:checked,text:String(trim[marker.upperBound...])))
            } else if trim.range(of:#"^(?:[-*+] |[0-9]+[.)] )"#,options:.regularExpression) != nil {
                flush(); result.append(.list(line))
            } else { paragraph.append(line) }
            i += 1
        }
        flush(); blocks = result
    }
    public static func looksLikeMarkdown(_ source:String) -> Bool {
        guard let document = Self(source) else { return false }
        var headings = 0,lists = 0,fences = 0,quotes = 0,tables = 0
        for block in document.blocks {
            switch block {
            case .heading: headings += 1
            case .list, .task: lists += 1
            case .code: fences += 1
            case .quote: quotes += 1
            case .table: tables += 1
            default: break
            }
        }
        return headings >= 2 || (headings > 0 && lists+fences+quotes+tables > 0) || fences > 0 || tables > 0
    }
    /// Shell tokenization for a read-only path hint, never command execution.
    /// Expansion/control operators are rejected rather than interpreted.
    public static func commandPath(_ command:String) -> String? {
        var words:[String] = [],word = "",quote:Character?,escaped = false
        for char in command {
            if escaped { word.append(char); escaped = false; continue }
            if char == "\\",quote != "'" { escaped = true; continue }
            if let q = quote { if char == q { quote = nil } else { word.append(char) }; continue }
            if char == "'" || char == "\"" { quote = char; continue }
            if char.isWhitespace { if !word.isEmpty { words.append(word); word = "" }; continue }
            if ";|&<>`$()".contains(char) { return nil }
            word.append(char)
        }
        guard quote == nil,!escaped else { return nil }
        if !word.isEmpty { words.append(word) }
        guard let command = words.first,["cat","head","less","more","bat"].contains(URL(fileURLWithPath:command).lastPathComponent) else { return nil }
        return words.dropFirst().first { isMarkdownPath($0) && !$0.hasPrefix("-") }
    }
    // SFTP starts in the login directory. Preserve .. for remote symlinks.
    public static func remotePath(_ path:String,directory:String?,prompt:String) -> String? {
        if path.hasPrefix("/") { return path }
        if path.hasPrefix("~/") { return "." + path.dropFirst() }
        if let directory,directory.hasPrefix("/") {
            return (directory as NSString).appendingPathComponent(path)
        }
        let pattern = #"^(?:\([^)]*\)\s+)*(?:[^\s:]+:)?(/.*?|~(?:/.*?)?)\s*[$#%❯]\s*$"#
        guard let match = try? NSRegularExpression(pattern:pattern).firstMatch(in:prompt,range:NSRange(prompt.startIndex...,in:prompt)),
              let range = Range(match.range(at:1),in:prompt) else { return nil }
        let base = String(prompt[range])
        let cwd = base.hasPrefix("~") ? "." + base.dropFirst() : base
        return (cwd as NSString).appendingPathComponent(path)
    }
    public static func isMarkdownPath(_ path:String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ["md","markdown","mdown"].contains(ext) && path.utf8.count <= 4096 && path.rangeOfCharacter(from:.controlCharacters) == nil
    }
}
