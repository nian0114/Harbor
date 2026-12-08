import Foundation
import CHarbor

public enum CertificateStorage {
    public struct Details {
        public let line:String,principals:String,keyID:String,caFingerprint:String
        public let validAfter:UInt64,validBefore:UInt64
    }
    public enum Failure:Error { case invalid,missingKey,persistence(hb_err) }
    public static func inspect(_ line:String,publicKey:String,now:Date=Date()) -> Details? {
        var info=hb_key_certificate()
        guard hb_key_certificate_inspect(line,publicKey,UInt64(max(0,now.timeIntervalSince1970)),&info) == HB_OK else { return nil }
        defer { hb_key_certificate_clear(&info) }
        return Details(line:String(cString:info.public_line),principals:String(cString:info.principals),keyID:String(cString:info.key_id),caFingerprint:String(cString:info.ca_fingerprint),validAfter:info.valid_after,validBefore:info.valid_before)
    }
    public static func isUsable(_ key:OpaquePointer) -> Bool {
        guard let line=hb_obj_get_str(key,"certificate"),let pub=hb_obj_get_str(key,"public") else { return false }
        return inspect(String(cString:line),publicKey:String(cString:pub)) != nil
    }
    public static func attach(vault:OpaquePointer,keyID:String,line:String) -> Result<Details,Failure> {
        var key:OpaquePointer?
        guard hb_vault_get(vault,keyID,&key)==HB_OK,let key else { return .failure(.missingKey) }
        defer { hb_obj_free(key) }
        guard String(cString:hb_obj_type(key))=="key",!hb_obj_tombstone(key),let pub=hb_obj_get_str(key,"public"),
              let details=inspect(line,publicKey:String(cString:pub)) else { return .failure(.invalid) }
        hb_obj_set_str(key,"certificate",details.line)
        let code=hb_vault_put(vault,key)
        return code == HB_OK ? .success(details) : .failure(.persistence(code))
    }
}
