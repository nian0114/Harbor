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
        guard let current = store.hosts.first(where: { $0.id == host.id }) else { return false }
        return Self.sameTarget(current, host)
    }
    func savedSSHPassword(for host: HostRec) -> String? {
        guard host.proto == "ssh", host.auth == "password", !host.id.isEmpty,
              HostCredentialPolicy.validUsername(host.user), matchesTarget(host),
              let current = store.hosts.first(where: { $0.id == host.id }),
              current.user == host.user, current.auth == host.auth,
              let vault, let value = hb_vault_get_host_password(vault,host.id) else { return nil }
        defer { hb_secret_free(value) }
        return String(cString:value)
    }
    private static func sameTarget(_ current: HostRec, _ requested: HostRec) -> Bool {
        guard current.proto == requested.proto, current.address == requested.address,
              current.port == requested.port else { return false }
        return current.proto == "ssh" ? current.jumps == requested.jumps
            : current.via == requested.via && current.tunnel == requested.tunnel
    }
    func save(_ value: HostRec, password: String?, credentialsOnly:Bool = false) -> Result<HostRec,Failure> {
        var host = value
        if host.id.isEmpty, let savedID { host.id = savedID }
        if credentialsOnly,!host.id.isEmpty {
            store.reload()
            guard var current = store.hosts.first(where: { $0.id == host.id }),
                  Self.sameTarget(current, host) else { return .failure(.host) }
            current.user = host.user; current.auth = host.auth; current.keyId = host.keyId; current.identityFile = host.identityFile;current.certificateFile=host.certificateFile
            current.domain = host.domain
            current.credentialId = host.credentialId
            host = current
        }
        if password != nil || host.auth == "ask" { host.credentialId = "" }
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
