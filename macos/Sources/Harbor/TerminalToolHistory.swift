import Foundation
import Darwin

final class TerminalToolHistory {
    static let changed = Notification.Name("Harbor.TerminalToolHistory")
    private(set) var current: [String] = []
    private(set) var bash: [String] = []
    private(set) var zsh: [String] = []
    private(set) var allowed = false
    private(set) var loading = false
    private(set) var failed = false
    private var generation: Int32 = 0

    private func notify() { NotificationCenter.default.post(name: Self.changed, object: self) }
    func record(_ command: String) {
        guard Self.valid(command) else { return }
        current.append(command)
        if current.count > 200 { current.removeFirst() }
        notify()
    }
    func begin() -> Int32 {
        generation += 1
        allowed = true; loading = true; failed = false
        notify()
        return generation
    }
    func revoke() {
        allowed = false; loading = false; failed = false
        bash = []; zsh = []
        notify()
    }
    func reset() { current = []; revoke() }
    func complete(_ request: Int32, _ first: String?, _ second: String?) {
        guard allowed, loading, request == generation else { return }
        loading = false
        failed = first == nil && second == nil
        bash = Self.parse(first ?? "", extended:false)
        zsh = Self.parse(second ?? "", extended:true)
        notify()
    }
    private static func valid(_ command: String) -> Bool {
        !command.isEmpty && command.utf8.count <= 4096 &&
        command.rangeOfCharacter(from:.controlCharacters) == nil
    }
    static func parse(_ text: String, extended: Bool) -> [String] {
        var result: [String] = []
        var continued = text.utf8.count >= 32768
        for part in text.split(separator:"\n") {
            var line = String(part)
            let skip = continued
            continued = line.hasSuffix("\\")
            if skip || continued || line.hasPrefix(" ") { continue }
            if extended, line.hasPrefix(": "), let end = line.firstIndex(of:";"),
               line[..<end].range(of:"^: [0-9]+:[0-9]+$",options:.regularExpression) != nil {
                line = String(line[line.index(after:end)...])
            }
            if line.first == "#" && line.dropFirst().allSatisfy(\.isNumber) { continue }
            if valid(line) { result.append(line) }
        }
        return Array(result.suffix(200))
    }
    func readLocal(request: Int32) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let first = Self.tail(home.appendingPathComponent(".bash_history"))
            let second = Self.tail(home.appendingPathComponent(".zsh_history"))
            DispatchQueue.main.async { self?.complete(request, first, second) }
        }
    }
    static func tail(_ url: URL) -> String? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        var bytes = [UInt8](repeating:0,count:32768)
        let count = pread(fd,&bytes,32768,max(0,info.st_size-32768))
        guard count >= 0 else { return nil }
        return String(decoding:bytes.prefix(count),as:UTF8.self)
    }
}
