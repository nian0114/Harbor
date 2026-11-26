import Foundation
import CHarbor

/// Persist only an explicitly accepted host key. The handshake may continue
/// after this succeeds; a database failure must not become temporary trust.
public enum KnownHostTrust {
    public static func save(vault: OpaquePointer, line: String, fingerprint: String,
                            now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> hb_err {
        let fields = line.split(whereSeparator: { $0.isWhitespace })
        guard fields.count >= 3, !fields[0].contains(","),
              let key = Data(base64Encoded: String(fields[2])), !key.isEmpty else { return HB_ERR_INVALID }
        var host = String(fields[0])
        let type = String(fields[1])
        var port: Int64 = 22
        if host.hasPrefix("[") {
            guard let end = host.firstIndex(of: "]") else { return HB_ERR_INVALID }
            let suffix = host[host.index(after: end)...]
            guard suffix.hasPrefix(":"), let number = Int64(suffix.dropFirst()),
                  (1...65535).contains(number) else { return HB_ERR_INVALID }
            port = number; host = String(host[host.index(after: host.startIndex)..<end])
        } else if host.filter({ $0 == ":" }).count == 1, let colon = host.lastIndex(of: ":") {
            guard let number = Int64(host[host.index(after: colon)...]),
                  (1...65535).contains(number) else { return HB_ERR_INVALID }
            port = number; host = String(host[..<colon])
        }
        guard !host.isEmpty, !type.isEmpty else { return HB_ERR_INVALID }
        var objects: UnsafeMutablePointer<OpaquePointer?>?
        var count = 0
        let listed = hb_vault_list(vault, "known", &objects, &count)
        guard listed == HB_OK else { return listed }
        defer { hb_obj_list_free(objects, count) }
        let previous = (0..<count).compactMap { objects?[$0] }.first {
            hb_obj_get_str($0, "host").map { String(cString: $0) } == host &&
            hb_obj_get_int($0, "port", 22) == port &&
            hb_obj_get_str($0, "keytype").map { String(cString: $0) } == type
        }
        let candidate = previous.map { hb_obj_copy($0) } ?? hb_obj_new("known")
        guard let object = candidate else { return HB_ERR_NOMEM }
        defer { hb_obj_free(object) }
        hb_obj_set_str(object, "host", host); hb_obj_set_int(object, "port", port)
        hb_obj_set_str(object, "keytype", type); hb_obj_set_str(object, "key", String(fields[2]))
        hb_obj_set_str(object, "fingerprint", fingerprint.split(separator: " ").last.map(String.init) ?? fingerprint)
        hb_obj_set_int(object, "added", now); hb_obj_set_str(object, "line", line)
        return hb_vault_put(vault, object)
    }
}
