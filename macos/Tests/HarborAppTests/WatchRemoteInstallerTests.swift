import Foundation
import XCTest
@testable import Harbor

final class WatchRemoteInstallerTests: XCTestCase {
    func testGeneratedInstallCommandWritesTheSelectedRCAndIsIdempotent() throws {
        for shell in ["bash", "zsh", "fish"] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            // Relocate tilde paths instead of writing the developer's shell files.
            let command = WatchInstaller.remoteCmd(shell).replacingOccurrences(of: "~/", with: directory.path + "/")
            XCTAssertFalse(command.contains("${shell}"))
            for _ in 0..<2 {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", command]
                try process.run(); process.waitUntilExit()
                XCTAssertEqual(process.terminationStatus, 0)
            }
            let rc = directory.appendingPathComponent(shell == "fish" ? ".config/fish/conf.d/harbor.fish" : ".\(shell)rc")
            let content = try String(contentsOf: rc, encoding: .utf8)
            XCTAssertEqual(content.components(separatedBy: "Harbor shell integration").count - 1, 1)
            XCTAssertTrue(content.contains("harbor.\(shell)"))
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(".rc").path))
            let script = try String(contentsOf: directory.appendingPathComponent(".config/harbor/shell/harbor.\(shell)"), encoding: .utf8)
            XCTAssertTrue(script.contains("133"))
        }
    }
}
