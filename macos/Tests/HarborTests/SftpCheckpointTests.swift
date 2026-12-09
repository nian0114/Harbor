import XCTest
import Darwin
@testable import HarborKit

final class SftpCheckpointTests: XCTestCase {
    private func checkpoint() -> SftpCheckpoint {
        SftpCheckpoint(direction:.upload,hostID:"host-id",endpoint:String(repeating:"a",count:64),
            source:"/tmp/source",destination:"/remote/target",sourceLabel:"Local",destinationLabel:"Server",
            size:123456,mtime:123,mode:0o600,policy:0)
    }
    func testPrivateAtomicRoundTripAndValidation() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let file=SftpCheckpointFile(directory:root)
        XCTAssertEqual(try file.read(),[])
        var record=checkpoint();record.done=100;record.partial="/remote/.harbor-resume-x"
        try file.write([record]);XCTAssertEqual(try file.read(),[record])
        let path=root.appendingPathComponent("transfers.json").path
        var st=stat();XCTAssertEqual(lstat(path,&st),0);XCTAssertEqual(st.st_mode&0o777,0o600)
        XCTAssertEqual(lstat(root.path,&st),0);XCTAssertEqual(st.st_mode&0o777,0o700)
        var invalid=record;invalid.source="relative";XCTAssertThrowsError(try file.write([invalid]))
        invalid=record;invalid.endpoint="unverified";XCTAssertThrowsError(try file.write([invalid]))
        XCTAssertThrowsError(try file.write([record,record]))
        XCTAssertEqual(try file.read(),[record])
    }
    func testRefusesSymlinksAndPublicMetadata() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let file=SftpCheckpointFile(directory:root);try file.write([checkpoint()])
        let path=root.appendingPathComponent("transfers.json").path
        XCTAssertEqual(chmod(path,0o644),0);XCTAssertThrowsError(try file.read())
        XCTAssertEqual(unlink(path),0);XCTAssertEqual(symlink("/etc/hosts",path),0)
        XCTAssertThrowsError(try file.read())
        // Replacement cannot follow the old symlink into its target.
        try file.write([checkpoint()]);XCTAssertEqual(try file.read().count,1)
        XCTAssertEqual(chmod(root.path,0o755),0);XCTAssertThrowsError(try file.write([]))
    }
}
