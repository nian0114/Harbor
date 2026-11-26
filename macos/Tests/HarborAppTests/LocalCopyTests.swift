import XCTest
import CHarbor
@testable import Harbor

final class LocalCopyTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("harbor-copy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir,
                                               withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: dir)
    }

    private func run(_ op: LocalCopy) {
        let finished = expectation(description: "copy finished")
        op.run { finished.fulfill() }
        wait(for: [finished], timeout: 10)
    }

    func testCopyOntoItselfPreservesSource() throws {
        let file = dir.appendingPathComponent("source")
        let contents = Data("original contents".utf8)
        try contents.write(to: file)
        let op = LocalCopy(src: file.path, dst: file.path,
                           policy: Int32(HB_SFTP_OVERWRITE.rawValue))
        run(op)
        XCTAssertNotNil(op.err)
        XCTAssertEqual(try Data(contentsOf: file), contents)
    }

    func testHardLinkDestinationPreservesSource() throws {
        let file = dir.appendingPathComponent("source")
        let alias = dir.appendingPathComponent("alias")
        let contents = Data("hard linked contents".utf8)
        try contents.write(to: file)
        try FileManager.default.linkItem(at: file, to: alias)
        let op = LocalCopy(src: file.path, dst: alias.path,
                           policy: Int32(HB_SFTP_OVERWRITE.rawValue))
        run(op)
        XCTAssertNotNil(op.err)
        XCTAssertEqual(try Data(contentsOf: file), contents)
        XCTAssertEqual(try Data(contentsOf: alias), contents)
    }

    func testDirectoryCannotCopyIntoItself() throws {
        let child = dir.appendingPathComponent("child")
        let op = LocalCopy(src: dir.path, dst: child.path,
                           policy: Int32(HB_SFTP_OVERWRITE.rawValue))
        run(op)
        XCTAssertNotNil(op.err)
        XCTAssertFalse(FileManager.default.fileExists(atPath: child.path))
    }

    func testSymlinkIntoSourceDirectoryIsRejected() throws {
        let source = dir.appendingPathComponent("source")
        let alias = dir.appendingPathComponent("alias")
        try FileManager.default.createDirectory(at: source,
                                               withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias,
                                                  withDestinationURL: source)
        let op = LocalCopy(src: source.path,
                           dst: alias.appendingPathComponent("child").path,
                           policy: Int32(HB_SFTP_OVERWRITE.rawValue))
        run(op)
        XCTAssertNotNil(op.err)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: source.appendingPathComponent("child").path))
    }

    func testDirectoryMergeRejectsHardLinkedChild() throws {
        let source = dir.appendingPathComponent("source")
        let target = dir.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: source,
                                               withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: target,
                                               withIntermediateDirectories: true)
        let contents = Data("keep nested source".utf8)
        let file = source.appendingPathComponent("nested")
        try contents.write(to: file)
        try FileManager.default.linkItem(at: file,
                                        to: target.appendingPathComponent("nested"))
        let op = LocalCopy(src: source.path, dst: target.path,
                           policy: Int32(HB_SFTP_OVERWRITE.rawValue))
        run(op)
        XCTAssertNotNil(op.err)
        XCTAssertEqual(try Data(contentsOf: file), contents)
    }
}
