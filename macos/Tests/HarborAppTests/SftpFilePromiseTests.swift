import AppKit
import XCTest
@testable import Harbor

final class SftpFilePromiseTests:XCTestCase {
    func testRemotePromiseRetainsItsDelegateAndRejectsAnUnavailableOriginalConnection() throws {
        let view = SftpView(), pane = view.panes[0]
        defer { view.teardown() }
        let entry = FsEntry(name:"fixture.txt",path:"/remote/fixture.txt",size:12,mtime:0,mode:0,isDir:false,isLink:false)
        let promise = SftpFilePromise(pane:pane,entry:entry)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(promise.writableTypes(for:pasteboard).contains(SftpFilePromise.pathType))
        XCTAssertEqual(promise.pasteboardPropertyList(forType:SftpFilePromise.pathType) as? String,entry.path)
        let delegate = try XCTUnwrap(promise.delegate)
        XCTAssertEqual(delegate.filePromiseProvider(promise,fileNameForType:promise.fileType),"fixture.txt")
        var completions = 0
        delegate.filePromiseProvider(promise,writePromiseTo:URL(fileURLWithPath:"/tmp/unused-harbor-promise.txt")) { error in
            XCTAssertNotNil(error); completions += 1
        }
        XCTAssertEqual(completions,1)
    }

    func testMultiRowDragPreservesNamesAndRejectsMissingRows() {
        let rows = ["a", "b\nhbsftp|1"].map {
            FsEntry(name:$0,path:"/remote/" + $0,size:12,mtime:0,mode:0,isDir:false,isLink:false)
        }
        let items = rows.map { row in
            let item = NSPasteboardItem()
            item.setString(row.path, forType: SftpFilePromise.pathType)
            return item
        }
        XCTAssertEqual(SftpFilePromise.entries(from:items,shown:rows.reversed())?.map(\.name),rows.map(\.name))
        XCTAssertNil(SftpFilePromise.entries(from:items,shown:[rows[0]]))
    }
}
