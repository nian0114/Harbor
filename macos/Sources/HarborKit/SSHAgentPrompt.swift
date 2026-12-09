import Foundation

public enum SSHAgentPrompt {
    /// OpenSSH appends the real fingerprint after its untrusted key comment.
    /// Use the last complete fingerprint line, never a substring in that name.
    public static func fingerprint(in prompt: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern:#"(?m)^Key fingerprint (SHA256:[A-Za-z0-9+/]{43})\.?\s*$"#),
              let match = expression.matches(in:prompt,range:NSRange(prompt.startIndex...,in:prompt)).last,
              let range = Range(match.range(at:1),in:prompt) else { return nil }
        return String(prompt[range])
    }
}
