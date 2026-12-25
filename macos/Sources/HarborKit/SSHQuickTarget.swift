import Foundation
import CHarbor

/// A connection address, not a shell command. Missing users stay missing until
/// onboarding collects them; never silently substitute the local account.
public struct SSHQuickTarget: Equatable {
    public let address: String
    public var user: String
    public let port: Int
    public static func normalized(_ raw: String) -> (target: String, prefixed: Bool) {
        let text = String(raw.drop(while: { $0.isWhitespace }))
        let prefix = text.prefix(3).lowercased() == "ssh" && text.dropFirst(3).first?.isWhitespace == true
        let target = (prefix ? String(text.dropFirst(3)) : text).trimmingCharacters(in:.whitespacesAndNewlines)
        let parts = target.split { $0 == " " || $0 == "\t" }
        if prefix, parts.count == 3, parts[1] == "-p",
           parts[2].utf8.allSatisfy({ (48...57).contains($0) }),
           let port = UInt16(parts[2]), port > 0,
           let host = parts[0].split(separator:"@").last,
           !host.contains(":") || host.hasSuffix("]") {
            return ("\(parts[0]):\(port)", true)
        }
        return (target, prefix)
    }
    public init?(_ raw: String) {
        let query = Self.normalized(raw).target
        guard !query.isEmpty, !query.unicodeScalars.contains(where: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }), query.filter({ $0 == "@" }).count <= 1 else { return nil }
        var user: UnsafeMutablePointer<CChar>?, host: UnsafeMutablePointer<CChar>?
        var port: Int32 = 0
        defer { free(user); free(host) }
        guard hb_ssh_parse_target(query,&user,&host,&port) == HB_OK, let host else { return nil }
        let address = String(cString:host)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn:".-_:%"))
        guard !address.isEmpty, address.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        let part = query.split(separator:"@",omittingEmptySubsequences:false).last.map(String.init) ?? query
        let explicitPort = part.hasPrefix("[") ? part.contains("]:") : part.filter({ $0 == ":" }).count == 1
        guard !explicitPort || port > 0 else { return nil }
        let account = user.map { String(cString:$0) } ?? ""
        // Quick targets also become tab titles and recovery addresses.
        guard !account.contains(":") else { return nil }
        self.address = address; self.user = account
        self.port = port > 0 ? Int(port) : 22
    }
    public var canonical: String {
        (user.isEmpty ? "" : user+"@") + (address.contains(":") ? "["+address+"]" : address) + ":\(port)"
    }
    public var host: HostRec {
        var record = HostRec(id: "")
        record.name = address; record.address = address; record.port = port
        record.user = user; record.auth = "password"
        return record
    }
}
