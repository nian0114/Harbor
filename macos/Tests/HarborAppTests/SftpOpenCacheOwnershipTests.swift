import AppKit
import XCTest
@testable import Harbor

final class SftpOpenCacheOwnershipTests:AppControllerTestCase {
    func testOpeningAndClosingAnotherBrowserCannotDeleteAnOpenFileCache() throws {
        let first = SftpView()
        defer { first.teardown(recordResults:false) }
        let retained = URL(fileURLWithPath:first.openCacheDir()).appendingPathComponent("still-being-edited.txt")
        let bytes = Data("unsaved external editor content".utf8)
        try bytes.write(to:retained)
        let second = SftpView()
        XCTAssertTrue(FileManager.default.fileExists(atPath:retained.path))
        second.teardown(recordResults:false)
        XCTAssertEqual(try? Data(contentsOf:retained),bytes)
        first.teardown(recordResults:false)
        XCTAssertFalse(FileManager.default.fileExists(atPath:retained.path))
    }
}
