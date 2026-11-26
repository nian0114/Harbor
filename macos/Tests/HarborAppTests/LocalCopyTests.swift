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
        op.run { op.onProgress = nil; finished.fulfill() }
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

    func testCancelledOverwritePreservesExistingDestination() throws {
        let source = dir.appendingPathComponent("source")
        let target = dir.appendingPathComponent("target")
        let contents = Data(repeating: 0xB7, count: 1024 * 1024)
        let original = Data("keep existing target".utf8)
        try contents.write(to: source)
        try original.write(to: target)
        let op = LocalCopy(src: source.path, dst: target.path,
                           policy: Int32(HB_SFTP_OVERWRITE.rawValue))
        var sawPartialCopy = false
        op.onProgress = { done, total in
            sawPartialCopy = done > 0 && done < total
            op.cancel()
        }
        run(op)
        XCTAssertTrue(sawPartialCopy)
        XCTAssertTrue(op.cancelled)
        XCTAssertEqual(try Data(contentsOf: source), contents)
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: dir.path)),
                       ["source", "target"])
    }

    func testCancelledNewFileLeavesNoPartialDestination() throws {
        let source = dir.appendingPathComponent("source")
        let target = dir.appendingPathComponent("target")
        try Data(repeating: 0x61, count: 1024 * 1024).write(to: source)
        let op = LocalCopy(src: source.path, dst: target.path,
                           policy: Int32(HB_SFTP_OVERWRITE.rawValue))
        op.onProgress = { _, _ in op.cancel() }
        run(op)
        XCTAssertTrue(op.cancelled)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path),
                       ["source"])
    }

    func testSuccessfulOverwriteContainsCompleteSource() throws {
        let source = dir.appendingPathComponent("source")
        let target = dir.appendingPathComponent("target")
        let contents = Data((0..<(1024 * 1024 + 17)).map { UInt8($0 % 251) })
        let old = Data("old".utf8)
        try contents.write(to: source)
        try old.write(to: target)
        let op = LocalCopy(src: source.path, dst: target.path,
                           policy: Int32(HB_SFTP_OVERWRITE.rawValue))
        var destinationStayedIntact = true
        op.onProgress = { _, _ in
            destinationStayedIntact = destinationStayedIntact
                && (try? Data(contentsOf: target)) == old
        }
        run(op)
        XCTAssertTrue(destinationStayedIntact)
        XCTAssertNil(op.err)
        XCTAssertFalse(op.cancelled)
        XCTAssertEqual(try Data(contentsOf: target), contents)
        XCTAssertEqual(op.done, UInt64(contents.count))
    }

    func testFailedCommitCleansTemporaryFile() throws {
        let source = dir.appendingPathComponent("source")
        let target = dir.appendingPathComponent("target")
        try Data(repeating: 0x21, count: 512 * 1024).write(to: source)
        let op = LocalCopy(src: source.path, dst: target.path,
                           policy: Int32(HB_SFTP_OVERWRITE.rawValue))
        var madeDirectory = false
        op.onProgress = { _, _ in
            if !madeDirectory {
                try? FileManager.default.createDirectory(at: target,
                                                        withIntermediateDirectories: false)
                madeDirectory = true
            }
        }
        run(op)
        XCTAssertNotNil(op.err)
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path,
                                                    isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .contains { $0.hasPrefix(".harbor-transfer-") })
    }

    func testCancelAfterCommitDoesNotRelabelACompletedCopy() throws {
        let source = dir.appendingPathComponent("source"), target = dir.appendingPathComponent("target")
        let contents = Data(repeating: 0x73, count: 512 * 1024)
        try contents.write(to: source)
        let op = LocalCopy(src: source.path, dst: target.path, policy: Int32(HB_SFTP_OVERWRITE.rawValue))
        let completed = expectation(description: "main queue completion")
        op.run { completed.fulfill() }
        // Hold the main thread until the worker commits, then simulate a
        // queued Cancel click before the completion handler can run.
        let deadline = Date().addingTimeInterval(5)
        while !op.finished && Date() < deadline { Thread.sleep(forTimeInterval: 0.001) }
        XCTAssertTrue(op.finished)
        XCTAssertFalse(op.cancel())
        XCTAssertFalse(op.cancelled)
        wait(for: [completed], timeout: 5)
        XCTAssertNil(op.err)
        XCTAssertEqual(try Data(contentsOf: target), contents)
    }

    func testSkipAndRenameKeepExistingDestination() throws {
        let source = dir.appendingPathComponent("source")
        let target = dir.appendingPathComponent("target.txt")
        let contents = Data("new".utf8)
        let old = Data("old".utf8)
        try contents.write(to: source)
        try old.write(to: target)
        let skip = LocalCopy(src: source.path, dst: target.path,
                             policy: Int32(HB_SFTP_SKIP.rawValue))
        run(skip)
        XCTAssertTrue(skip.skipped)
        XCTAssertEqual(try Data(contentsOf: target), old)
        let rename = LocalCopy(src: source.path, dst: target.path,
                               policy: Int32(HB_SFTP_RENAME.rawValue))
        run(rename)
        XCTAssertNil(rename.err)
        XCTAssertEqual(try Data(contentsOf: target), old)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("target (1).txt")),
                       contents)
    }
}
