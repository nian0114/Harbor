import Foundation
import CHarbor

/// An immutable snapshot: the receipt describes the bytes actually written,
/// independently of a page's current search, selection, or lifetime.
public struct VaultExport {
    public enum Kind { case hosts, snippets, forwards, publicKeys, knownHosts, logsCSV, logsJSON }
    public enum Failure: Error { case core(hb_err), invalidPayload }
    public let kind: Kind
    public let filename: String
    public let text: String
    public let count: Int

    public init(vault: OpaquePointer, kind: Kind) throws {
        self.kind = kind
        if kind == .publicKeys {
            filename = "harbor_pubkeys.txt"
            var objects: UnsafeMutablePointer<OpaquePointer?>?
            var n = 0
            let result = hb_vault_list(vault, "key", &objects, &n)
            guard result == HB_OK else { throw Failure.core(result) }
            defer { hb_obj_list_free(objects, n) }
            var lines: [String] = []
            for index in 0..<n {
                guard let object = objects?[index], let pointer = hb_obj_get_str(object, "public") else { continue }
                let publicKey = String(cString: pointer).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !publicKey.isEmpty else { continue }
                let name = hb_obj_get_str(object, "name").map { String(cString: $0) } ?? ""
                let comment = name.components(separatedBy: .newlines).joined(separator: " ")
                lines.append("# \(comment)\n\(publicKey)")
            }
            count = lines.count
            text = lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
            return
        }
        var output: UnsafeMutablePointer<CChar>?
        let result: hb_err
        switch kind {
        case .hosts: filename = "harbor-hosts.json"; result = hb_hosts_export_json(vault, &output)
        case .snippets: filename = "harbor-snippets.json"; result = hb_vault_export_json(vault, "snippet", &output)
        case .forwards: filename = "harbor-forwards.json"; result = hb_vault_export_json(vault, "forward", &output)
        case .knownHosts: filename = "known_hosts"; result = hb_known_export_text(vault, &output)
        case .logsCSV: filename = "harbor-logs.csv"; result = hb_vault_log_export_csv(vault, &output)
        case .logsJSON: filename = "harbor-logs.json"; result = hb_vault_log_export_json(vault, &output)
        case .publicKeys: preconditionFailure("handled above")
        }
        defer { free(output) }
        guard result == HB_OK else { throw Failure.core(result) }
        guard let output else { throw Failure.invalidPayload }
        text = String(cString: output)
        switch kind {
        case .knownHosts:
            count = text.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.count
        case .logsCSV:
            // RFC4180 fields may contain newlines and doubled quotation marks.
            // Count records in the actual output, not visible rows or LF bytes.
            var quoted = false, records = 0
            for byte in text.utf8 {
                if byte == 34 { quoted.toggle() }
                else if byte == 10 && !quoted { records += 1 }
            }
            count = max(0, records - 1)
        default:
            let json = try JSONSerialization.jsonObject(with: Data(text.utf8))
            let array = kind == .hosts ? (json as? [String: Any])?["hosts"] as? [Any] : json as? [Any]
            guard let array else { throw Failure.invalidPayload }
            count = array.count
        }
    }
}
