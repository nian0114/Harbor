import XCTest
import CHarbor
import SQLite3
@testable import HarborKit

final class KeyStorageTests: XCTestCase {
    func testLinuxKeyKindsRemainVisibleWithoutRewritingSyncedMetadata() throws {
        let object = try XCTUnwrap(hb_obj_new("key")); defer { hb_obj_free(object) }
        hb_obj_set_str(object,"kind","ecdsa-p521")
        XCTAssertEqual(KeyStorage.kind(of:object),"ecdsa-p521")
        XCTAssertNil(hb_obj_get_str(object,"keytype"))
        hb_obj_set_str(object,"keytype","")
        XCTAssertEqual(KeyStorage.kind(of:object),"ecdsa-p521")
        hb_obj_set_str(object,"keytype","ed25519")
        XCTAssertEqual(KeyStorage.kind(of:object),"ed25519")
    }
    private var directory: URL!
    private var vault: OpaquePointer!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hb-key-store-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let key = [UInt8](repeating: 0x42, count: 32)
        XCTAssertEqual(key.withUnsafeBufferPointer {
            hb_vault_open(directory.appendingPathComponent("vault.db").path, $0.baseAddress, &vault)
        }, HB_OK)
    }
    override func tearDownWithError() throws {
        hb_vault_close(vault)
        try FileManager.default.removeItem(at: directory)
    }
    private func sql(_ text: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, text, nil, nil, nil), SQLITE_OK)
    }
    private func count() throws -> Int { try VaultExport(vault: vault, kind: .publicKeys).count }
    private func objects() -> Int {
        var list: UnsafeMutablePointer<OpaquePointer?>?; var n = 0
        XCTAssertEqual(hb_vault_list(vault, "key", &list, &n), HB_OK)
        hb_obj_list_free(list, n); return n
    }
    private func secret(_ id: String, _ field: String) -> String? {
        guard let value = hb_vault_get_secret(vault, id, field) else { return nil }
        defer { hb_secret_free(value) }; return String(cString: value)
    }
    private func generate(pass: String = "cached-fixture") -> Result<KeyStorage.Saved, KeyStorage.Failure> {
        KeyStorage.generate(vault: vault, type: HB_KEY_ED25519, bits: 0, name: "fixture", pass: pass, confirm: true)
    }
    private func privateFile() throws -> URL {
        var key = hb_key_info()
        XCTAssertEqual(hb_key_generate(HB_KEY_ED25519, 0, "import-fixture", &key), HB_OK)
        defer { hb_key_info_clear(&key) }
        let pointer = try XCTUnwrap(key.private_text)
        let url = directory.appendingPathComponent("private-fixture")
        try Data(bytes: pointer, count: strlen(pointer)).write(to: url)
        return url
    }
    func testGeneratedKeyPublishesCompleteMetadataAndEncryptedSecrets() throws {
        let saved = try generate().get()
        var key: OpaquePointer?
        XCTAssertEqual(hb_vault_get(vault, saved.id, &key), HB_OK); defer { hb_obj_free(key) }
        XCTAssertEqual(saved.name, "fixture")
        XCTAssertEqual(hb_obj_get_bool(key, "confirm", false), true)
        XCTAssertEqual(hb_obj_get_int(key, "bits", 0), 256)
        XCTAssertTrue(String(cString: try XCTUnwrap(hb_obj_get_str(key, "public"))).hasPrefix("ssh-ed25519 "))
        XCTAssertTrue(try XCTUnwrap(secret(saved.id, "private")).contains("BEGIN OPENSSH PRIVATE KEY"))
        XCTAssertEqual(secret(saved.id, "passphrase"), "cached-fixture")
        XCTAssertEqual(try count(), 1)
    }
    func testEncryptedOpenSSHImportDoesNotClaimSourcePassphraseValidationOrCacheIt() throws {
        let url = directory.appendingPathComponent("encrypted-key")
        // Public test key, encrypted with aes256-ctr/bcrypt (16 rounds) and
        // "source-only-fixture". A fixed valid key keeps this import regression
        // independent of ssh-keygen's requirement for a passwd database entry.
        let fixture = """
        -----BEGIN OPENSSH PRIVATE KEY-----
        b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABAAAQIDBA
        UGBwgJCgsMDQ4PAAAAEAAAAAEAAAAzAAAAC3NzaC1lZDI1NTE5AAAAIDJQwHIzMFizilnV
        bMdH6DfSZDGFuIG6joM3h9/YXK5FAAAAoHM24n2AOXPJFDe3+OErJm3C+eIgSdFjVSjBPe
        MRuhFbR69KtjtvoQibMwRb8qpCYeT+Hh2xE7IzI5l5ToSdNZlFWUfWoVHxz0lUJUfyoDRC
        nqcKFvl9npGi7aNLJq0avdwN0n0IAjp52yb63kUrBktjBEisGZI/WDm/S0jOjQ1uhlUinr
        FnCgQXWLXNhDDmfAfsQLRN2kK7OLh0H7yhRs8=
        -----END OPENSSH PRIVATE KEY-----
        """ + "\n"
        try fixture.write(to: url, atomically: true, encoding: .utf8)
        let saved = try KeyStorage.importKey(vault: vault, path: url.path, pass: "not-validated-at-import").get()
        XCTAssertTrue(saved.sourceEncrypted)
        XCTAssertNil(secret(saved.id, "passphrase"))
        XCTAssertEqual(try XCTUnwrap(secret(saved.id, "private")), try String(contentsOf: url))
    }
    func testGenerationAndInspectionErrorsCannotCreateAnObject() throws {
        if case .failure(.generation) = KeyStorage.generate(vault: vault, type: HB_KEY_RSA, bits: 1024, name: "bad", pass: "") {} else { XCTFail("invalid RSA bits must fail") }
        let bad = directory.appendingPathComponent("invalid-key")
        try "not a private key".write(to: bad, atomically: true, encoding: .utf8)
        if case .failure(.inspection) = KeyStorage.importKey(vault: vault, path: bad.path, pass: "") {} else { XCTFail("inspection must fail") }
        XCTAssertEqual(objects(), 0)
    }
    func testObjectRejectionReturnsFailureAndCanRetryWithoutDuplicates() throws {
        sql("CREATE TRIGGER deny_key BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        if case .failure(.persistence) = generate() {} else { XCTFail("must not publish an ID") }
        XCTAssertEqual(objects(), 0)
        sql("DROP TRIGGER deny_key")
        _ = try generate().get(); XCTAssertEqual(objects(), 1)
    }
    func testPrivateOrCachedPassphraseRejectionLeavesNoPartialKey() {
        for clause in ["", " WHEN OLD.secret IS NOT NULL"] {
            sql("CREATE TRIGGER deny_secret BEFORE UPDATE OF secret ON objects" + clause + " BEGIN SELECT RAISE(ABORT,'denied'); END")
            if case .failure(.persistence) = generate() {} else { XCTFail("secret rejection must fail the whole key") }
            XCTAssertEqual(objects(), 0)
            sql("DROP TRIGGER deny_secret")
        }
    }
    func testImportRejectionIsAtomicAndRetryDoesNotCacheItsSourcePassphrase() throws {
        let file = try privateFile()
        sql("CREATE TRIGGER deny_private BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        if case .failure(.persistence) = KeyStorage.importKey(vault: vault, path: file.path, pass: "source-fixture") {} else { XCTFail("must fail atomically") }
        XCTAssertEqual(objects(), 0)
        sql("DROP TRIGGER deny_private")
        let saved = try KeyStorage.importKey(vault: vault, path: file.path, pass: "source-fixture").get()
        XCTAssertNil(secret(saved.id, "passphrase")); XCTAssertEqual(objects(), 1)
    }
}
