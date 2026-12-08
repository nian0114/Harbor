import Foundation
import CHarbor

/// A successful shell connection runs its saved startup action once. Repaints
/// and delayed handoff callbacks cannot send it twice to the same session.
final class StartupSnippet {
    private var lastSession: UUID?

    func send(hostID: String?, session: Session?, in vault: OpaquePointer?, deliver: (String) -> Void) {
        guard let session, session.alive, lastSession != session.inputIdentity else { return }
        lastSession = session.inputIdentity
        guard let vault, let hostID else { return }
        var object: OpaquePointer?
        guard hb_vault_get(vault, hostID, &object) == HB_OK, let host = object else { return }
        defer { hb_obj_free(host) }
        guard !hb_obj_tombstone(host), hb_obj_type(host).str == "host" else { return }
        let id = hb_obj_get_str(host, "startup_snippet").map { String(cString: $0) }
            ?? hb_obj_get_str(host, "snippet").str
        guard !id.isEmpty else { return }
        var snippetObject: OpaquePointer?
        guard hb_vault_get(vault, id, &snippetObject) == HB_OK, let snippet = snippetObject else { return }
        defer { hb_obj_free(snippet) }
        guard !hb_obj_tombstone(snippet), hb_obj_type(snippet).str == "snippet" else { return }
        deliver(id)
    }
}
