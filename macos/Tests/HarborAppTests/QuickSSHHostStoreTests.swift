import XCTest
import SQLite3
import CHarbor
import HarborKit
@testable import Harbor

final class QuickSSHHostStoreTests: XCTestCase {
    private var directory: URL!, vault: OpaquePointer!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let key = [UInt8](repeating:0x42,count:32)
        XCTAssertEqual(key.withUnsafeBufferPointer { hb_vault_open(directory.appendingPathComponent("vault.db").path,$0.baseAddress,&vault) },HB_OK)
    }
    override func tearDownWithError() throws { hb_vault_close(vault); try FileManager.default.removeItem(at:directory) }
    private func sql(_ text:String) {
        var db:OpaquePointer?; XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("vault.db").path,&db),SQLITE_OK)
        defer { sqlite3_close(db) }; XCTAssertEqual(sqlite3_exec(db,text,nil,nil,nil),SQLITE_OK)
    }
    func testRejectedSecretWriteRetainsOneHostIDAndRetryStoresEncryptedPassword() throws {
        let store = QuickSSHHostStore(vault:vault)
        var host = try XCTUnwrap(SSHQuickTarget("fixture@example.invalid:2222")).host
        host.auth = "password"
        sql("CREATE TRIGGER reject_secret BEFORE UPDATE OF secret ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        if case .failure(.password) = store.save(host,password:"isolated password") {} else { XCTFail("Secret failure must keep onboarding open") }
        let id = try XCTUnwrap(store.savedID)
        XCTAssertNil(hb_vault_get_secret(vault,id,"password"))
        sql("DROP TRIGGER reject_secret")
        guard case .success(let saved) = store.save(host,password:"isolated password") else { return XCTFail("Retry failed") }
        XCTAssertEqual(saved.id,id)
        let records = HostStore(vault:vault); records.reload(); XCTAssertEqual(records.hosts.count,1)
        let password = try XCTUnwrap(hb_vault_get_secret(vault,id,"password")); defer { hb_secret_free(password) }
        XCTAssertEqual(String(cString:password),"isolated password")
        let disk = try Data(contentsOf:directory.appendingPathComponent("vault.db"))
        XCTAssertNil(disk.range(of:Data("isolated password".utf8)))
        XCTAssertEqual(records.hosts.first?.port,2222)
    }
    func testRejectedHostWriteDoesNotPublishAHostOrSecret() throws {
        let store = QuickSSHHostStore(vault:vault)
        sql("CREATE TRIGGER reject_host BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'denied'); END")
        let host = try XCTUnwrap(SSHQuickTarget("fixture@example.invalid")).host
        if case .failure(.host) = store.save(host,password:"secret") {} else { XCTFail("Host rejection must stop submission") }
        XCTAssertNil(store.savedID)
        let records = HostStore(vault:vault); records.reload(); XCTAssertTrue(records.hosts.isEmpty)
    }
}
