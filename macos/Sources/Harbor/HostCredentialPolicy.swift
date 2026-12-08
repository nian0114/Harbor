import Foundation
import HarborKit
import CHarbor

/// UI policy is separate from legacy automatic/Agent authentication. Missing
/// usernames stay missing in the Vault and must be collected before networking.
enum HostCredentialPolicy {
    static func needsOnboarding(_ host:HostRec) -> Bool {
        guard host.proto == "ssh" else { return false }
        if host.user.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || host.auth == "ask" { return true }
        if host.auth == "password" { return Vault.shared.secret(host.id,"password")?.isEmpty != false }
        if ["key","cert"].contains(host.auth),!host.keyId.isEmpty || host.identityFile.isEmpty {
            guard !host.keyId.isEmpty,let object = Vault.shared.get(host.keyId) else { return true }
            defer { hb_obj_free(object) }
            return hb_obj_type(object).str != "key" || hb_obj_tombstone(object)
        }
        return false
    }
    static func validUsername(_ user:String) -> Bool {
        !user.isEmpty && !user.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }
    }
}
