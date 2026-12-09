import Foundation
import XCTest
@testable import HarborKit

final class SSHAgentPreferencesTests: XCTestCase {
    func testAgentIsOffByDefaultAndOnlyExplicitIDsPersistPerDirectory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        XCTAssertEqual(SSHAgentPreferences.load(from:directory),SSHAgentPreferences())
        var selected = SSHAgentPreferences(); selected.enabled = true; selected.keyIDs = ["selected-key"]
        try selected.save(in:directory)
        XCTAssertEqual(SSHAgentPreferences.load(from:directory),selected)
        let file = directory.appendingPathComponent("ssh-agent.json")
        let permissions = try FileManager.default.attributesOfItem(atPath:file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue,0o600)
        try Data("invalid".utf8).write(to:file)
        XCTAssertFalse(SSHAgentPreferences.load(from:directory).enabled)
    }
}
