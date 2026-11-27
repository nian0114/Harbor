import Foundation
import CHarbor
import HarborKit

enum SnippetWrite {
    /// Read a fresh object at commit time, never an editor's borrowed list pointer.
    static func save(in vault: OpaquePointer?, id: String?, title: String, body: String,
                     scope: String, run: Bool) -> Bool {
        guard let vault else { return false }
        var object: OpaquePointer?
        if let id {
            guard hb_vault_get(vault, id, &object) == HB_OK else { return false }
        } else { object = hb_obj_new("snippet") }
        guard let object else { return false }
        defer { hb_obj_free(object) }
        guard !hb_obj_tombstone(object) else { return false }
        hb_obj_set_str(object, "title", title.isEmpty ? L("未命名") : title)
        hb_obj_set_str(object, "body", body.isEmpty ? "echo hello" : body)
        hb_obj_set_str(object, "scope", scope)
        hb_obj_set_bool(object, "run", run)
        return hb_vault_put(vault, object) == HB_OK
    }
}
