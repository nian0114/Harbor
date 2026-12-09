import Foundation
import CHarbor

/// A short-lived undo capability over the core's atomic tombstone operations.
/// Secrets stay encrypted in the Vault; only key-reference metadata is retained.
public final class VaultDeletion {
    public enum Failure: Error { case database(hb_err), notLive, expired, changed }
    private let vault: OpaquePointer
    private let id: String
    private let type: String
    private let clock: () -> TimeInterval
    private var deadline: TimeInterval?
    private var tombstoneRevision: String?
    private var refs: UnsafeMutablePointer<hb_key_ref>?
    private var count = 0
    private var finished = false

    public init(vault: OpaquePointer, id: String, type: String,
                deferUndoWindow: Bool = false,
                clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) throws {
        self.vault = vault; self.id = id; self.type = type; self.clock = clock
        deadline = deferUndoWindow ? nil : clock() + 9
        var object: OpaquePointer?
        let read = hb_vault_get(vault, id, &object)
        guard read == HB_OK, let object else { throw Failure.database(read) }
        defer { hb_obj_free(object) }
        guard !hb_obj_tombstone(object), hb_obj_type(object).map({ String(cString: $0) }) == type
        else { throw Failure.notLive }
        let result:hb_err
        if type == "key" { result = hb_vault_delete_key_cascade(vault,id,&refs,&count) }
        else if type == "cred" { result = hb_vault_delete_credential_cascade(vault,id,&refs,&count) }
        else { result = hb_vault_delete(vault,id) }
        guard result == HB_OK else { throw Failure.database(result) }
        var deleted: OpaquePointer?
        if hb_vault_get(vault, id, &deleted) == HB_OK, let deleted {
            tombstoneRevision = Self.revision(of: deleted)
            hb_obj_free(deleted)
        }
    }

    /// A window-owned feedback card may arm this capability once, when it is
    /// presented. Its authoritative deadline cannot grant more than nine seconds.
    /// An unarmed capability cannot undo, and subsequent calls cannot extend it.
    public func beginUndoWindow(endingAt deadline: TimeInterval) {
        guard !finished, self.deadline == nil else { return }
        guard deadline.isFinite else { expire(); return }
        self.deadline = min(deadline, clock() + 9)
    }

    public func undo() throws {
        guard !finished, let deadline, clock() < deadline else { expire(); throw Failure.expired }
        var object: OpaquePointer?
        let read = hb_vault_get(vault, id, &object)
        guard read == HB_OK, let object else { throw Failure.database(read) }
        defer { hb_obj_free(object) }
        guard hb_obj_tombstone(object), let tombstoneRevision,
              Self.revision(of: object) == tombstoneRevision,
              hb_obj_type(object).map({ String(cString: $0) }) == type else { throw Failure.changed }
        let result: hb_err
        if type == "key" || type == "cred" {
            // A credential explicitly changed during the undo interval wins.
            let eligible = (0..<count).compactMap { index -> hb_key_ref? in
                guard let ref = refs?[index], let host = ref.host_id else { return nil }
                var current: OpaquePointer?
                guard hb_vault_get(vault, host, &current) == HB_OK, let current else { return nil }
                defer { hb_obj_free(current) }
                guard !hb_obj_tombstone(current), hb_obj_get_str(current, type == "cred" ? "cred_id" : "key_id") == nil,
                      hb_obj_get_str(current, "auth").map({ String(cString: $0) }) == (type == "cred" ? "ask" : "auto")
                else { return nil }
                return ref
            }
            result = eligible.withUnsafeBufferPointer {
                type == "cred" ? hb_vault_undo_credential_cascade(vault,id,$0.baseAddress,$0.count)
                    : hb_vault_undo_key_cascade(vault, id, $0.baseAddress, $0.count)
            }
        } else { result = hb_vault_undelete(vault, id) }
        guard result == HB_OK else { throw Failure.database(result) }
        expire()
    }

    public func expire() {
        finished = true
        tombstoneRevision = nil
        hb_key_refs_free(refs, count)
        refs = nil; count = 0
    }
    private static func revision(of object: OpaquePointer) -> String? {
        guard let json = hb_obj_to_json(object) else { return nil }
        defer { free(json) }
        return String(cString: json) // Includes the core's $tomb field version.
    }
    deinit { hb_key_refs_free(refs, count) }
}
