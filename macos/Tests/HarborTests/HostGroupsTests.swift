import XCTest
import CHarbor
@testable import HarborKit

final class HostGroupsTests: XCTestCase {
    private var vault: OpaquePointer!
    private var directory: URL!
    private var key = [UInt8](repeating: 0x38, count: 32)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        open()
    }
    private func open() {
        var pointer: OpaquePointer?
        XCTAssertEqual(hb_vault_open(directory.appendingPathComponent("vault.db").path,
                                    &key, &pointer), HB_OK)
        vault = pointer
    }
    override func tearDownWithError() throws {
        hb_vault_close(vault)
        try FileManager.default.removeItem(at: directory)
    }

    private func count(_ type: String) -> Int {
        var objects: UnsafeMutablePointer<OpaquePointer?>?
        var count = 0
        XCTAssertEqual(hb_vault_list(vault, type, &objects, &count), HB_OK)
        for i in 0..<count { hb_obj_free(objects?[i]) }
        free(objects)
        return count
    }
    func testEmptyGroupSurvivesReopeningWithoutAPlaceholderHost() {
        XCTAssertEqual(HostGroups.create("  empty group\n", in: vault), .created("empty group"))
        XCTAssertEqual(count("host"), 0)
        hb_vault_close(vault)
        open()
        XCTAssertEqual(HostGroups.names(in: vault), ["empty group"])
        XCTAssertEqual(count("host"), 0)
    }
    func testBlankAndDuplicateNamesDoNotAddRecords() {
        XCTAssertEqual(HostGroups.create(" \n ", in: vault), .empty)
        XCTAssertEqual(count("group"), 0)
        XCTAssertEqual(HostGroups.create("prod", in: vault), .created("prod"))
        XCTAssertEqual(HostGroups.create(" prod ", in: vault), .existing("prod"))
        XCTAssertEqual(count("group"), 1)
    }
    func testLegacyHostGroupsRemainAvailableAndAreDeduplicated() throws {
        let host = try XCTUnwrap(hb_obj_new("host"))
        defer { hb_obj_free(host) }
        hb_obj_set_str(host, "group", "legacy")
        XCTAssertEqual(hb_vault_put(vault, host), HB_OK)
        XCTAssertEqual(HostGroups.names(in: vault), ["legacy"])
        XCTAssertEqual(HostGroups.create("legacy", in: vault), .created("legacy"))
        XCTAssertEqual(count("group"), 1)
        XCTAssertEqual(HostGroups.names(in: vault), ["legacy"])
        hb_obj_set_str(host, "group", "")
        XCTAssertEqual(hb_vault_put(vault, host), HB_OK)
        XCTAssertEqual(HostGroups.names(in: vault), ["legacy"])
    }
    func testFilterLabelsAndSentinelLikeNamesAreValidGroups() {
        for name in ["__tun__", "全部", "SSH 隧道"] {
            XCTAssertEqual(HostGroups.create(name, in: vault), .created(name))
        }
        XCTAssertEqual(count("host"), 0)
        XCTAssertEqual(count("group"), 3)
    }
}
