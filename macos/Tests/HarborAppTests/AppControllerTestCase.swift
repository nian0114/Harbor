import AppKit
import XCTest

/// Full controllers initialize system services that require an application
/// bundle. Ordinary swift test runs skip these cases; the focused host runner
/// executes them with isolated Vault data and an actual .app bundle identity.
class AppControllerTestCase:XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            throw XCTSkip("Use scripts/test-macos-controllers.py --filter with a matching controller test name")
        }
        _ = NSApplication.shared
    }
}
