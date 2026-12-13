import Foundation

struct RemoteAppListing {
    let id, name, path: String
    let alias: String?
    let icon: RemoteAppIcon?

    func matches(_ query: String) -> Bool {
        query.isEmpty || [name,path,alias ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

struct RemoteAppCatalogInbox {
    var waiting = false
    private(set) var refreshFailed = false
    private(set) var entries = [RemoteAppListing]()
    var aliases: [String] { entries.compactMap(\.alias) }

    mutating func receive(_ text: String) {
        guard waiting else { return }
        waiting = false
        guard let items = RemoteAppCatalog.listings(text) else {
            refreshFailed = true
            return
        }
        refreshFailed = false
        entries = items
    }
}

enum RemoteAppCatalog {
    private struct Record: Decodable {
        let id, name, path: String
        let alias: String?
        let icon: Data?
    }

    static func listings(_ text: String) -> [RemoteAppListing]? {
        let prefix = "HarborRemoteApps/2 "
        if !text.hasPrefix(prefix) {
            return decode(text)?.map { RemoteAppListing(id:$0.lowercased(),name:$0,path:"",alias:$0,icon:nil) }
        }
        guard text.utf8.count <= 8*1024*1024,
              let data = Data(base64Encoded:String(text.dropFirst(prefix.count))),
              let records = try? JSONDecoder().decode([Record].self,from:data),
              (1...256).contains(records.count) else { return nil }
        var items = [RemoteAppListing]()
        var ids = Set<String>(), aliases = Set<String>()
        for record in records {
            guard record.id.utf8.count == 64, record.id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  (1...255).contains(record.name.utf8.count), record.path.utf8.count <= 4096,
                  record.name.rangeOfCharacter(from:.controlCharacters) == nil,
                  record.path.rangeOfCharacter(from:.controlCharacters) == nil,
                  record.alias != nil || !record.path.isEmpty else { return nil }
            if let alias = record.alias, !validAlias(alias) { return nil }
            guard !ids.contains(record.id) else { continue }
            if let alias = record.alias, !aliases.insert(alias.lowercased()).inserted { continue }
            ids.insert(record.id)
            let icon = record.icon.flatMap(RemoteAppIcon.init(png:))
            guard record.icon == nil || icon != nil else { return nil }
            items.append(.init(id:record.id,name:record.name,path:record.path,alias:record.alias,icon:icon))
        }
        return items
    }

    private static func validAlias(_ name: String) -> Bool {
        (1...255).contains(name.utf8.count) &&
        name.trimmingCharacters(in:.whitespacesAndNewlines) == name &&
        name.rangeOfCharacter(from:CharacterSet(charactersIn:"\\/:|").union(.controlCharacters)) == nil
    }

    static func decode(_ text: String) -> [String]? {
        let prefix = "HarborRemoteApps/1 "
        guard text.utf8.count <= 262144, text.hasPrefix(prefix),
              let data = Data(base64Encoded:String(text.dropFirst(prefix.count)).trimmingCharacters(in:.newlines)),
              let aliases = try? JSONDecoder().decode([String].self,from:data),
              (1...256).contains(aliases.count) else { return nil }
        var seen = Set<String>()
        for name in aliases {
            guard validAlias(name), seen.insert(name.lowercased()).inserted else { return nil }
        }
        return aliases
    }
}
