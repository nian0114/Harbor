import AppKit
import XCTest
@testable import Harbor

final class EarlyTerminationTests: XCTestCase {
    func testQuitBeforeTheMainWindowIsCreatedCanTerminateWithoutCrashing() {
        let delegate = App()
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateNow)
    }
}
