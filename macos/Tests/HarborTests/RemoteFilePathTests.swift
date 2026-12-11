import XCTest
@testable import HarborKit

final class RemoteFilePathTests:XCTestCase {
    func testHomePathsExpandWithoutAnyShellInterpolation() {
        XCTAssertEqual(SftpKit.remotePath("~/Desktop",home:"/home/fixture"),"/home/fixture/Desktop")
        XCTAssertEqual(SftpKit.remotePath("~",home:"/home/fixture"),"/home/fixture")
        XCTAssertEqual(SftpKit.remotePath("/srv/a ' folder",home:"/home/fixture"),"/srv/a ' folder")
        XCTAssertEqual(SftpKit.remotePath("/srv/$(literal)",home:"/home/fixture"),"/srv/$(literal)")
        for path in ["Desktop","~another/Desktop","$HOME/Desktop","/tmp/line\nbreak",""] {
            XCTAssertNil(SftpKit.remotePath(path,home:"/home/fixture"))
        }
        XCTAssertNil(SftpKit.remotePath("~/Desktop",home:"relative-home"))
    }
}
