import Foundation

struct RemoteAppCatalogInbox {
    var waiting = false
    private(set) var aliases = [String]()

    mutating func receive(_ text: String) {
        guard waiting else { return }
        waiting = false
        aliases = RemoteAppCatalog.decode(text) ?? []
    }
}

enum RemoteAppCatalog {
    static func decode(_ text: String) -> [String]? {
        let prefix = "HarborRemoteApps/1 "
        guard text.utf8.count <= 262144, text.hasPrefix(prefix),
              let data = Data(base64Encoded:String(text.dropFirst(prefix.count)).trimmingCharacters(in:.newlines)),
              let aliases = try? JSONDecoder().decode([String].self,from:data),
              (1...256).contains(aliases.count) else { return nil }
        var seen = Set<String>()
        for name in aliases {
            guard (1...255).contains(name.utf8.count),
                  name.trimmingCharacters(in:.whitespacesAndNewlines) == name,
                  name.rangeOfCharacter(from:CharacterSet(charactersIn:"\\/:|").union(.controlCharacters)) == nil,
                  seen.insert(name.lowercased()).inserted else { return nil }
        }
        return aliases
    }
}
