import AppKit
import XCTest
@testable import Harbor

final class SftpFilePromiseTests:AppControllerTestCase {
    func testRemotePromiseRetainsItsDelegateAndRejectsAnUnavailableOriginalConnection() throws {
        let view = SftpView(), pane = view.panes[0]
        defer { view.teardown() }
        let entry = FsEntry(name:"fixture.txt",path:"/remote/fixture.txt",size:12,mtime:0,mode:0,isDir:false,isLink:false)
        let payload = "hbsftp|0\nfixture.txt"
        let promise = SftpFilePromise(pane:pane,entry:entry,payload:payload)
        let pasteboard = NSPasteboard.withUniqueName()
        XCTAssertTrue(promise.writableTypes(for:pasteboard).contains(.string))
        XCTAssertEqual(promise.pasteboardPropertyList(forType:.string) as? String,payload)
        let delegate = try XCTUnwrap(promise.delegate)
        XCTAssertEqual(delegate.filePromiseProvider(promise,fileNameForType:promise.fileType),"fixture.txt")
        var completions = 0
        delegate.filePromiseProvider(promise,writePromiseTo:URL(fileURLWithPath:"/tmp/unused-harbor-promise.txt")) { error in
            XCTAssertNotNil(error); completions += 1
        }
        XCTAssertEqual(completions,1)
    }
}
