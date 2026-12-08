import Foundation
import CHarbor

/// A successful shell connection runs its saved startup action once. Repaints
/// and delayed handoff callbacks cannot send it twice to the same session.
final class StartupSnippet {
    private var lastSession: UUID?

    static func reference(in host: OpaquePointer, vault: OpaquePointer) -> String {
        if let canonical = hb_obj_get_str(host, "startup_snippet") { return String(cString: canonical) }
        let legacy = hb_obj_get_str(host, "snippet").str
        guard !legacy.isEmpty else { return "" }
        var object: OpaquePointer?
        if hb_vault_get(vault, legacy, &object) == HB_OK, let object {
            defer { hb_obj_free(object) }
            if !hb_obj_tombstone(object), hb_obj_type(object).str == "snippet" { return legacy }
        }
        // Earlier macOS forms stored a title. Recover only a unique match;
        // ambiguous or missing titles remain visible for explicit reselection.
        var objects: UnsafeMutablePointer<OpaquePointer?>?, count = 0
        guard hb_vault_list(vault, "snippet", &objects, &count) == HB_OK else { return legacy }
        defer { free(objects) }
        var matches: [String] = []
        for index in 0..<count {
            guard let object = objects?[index] else { continue }
            if hb_obj_get_str(object, "title").str == legacy { matches.append(hb_obj_id(object).str) }
            hb_obj_free(object)
        }
        return matches.count == 1 ? matches[0] : legacy
    }

    func send(hostID: String?, session: Session?, in vault: OpaquePointer?, deliver: (String) -> Void) {
        guard let session, session.alive, lastSession != session.inputIdentity else { return }
        lastSession = session.inputIdentity
        guard let vault, let hostID else { return }
        var object: OpaquePointer?
        guard hb_vault_get(vault, hostID, &object) == HB_OK, let host = object else { return }
        defer { hb_obj_free(host) }
        guard !hb_obj_tombstone(host), hb_obj_type(host).str == "host" else { return }
        let id = Self.reference(in: host, vault: vault)
        guard !id.isEmpty else { return }
        var snippetObject: OpaquePointer?
        guard hb_vault_get(vault, id, &snippetObject) == HB_OK, let snippet = snippetObject else { return }
        defer { hb_obj_free(snippet) }
        guard !hb_obj_tombstone(snippet), hb_obj_type(snippet).str == "snippet" else { return }
        deliver(id)
    }
}
