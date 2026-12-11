import Foundation
import HarborKit
import CHarbor

/// UI policy is separate from legacy automatic/Agent authentication. Missing
/// usernames stay missing in the Vault and must be collected before networking.
enum HostCredentialPolicy {
    static func needsOnboarding(_ host:HostRec) -> Bool {
        guard host.proto == "ssh" else { return false }
        if host.user.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || host.auth == "ask" { return true }
        if host.auth == "password" { return Vault.shared.hostPassword(host.id)?.isEmpty != false }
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
    static func canRestoreWithoutInteraction(hostID:String?) -> Bool {
        guard let hostID else { return false }
        let store=HostStore(); store.reload()
        guard let target=store.hosts.first(where:{ $0.id == hostID }),target.proto == "ssh",
              HostRoutes.validate(target.jumps,targetID:hostID,hosts:store.hosts) == nil else { return false }
        let chain=target.jumps.compactMap { id in store.hosts.first { $0.id == id } }+[target]
        guard chain.count == target.jumps.count+1 else { return false }
        return chain.allSatisfy { host in
            guard host.proto == "ssh",validUsername(host.user) else { return false }
            switch host.auth {
            case "none":return true
            case "password":return Vault.shared.hostPassword(host.id)?.isEmpty == false
            case "key","cert":
                if host.keyId.isEmpty { return !host.identityFile.isEmpty }
                guard let key=Vault.shared.get(host.keyId) else { return false }; defer { hb_obj_free(key) }
                return hb_obj_type(key).str == "key" && !hb_obj_tombstone(key) && !hb_obj_get_bool(key,"confirm",false) && ["ed25519","rsa","ecdsa"].contains(hb_obj_get_str(key,"kind").str)
            default:return false
            }
        }
    }
}
