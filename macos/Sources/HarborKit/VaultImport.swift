import Foundation
import CoreFoundation
import CHarbor

public struct VaultImport {
    public enum Kind { case sshConfig, hosts, snippets, knownHosts }
    public enum Failure { case unreadable(String), invalidJSON, invalidFormat, invalidSSHConfig, persistence(hb_err) }
    public let kind: Kind
    public let filename: String
    public private(set) var created = 0
    public private(set) var jumps = 0
    public private(set) var skipped = 0
    public private(set) var warnings: [String] = []
    public private(set) var invalidRows: [Int] = []
    public private(set) var failure: Failure?

    public init(vault: OpaquePointer, kind: Kind, url: URL) {
        self.kind = kind; filename = url.lastPathComponent
        let text: String
        do {
            if kind == .sshConfig || kind == .knownHosts { text = "" }
            else { text = try String(contentsOf: url, encoding: .utf8) }
        }
        catch { failure = .unreadable(error.localizedDescription); return }
        var result = hb_import_result()
        defer { hb_import_result_free(&result) }
        let status: hb_err
        switch kind {
        case .sshConfig:
            var config = hb_sshcfg()
            defer { hb_sshcfg_free(&config) }
            guard hb_sshcfg_parse_file(url.path, &config) == HB_OK else { failure = .invalidSSHConfig; return }
            warnings = (0..<config.nwarn).compactMap { config.warnings?[$0].map { String(cString: $0) } }
            status = hb_hosts_import_sshcfg(vault, &config, &result)
        case .knownHosts:
            // Keep core's ordinary-file/8MiB validation, rather than importing
            // the text through a path that bypasses those limits.
            status = hb_known_import_file(vault, url.path, &result)
        case .hosts, .snippets:
            let json: Any
            do { json = try JSONSerialization.jsonObject(with: Data(text.utf8)) }
            catch { failure = .invalidJSON; return }
            if kind == .hosts {
                guard json is [Any] || (json as? [String: Any])?["hosts"] is [Any] else { failure = .invalidFormat; return }
                status = hb_hosts_import_json(vault, text, &result)
            } else {
                let array: [Any]
                if let values = json as? [Any] { array = values }
                else if let value = json as? [String: Any] { array = [value] }
                else { failure = .invalidFormat; return }
                for (index, value) in array.enumerated() {
                    guard let item = value as? [String: Any],
                          let title = item["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          let body = item["body"] as? String, !body.isEmpty,
                          item["scope"] == nil || item["scope"] is String,
                          item["run"].map({ CFGetTypeID($0 as CFTypeRef) == CFBooleanGetTypeID() }) ?? true else {
                        skipped += 1; invalidRows.append(index + 1); continue
                    }
                    let normalized: [String: Any] = ["title": title, "body": body,
                        "scope": item["scope"] ?? "global", "run": item["run"] ?? false]
                    guard let data = try? JSONSerialization.data(withJSONObject: [normalized]),
                          let one = String(data: data, encoding: .utf8) else { failure = .invalidFormat; return }
                    var imported = 0
                    let code = hb_vault_import_json(vault, "snippet", one, &imported)
                    // The core importer can return OK after rejecting writes.
                    // A validated single object must actually be persisted.
                    guard code == HB_OK, imported == 1 else {
                        failure = .persistence(code == HB_OK ? HB_ERR_DB : code); return
                    }
                    created += imported
                }
                return
            }
        }
        created = Int(result.created); jumps = Int(result.jumps_created); skipped = Int(result.skipped)
        warnings += (0..<result.nwarn).compactMap { result.warnings?[$0].map { String(cString: $0) } }
        if status != HB_OK {
            failure = status == HB_ERR_IO ? .unreadable(String(cString: hb_strerror(status))) : .persistence(status)
        }
    }
}
