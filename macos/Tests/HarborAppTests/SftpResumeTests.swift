import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class SftpResumeTests: XCTestCase {
    private func record() -> SftpCheckpoint {
        SftpCheckpoint(direction:.download,hostID:"fixture",endpoint:String(repeating:"b",count:64),
            source:"/remote/a",destination:"/tmp/a",sourceLabel:"Remote",destinationLabel:"Local",
            size:123,mtime:1,mode:0o600,policy:0)
    }
    func testRestoredCheckpointHasOnlyOneWindowOwnerAndPersistsUpdates() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let file=SftpCheckpointFile(directory:root),item=record()
        try file.write([item]);let registry=SftpResumeRegistry(file:file),first=UUID(),second=UUID()
        let restored=expectation(description:"restored")
        registry.restore(owner:first) { records,ok in
            XCTAssertTrue(ok);XCTAssertEqual(records,[item]);restored.fulfill()
        }
        wait(for:[restored],timeout:3)
        registry.restore(owner:second) { records,ok in XCTAssertTrue(ok);XCTAssertTrue(records.isEmpty) }
        registry.release(owner:first)
        registry.restore(owner:second) { records,_ in XCTAssertEqual(records,[item]) }
        var changed=item;changed.done=67
        let saved=expectation(description:"saved")
        registry.update(changed,owner:second) { ok in XCTAssertTrue(ok);saved.fulfill() }
        wait(for:[saved],timeout:3);XCTAssertEqual(try file.read(),[changed])
        let removed=expectation(description:"removed")
        registry.remove(item.id,owner:second) { ok in XCTAssertTrue(ok);removed.fulfill() }
        wait(for:[removed],timeout:3);XCTAssertTrue(try file.read().isEmpty)
    }
    func testPausedTransfersSurviveHistoryTrimmingAndExposeResume() {
        let paused=Xfer();paused.id=1;paused.state = .paused
        let history=(2...8).map { id -> Xfer in let x=Xfer();x.id=id;x.state = .done;x.finishedSequence=id;return x }
        XCTAssertEqual(TransferQueueRetention.retained([paused]+history).map(\.id),[1,6,7,8])
        let action=TransferActionButton(target:nil,action:#selector(NSObject.description))
        action.showResume(true);XCTAssertTrue(action.isRetry);XCTAssertEqual(action.title,L("继续"))
        action.showResume(false);XCTAssertFalse(action.isRetry)
    }
}
