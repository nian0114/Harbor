import XCTest
@testable import Harbor

final class FsDeleteTransactionTests: XCTestCase {
    private final class Backend: Fs {
        var entries: [String: FsEntry] = [:]
        var removed: [String] = []
        var failRemove = false
        var deferred: [(FsRes) -> Void] = []
        var deferRemove = false

        override func stat(_ path: String, _ cb: @escaping (FsRes) -> Void) {
            if let entry = entries[path] { cb(FsRes(ok: true, entries: [entry])) }
            else { cb(FsRes(message: "missing")) }
        }
        override func remove(_ path: String, recursive: Bool,
                             _ cb: @escaping (FsRes) -> Void) {
            removed.append(path)
            if deferRemove { deferred.append(cb) }
            else { cb(FsRes(ok: !failRemove, message: failRemove ? "denied" : nil)) }
        }
    }

    private func entry(_ path: String, size: UInt64 = 17,
                       inode: ino_t? = nil) -> FsEntry {
        FsEntry(name: (path as NSString).lastPathComponent, path: path,
                size: size, mtime: 123, mode: 0o100644,
                isDir: false, isLink: false,
                identity: inode.map { FsIdentity(device: 1, inode: $0) })
    }

    func testLargeBatchBoundsOutstandingWorkAndReportsFailures() {
        let source = Backend()
        source.deferRemove = true
        let entries = (0..<698).map { entry("/batch/\($0)") }
        for item in entries { source.entries[item.path] = item }
        let deletion = FsDeleteTransaction(fs: source, cwd: "/batch", entries: entries)
        var progress = [Int]()
        var failures: Int?
        deletion.commit(progress: { progress.append(deletion.processed) }) {
            failures = $0.count
        }
        XCTAssertEqual(source.deferred.count, 4)
        while !source.deferred.isEmpty {
            XCTAssertLessThanOrEqual(source.deferred.count, 4)
            source.deferred.removeFirst()(FsRes(ok: deletion.processed != 12))
        }
        XCTAssertEqual(failures, 1)
        XCTAssertEqual(progress, Array(0...698))
        XCTAssertEqual(source.removed, entries.map(\.path))
    }

    func testCommitUsesOriginalFilesystemAndPaths() {
        let source = Backend(), laterPane = Backend()
        let original = entry("/original/file")
        source.entries[original.path] = original
        let deletion = FsDeleteTransaction(fs: source, cwd: "/original", entries: [original])
        var callbacks = 0
        deletion.commit { failures in XCTAssertTrue(failures.isEmpty); callbacks += 1 }
        deletion.commit { _ in XCTFail("must not commit twice") }
        XCTAssertEqual(source.removed, ["/original/file"])
        XCTAssertTrue(laterPane.removed.isEmpty)
        XCTAssertEqual(callbacks, 1)
        XCTAssertEqual(deletion.state, .finished)
    }

    func testUndoAndDisconnectCancelPendingWork() {
        let source = Backend()
        let original = entry("/original/file")
        source.entries[original.path] = original
        let deletion = FsDeleteTransaction(fs: source, cwd: "/original", entries: [original])
        XCTAssertTrue(deletion.cancel())
        XCTAssertFalse(deletion.cancel())
        deletion.commit { _ in XCTFail("cancelled work must not run") }
        XCTAssertTrue(source.removed.isEmpty)
        XCTAssertEqual(deletion.state, .cancelled)
    }

    func testReplacedLocalFileWithSameMetadataIsProtected() {
        let source = Backend()
        let original = entry("/original/file", inode: 1)
        source.entries[original.path] = entry(original.path, inode: 2)
        let deletion = FsDeleteTransaction(fs: source, cwd: "/original", entries: [original])
        deletion.commit { failures in XCTAssertEqual(failures.count, 1) }
        XCTAssertTrue(source.removed.isEmpty)
    }

    func testChangedRemoteMetadataIsProtected() {
        let source = Backend()
        let original = entry("/original/file")
        source.entries[original.path] = entry(original.path, size: 18)
        let deletion = FsDeleteTransaction(fs: source, cwd: "/original", entries: [original])
        deletion.commit { failures in XCTAssertEqual(failures.count, 1) }
        XCTAssertTrue(source.removed.isEmpty)
    }

    func testFailuresAreReportedAndCannotBeUndoneAfterCommit() {
        let source = Backend()
        let original = entry("/original/file")
        source.entries[original.path] = original
        source.deferRemove = true
        let deletion = FsDeleteTransaction(fs: source, cwd: "/original", entries: [original])
        var failures: [FsRes]?
        deletion.commit { failures = $0 }
        XCTAssertEqual(deletion.state, .committing)
        XCTAssertNil(failures)
        XCTAssertFalse(deletion.cancel())
        source.deferred[0](FsRes(message: "denied"))
        XCTAssertEqual(failures?.count, 1)
        XCTAssertEqual(failures?.first?.message, "denied")
        XCTAssertEqual(deletion.state, .finished)
    }

    func testRealLocalFilesystemDeletesOnlyOriginalPath() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("harbor-delete-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let selected = root.appendingPathComponent("selected")
        let other = root.appendingPathComponent("other")
        try Data("delete".utf8).write(to: selected)
        try Data("keep".utf8).write(to: other)
        let fs = LocalFs()
        let finished = expectation(description: "real deletion")
        fs.stat(selected.path) { result in
            guard let entry = result.entries.first else { XCTFail(); finished.fulfill(); return }
            XCTAssertNotNil(entry.identity)
            let deletion = FsDeleteTransaction(fs: fs, cwd: root.path, entries: [entry])
            deletion.commit { failures in
                XCTAssertTrue(failures.isEmpty)
                finished.fulfill()
            }
        }
        wait(for: [finished], timeout: 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: selected.path))
        XCTAssertEqual(try Data(contentsOf: other), Data("keep".utf8))
    }
}
