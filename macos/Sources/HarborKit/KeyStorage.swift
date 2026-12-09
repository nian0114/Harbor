import Foundation
import CHarbor

/// Parsing/generation is separate from persistence. Publish an ID only after
/// the key object and every required encrypted secret have committed together.
public enum KeyStorage {
    /// Linux stores the key algorithm as kind; newer macOS objects also
    /// publish keytype. Reading either schema must not rewrite synced objects.
    public static func kind(of object: OpaquePointer?) -> String {
        guard let object else { return "" }
        let type = hb_obj_get_str(object, "keytype").map { String(cString: $0) } ?? ""
        return type.isEmpty ? hb_obj_get_str(object, "kind").map { String(cString: $0) } ?? "" : type
    }
    public struct Saved {
        public let id: String
        public let name: String
        public let sourceEncrypted: Bool
    }
    public enum Failure: Error { case generation(hb_err), inspection(hb_err), persistence(hb_err) }

    public static func generate(vault: OpaquePointer, type: hb_key_type, bits: Int,
                                name: String, pass: String, confirm: Bool = false) -> Result<Saved, Failure> {
        var key = hb_key_info()
        let code = name.withCString { hb_key_generate(type, Int32(bits), name.isEmpty ? nil : $0, &key) }
        guard code == HB_OK else { return .failure(.generation(code)) }
        defer { hb_key_info_clear(&key) }
        let resolvedName = name.isEmpty ? key.comment.map { String(cString: $0) } ?? "key" : name
        return pass.withCString { cache in
            save(vault: vault, key: key, name: resolvedName, confirm: confirm,
                 cache: pass.isEmpty ? nil : cache)
        }
    }

    public static func importKey(vault: OpaquePointer, path: String, pass: String) -> Result<Saved, Failure> {
        var key = hb_key_info()
        let code = pass.withCString { hb_key_inspect_file(path, pass.isEmpty ? nil : $0, &key) }
        guard code == HB_OK else { return .failure(.inspection(code)) }
        defer { hb_key_info_clear(&key) }
        if key.kind.map({String(cString:$0)}) == "ed25519-sk",key.encrypted { return .failure(.inspection(HB_ERR_INVALID)) }
        let comment = key.comment.map { String(cString: $0) } ?? ""
        let name = comment.isEmpty ? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent : comment
        // Import passphrases are never cached. OpenSSH-v1 inspection extracts
        // public metadata without validating its source passphrase; actual
        // authentication still asks for and validates it when needed.
        return save(vault: vault, key: key, name: name, confirm: false, cache: nil)
    }

    /// Only persist a completed hardware enrollment, never its PIN.
    public static func saveSecurityKey(vault:OpaquePointer,key:hb_key_info,name:String,confirm:Bool) -> Result<Saved,Failure> {
        guard key.kind.map({String(cString:$0)}) == "ed25519-sk",key.private_text != nil,!key.encrypted else { return .failure(.inspection(HB_ERR_INVALID)) }
        return save(vault:vault,key:key,name:name,confirm:confirm,cache:nil)
    }
    private static func save(vault: OpaquePointer, key: hb_key_info, name: String,
                              confirm: Bool, cache: UnsafePointer<CChar>?) -> Result<Saved, Failure> {
        guard let object = hb_obj_new("key") else { return .failure(.persistence(HB_ERR_NOMEM)) }
        defer { hb_obj_free(object) }
        hb_obj_set_str(object, "name", name)
        hb_obj_set_str(object, "keytype", key.kind)
        hb_obj_set_str(object, "kind", key.kind)
        hb_obj_set_int(object, "bits", Int64(key.bits))
        hb_obj_set_str(object, "fingerprint", key.fingerprint)
        hb_obj_set_str(object, "public", key.public_line)
        hb_obj_set_bool(object, "confirm", confirm)
        hb_obj_set_bool(object, "encrypted", key.encrypted)
        hb_obj_set_str(object, "created", String(Int64(Date().timeIntervalSince1970)))
        let code = hb_vault_create_key(vault, object, key.private_text, cache)
        guard code == HB_OK else { return .failure(.persistence(code)) }
        return .success(Saved(id: String(cString: hb_obj_id(object)), name: name, sourceEncrypted: key.encrypted))
    }
}
