import Foundation
import CHarbor
import HarborKit

/// Use the normal encrypted Vault write path (and its normal sync change
/// notifications). A partial credential failure retains the new ID for retry.
final class QuickSSHHostStore {
    enum Failure: Error { case host, password }
    private let vault: OpaquePointer?
    private let store: HostStore
    private(set) var savedID: String?
    init(vault: OpaquePointer? = Vault.shared.vault) {
        self.vault = vault; store = HostStore(vault:vault)
    }
    func matchesTarget(_ host: HostRec) -> Bool {
        guard !host.id.isEmpty else { return true }
        store.reload()
        guard let current = store.hosts.first(where: { $0.id == host.id && $0.proto == "ssh" }) else { return false }
        return current.address == host.address && current.port == host.port && current.jumps == host.jumps
    }
    func save(_ value: HostRec, password: String?, credentialsOnly:Bool = false) -> Result<HostRec,Failure> {
        var host = value
        if host.id.isEmpty, let savedID { host.id = savedID }
        if credentialsOnly,!host.id.isEmpty {
            store.reload()
            guard var current = store.hosts.first(where: { $0.id == host.id && $0.proto == "ssh" }) else { return .failure(.host) }
            guard current.address == host.address,current.port == host.port,current.jumps == host.jumps else { return .failure(.host) }
            current.user = host.user; current.auth = host.auth; current.keyId = host.keyId; current.identityFile = host.identityFile
            host = current
        }
        guard let object = store.apply(host) else { return .failure(.host) }
        host.id = hb_obj_id(object).str; savedID = host.id
        if host.auth == "ask" {
            guard let vault,hb_vault_set_secret(vault,host.id,"password",nil) == HB_OK else { return .failure(.password) }
        } else if let password {
            guard let vault, hb_vault_set_secret(vault,host.id,"password",password) == HB_OK else {
                return .failure(.password)
            }
        }
        return .success(host)
    }
}
