import Foundation
import Security
import CryptoKit

public final class CertificatePins {
    public enum Failure: Error { case untrusted, changed(String, String) }
    private let lock = NSLock()
    private let load: (String) throws -> String?
    private let save: (String, String) throws -> Void
    public init(load: @escaping (String) throws -> String?, save: @escaping (String, String) throws -> Void) {
        self.load = load; self.save = save
    }
    public func validate(origin: String, pin: String, trusted: Bool) throws {
        guard trusted else { throw Failure.untrusted }
        lock.lock(); defer { lock.unlock() }
        if let known = try load(origin) {
            guard known == pin else { throw Failure.changed(known, pin) }
        } else { try save(origin, pin) }
    }
}

/// System-trusted servers use SPKI pins. Explicit trust pins the entire leaf.
public final class TransportSecurity: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    public static let shared = TransportSecurity()
    private let scope: String
    private let failureLock = NSLock()
    private var failures: [String: String] = [:]
    private var pending: [String: String] = [:]
    private lazy var pins = CertificatePins(load: { [unowned self] in try self.savedPin(origin: $0) },
        save: { [unowned self] origin, pin in try self.store(origin).save(Data(pin.utf8)) })

    public override init() {
        scope = (ProcessInfo.processInfo.environment["HARBOR_DATA_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Harbor"))
            .standardizedFileURL.path
        super.init()
        // Initialize the lock-protected pin policy before URLSession can call us concurrently.
        _ = pins
    }
    public static func configure(_ configuration: URLSessionConfiguration) {
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv13
        configuration.urlCredentialStorage = nil
    }
    public static func origin(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), ["https", "wss", "http", "ws"].contains(scheme),
              let rawHost = url.host, url.user == nil, url.password == nil else { return nil }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        let secure = scheme == "https" || scheme == "wss"
        guard secure || SyncKit.isLoopbackHost(host) else { return nil }
        return "\(secure ? "https" : "http")://\(host.contains(":") ? "["+host+"]" : host):\(url.port ?? (secure ? 443 : 80))"
    }
    private func store(_ origin: String) -> LocalSecretStore {
        LocalSecretStore(service: "dev.harbor.Harbor.tls-pin", account: scope + ":" + origin)
    }
    private func savedPin(origin: String) throws -> String? {
        let (status, data) = store(origin).read()
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data, let value = String(data: data, encoding: .utf8),
              value.hasPrefix("sha256/") || value.hasPrefix("cert-sha256/") else {
            throw LocalSecretStore.Failure.keychain(status)
        }
        return value
    }
    public func savedPin(for url: URL) throws -> String? {
        guard let origin = Self.origin(url) else { return nil }
        return try savedPin(origin: origin)
    }
    public func forgetPin(for url: URL) -> Bool {
        guard let origin = Self.origin(url) else { return false }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.harbor.Harbor.tls-pin", kSecAttrAccount as String: scope + ":" + origin]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound { record(nil, origin: origin); return true }
        return false
    }
    public func failure(for url: URL) -> String? {
        guard let origin = Self.origin(url) else { return nil }
        failureLock.lock(); defer { failureLock.unlock() }
        return failures[origin]
    }
    public func pendingFingerprint(for url: URL) -> String? {
        guard let origin = Self.origin(url) else { return nil }
        failureLock.lock(); defer { failureLock.unlock() }
        return pending[origin]
    }
    public func trustCertificate(for url: URL, fingerprint: String) throws {
        guard let origin = Self.origin(url), pendingFingerprint(for: url) == fingerprint else {
            throw CertificatePins.Failure.untrusted
        }
        try pins.validate(origin: origin, pin: "cert-sha256/" + fingerprint, trusted: true)
        record(nil, origin: origin)
    }
    private func record(_ message: String?, origin: String, fingerprint: String? = nil) {
        failureLock.lock(); defer { failureLock.unlock() }
        failures[origin] = message
        pending[origin] = fingerprint
    }
    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            completionHandler(.performDefaultHandling, nil); return
        }
        let host = challenge.protectionSpace.host
        guard let url = URL(string: "https://\(host.contains(":") ? "["+host+"]" : host):\(challenge.protectionSpace.port)"),
              let origin = Self.origin(url), let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        guard SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString)) == errSecSuccess,
              let certificates = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let certificate = certificates.first else {
            record(L("服务器证书未通过系统信任或主机名校验。"), origin: origin)
            completionHandler(.cancelAuthenticationChallenge, nil); return
        }
        do {
            let der = SecCertificateCopyData(certificate) as Data
            let fingerprint = SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
            let leafPin = "cert-sha256/" + fingerprint
            var error: CFError?
            let systemTrusted = SecTrustEvaluateWithError(trust, &error)
            if !systemTrusted {
                // Only replace a missing trust anchor. Keep the SSL host and validity checks.
                guard let error, CFErrorGetDomain(error) as String == NSOSStatusErrorDomain,
                      [errSecNotTrusted, errSecCreateChainFailed].contains(OSStatus(CFErrorGetCode(error))),
                      SecTrustSetAnchorCertificates(trust, [certificate] as CFArray) == errSecSuccess,
                      SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
                      SecTrustEvaluateWithError(trust, nil) else {
                    record(L("服务器证书未通过系统信任或主机名校验。"), origin: origin)
                    completionHandler(.cancelAuthenticationChallenge, nil); return
                }
            }
            let saved = try savedPin(origin: origin)
            if let saved, saved.hasPrefix("cert-sha256/") {
                guard saved == leafPin else {
                    record(L("服务器证书已变化，请在配置服务器中核对并移除旧指纹。") + "\n" + fingerprint, origin: origin)
                    completionHandler(.cancelAuthenticationChallenge, nil); return
                }
            } else if systemTrusted {
                try pins.validate(origin: origin, pin: Self.publicKeyPin(der: der), trusted: true)
            } else {
                record(L("系统不信任此证书，请在配置服务器中核对指纹。"), origin: origin,
                       fingerprint: saved == nil ? fingerprint : nil)
                completionHandler(.cancelAuthenticationChallenge, nil); return
            }
            record(nil, origin: origin)
            completionHandler(.useCredential, URLCredential(trust: trust))
        } catch CertificatePins.Failure.changed(let previous, let offered) {
            record(L("服务器证书公钥已变化，连接已阻止。请核对指纹后重新信任。") + "\n" + previous + "\n" + offered, origin: origin)
            completionHandler(.cancelAuthenticationChallenge, nil)
        } catch {
            record(L("无法安全读取或保存服务器证书锁定，连接已阻止。"), origin: origin)
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let initial = task.originalRequest?.url, let next = request.url,
              let origin = Self.origin(initial), origin == Self.origin(next) else { completionHandler(nil); return }
        completionHandler(request)
    }

    /// Extract the original DER SubjectPublicKeyInfo, including its algorithm
    /// identifier. Certificate renewals using the same key retain their pin.
    public static func publicKeyPin(der: Data) throws -> String {
        let bytes = [UInt8](der)
        func element(_ start: Int, limit: Int) throws -> (tag: UInt8, content: Int, end: Int) {
            guard start >= 0, start + 2 <= limit, limit <= bytes.count else { throw LocalSecretStore.Failure.invalid }
            var cursor = start + 2, length = Int(bytes[start + 1])
            if length & 128 != 0 {
                let count = length & 127
                guard count > 0, count <= 4, cursor + count <= limit else { throw LocalSecretStore.Failure.invalid }
                length = 0
                for index in cursor..<(cursor + count) { length = (length << 8) | Int(bytes[index]) }
                cursor += count
            }
            guard length <= limit - cursor else { throw LocalSecretStore.Failure.invalid }
            return (bytes[start], cursor, cursor + length)
        }
        let outer = try element(0, limit: bytes.count)
        guard outer.tag == 0x30, outer.end == bytes.count else { throw LocalSecretStore.Failure.invalid }
        let tbs = try element(outer.content, limit: outer.end)
        guard tbs.tag == 0x30 else { throw LocalSecretStore.Failure.invalid }
        var cursor = tbs.content
        if try element(cursor, limit: tbs.end).tag == 0xa0 { cursor = try element(cursor, limit: tbs.end).end }
        for _ in 0..<5 { cursor = try element(cursor, limit: tbs.end).end }
        let spki = try element(cursor, limit: tbs.end)
        guard spki.tag == 0x30 else { throw LocalSecretStore.Failure.invalid }
        return "sha256/" + Data(SHA256.hash(data: Data(bytes[cursor..<spki.end]))).base64EncodedString()
    }
}
