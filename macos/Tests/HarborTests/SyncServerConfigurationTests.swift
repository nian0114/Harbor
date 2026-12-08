import Foundation
import XCTest
@testable import HarborKit

final class SyncServerConfigurationTests:XCTestCase {
    func testSelectionPersistsIndependentlyOfCredentialsAndDataDirectory() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let config=SyncServerConfiguration(directory:directory)
        XCTAssertNil(config.server)
        try config.save("https://sync.example.com/")
        XCTAssertEqual(SyncServerConfiguration(directory:directory).server,"https://sync.example.com")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:directory.path),["sync-server.json"])
        XCTAssertThrowsError(try config.save("http://public.example.com"))
        XCTAssertEqual(config.server,"https://sync.example.com")
        XCTAssertNil(SyncServerConfiguration(directory:directory.appendingPathComponent("other")).server)
    }
}
