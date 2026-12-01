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
    func save(_ value: HostRec, password: String?) -> Result<HostRec,Failure> {
        var host = value
        if host.id.isEmpty, let savedID { host.id = savedID }
        guard let object = store.apply(host) else { return .failure(.host) }
        host.id = hb_obj_id(object).str; savedID = host.id
        if let password {
            guard let vault, hb_vault_set_secret(vault,host.id,"password",password) == HB_OK else {
                return .failure(.password)
            }
        }
        return .success(host)
    }
}
