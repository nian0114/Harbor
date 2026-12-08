import Foundation

public struct TerminalCompletionInput {
    public private(set) var prefix=""
    public private(set) var known=true
    private var dismissed:String?
    public init() {}
    public mutating func reset() { prefix="";known=true;dismissed=nil }
    public mutating func invalidate() { prefix="";known=false;dismissed=nil }
    public mutating func insert(_ text:String) {
        guard known else { return }
        guard !text.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }),
              prefix.utf8.count+text.utf8.count <= 2048 else { invalidate();return }
        prefix += text;dismissed=nil
    }
    public mutating func backspace() { if known,!prefix.isEmpty { prefix.removeLast();dismissed=nil } }
    public mutating func dismiss() { dismissed=prefix }
    public func suggestion(history:[String],commands:[String]) -> String? {
        guard known,prefix.count >= 2,prefix.first?.isWhitespace == false,dismissed != prefix else { return nil }
        let words=prefix.contains(where:\.isWhitespace) ? [] : commands
        return (history+words).first { candidate in
            candidate.hasPrefix(prefix) && candidate.count > prefix.count && candidate.utf8.count <= 8192
                && !candidate.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f })
        }.map { String($0.dropFirst(prefix.count)) }
    }
    public static func commandNames(_ text:String) -> [String] {
        Array(Set(text.split(separator:"\n").map(String.init).filter { name in
            !name.isEmpty && name.utf8.count <= 128 && name.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,46,43,95].contains($0)
            }
        })).sorted()
    }
}
