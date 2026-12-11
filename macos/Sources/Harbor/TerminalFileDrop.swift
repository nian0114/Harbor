import AppKit

enum TerminalFileDrop {
    /// Use the ordinary bracketed-paste path so foreground TUIs such as Codex
    /// receive file paths just as they do when dropped into Terminal.app.
    static func text(from pasteboard: NSPasteboard, filenamesOnly: Bool = false) -> String? {
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return nil }
        let paths = urls.map { filenamesOnly ? $0.lastPathComponent : $0.path }
        // Control characters can become terminal commands outside paste mode.
        guard paths.allSatisfy({ !$0.isEmpty && $0.rangeOfCharacter(from: .controlCharacters) == nil }) else { return nil }
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-")
        return paths.map { path in
            path.rangeOfCharacter(from: plain.inverted) == nil
                ? path : "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined(separator: " ") + " "
    }
}
