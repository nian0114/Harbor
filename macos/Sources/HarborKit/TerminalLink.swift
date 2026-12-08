import Foundation

public enum TerminalLink {
    public static func url(_ value:String) -> URL? {
        guard !value.isEmpty,value.utf8.count <= 8192,
              !value.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7f }),
              let parts=URLComponents(string:value),let scheme=parts.scheme?.lowercased(),
              ["http","https","mailto"].contains(scheme),let url=parts.url else { return nil }
        if scheme != "mailto",parts.host?.isEmpty != false { return nil }
        if scheme == "mailto",parts.path.isEmpty { return nil }
        return url
    }
}
