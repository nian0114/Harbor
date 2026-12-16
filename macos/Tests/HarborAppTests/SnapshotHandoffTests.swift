import Foundation
import AppKit
import Security
import HarborKit
import XCTest
@testable import Harbor

func snapshotTestSecrets() -> LocalSecretStore {
    var key: Data?
    return LocalSecretStore(read:{ (key == nil ? errSecItemNotFound : errSecSuccess,key) },
                            write:{ key = $0; return errSecSuccess })
}

final class SnapshotHandoffTests: XCTestCase {
    @MainActor func testReceiverRecoveryAfterSourceRemovalRechecksIdentityRulesAndEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
        for dir in [a,b] { try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true) }
        let cache = root.appendingPathComponent("store"), secrets = snapshotTestSecrets()
        let file = b.appendingPathComponent("file"), rules = b.appendingPathComponent(".harborignore")
        try Data("copy".utf8).write(to:a.appendingPathComponent("file"))
        do {
            let job = try SnapshotHandoff(source:SnapshotEndpoint(root:a.path),target:SnapshotEndpoint(root:b.path),
                                          store:SnapshotStore(cache,secrets:secrets))
            try await job.apply(job.preview())
        }
        try FileManager.default.removeItem(at:a)
        let store = try SnapshotStore(cache,secrets:secrets)
        XCTAssertTrue(try SnapshotHandoff.recoveries(store:store,host:"other").isEmpty)
        let record = try XCTUnwrap(SnapshotHandoff.recoveries(store:store,host:"").first)
        let wrong = try SnapshotHandoff(recovery:record,target:SnapshotEndpoint(root:root.path),store:store)
        do { _ = try await wrong.preview(); XCTFail() } catch SnapshotFailure.changed {}
        let job = try SnapshotHandoff(recovery:record,target:SnapshotEndpoint(root:b.path),store:store)
        let plan = try await job.preview()
        try Data("file".utf8).write(to:rules)
        do { try await job.apply(plan); XCTFail() } catch SnapshotFailure.changed {}
        try FileManager.default.removeItem(at:rules)
        try Data("edited".utf8).write(to:file)
        do { try await job.apply(plan); XCTFail() } catch SnapshotFailure.changed {}
        do { _ = try await job.preview(); XCTFail() } catch SnapshotFailure.changed {}
        XCTAssertEqual(try Data(contentsOf:file),Data("edited".utf8))
        try Data("copy".utf8).write(to:file)
        try await job.apply(job.preview())
        XCTAssertFalse(FileManager.default.fileExists(atPath:file.path))
        XCTAssertTrue(try SnapshotHandoff.recoveries(store:store,host:"").isEmpty)
        do { _ = try await job.preview(); XCTFail() } catch SnapshotFailure.changed {}
    }

    @MainActor func testRetryAfterPartialWritePreservesOriginalRollbackAcrossReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
        for dir in [a,b] { try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true) }
        let cache = root.appendingPathComponent("store"), secrets = snapshotTestSecrets()
        let source = try SnapshotEndpoint(root:a.path)
        let target = try SnapshotEndpoint(root:b.path)
        let deleted = b.appendingPathComponent("deleted"), first = b.appendingPathComponent("first")
        let last = b.appendingPathComponent("last"), unrelated = b.appendingPathComponent("notes")
        try Data("original".utf8).write(to:a.appendingPathComponent("deleted"))
        do {
            let job = try SnapshotHandoff(source:source,target:target,store:SnapshotStore(cache,secrets:secrets))
            try await job.apply(job.preview())
        }
        try FileManager.default.removeItem(at:a.appendingPathComponent("deleted"))
        try Data("one".utf8).write(to:a.appendingPathComponent("first"))
        try Data("two".utf8).write(to:a.appendingPathComponent("last"))
        do {
            let interrupted = try SnapshotEndpoint(root:b.path,active:{ !FileManager.default.fileExists(atPath:first.path) })
            let job = try SnapshotHandoff(source:source,target:interrupted,store:SnapshotStore(cache,secrets:secrets))
            do { try await job.apply(job.preview()); XCTFail() } catch SnapshotFailure.disconnected {}
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath:deleted.path))
        XCTAssertEqual(try Data(contentsOf:first),Data("one".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath:last.path))
        try Data("keep".utf8).write(to:unrelated)
        do {
            let retry = try SnapshotHandoff(source:source,target:target,store:SnapshotStore(cache,secrets:secrets))
            let pending = try await retry.preview()
            XCTAssertEqual(pending.paths,["last"])
            try await retry.apply(pending)
            XCTAssertEqual(try Data(contentsOf:last),Data("two".utf8))
        }
        let restore = try SnapshotHandoff(source:source,target:target,store:SnapshotStore(cache,secrets:secrets))
        let undo = try await restore.preview(undo:true)
        XCTAssertEqual(undo.paths,["deleted","first","last"])
        try await restore.apply(undo)
        XCTAssertEqual(try Data(contentsOf:deleted),Data("original".utf8))
        XCTAssertEqual(try Data(contentsOf:unrelated),Data("keep".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath:first.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:last.path))
    }

    @MainActor func testReviewKeepsBlockChoicesWhenSwitchingFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        let store = try SnapshotStore(dir,secrets:snapshotTestSecrets())
        func entry(_ value:String) throws -> SnapshotEntry {
            try SnapshotEntry(digest:store.save(Data(value.utf8)),mode:0o644)
        }
        let plan = try SnapshotPlan(base:["a":entry("a\nb\nc\n")],
            source:["a":entry("1\nb\n3\n"),"new":entry("added\n")],
            target:["a":entry("one\nb\nthree\n")],store:store)
        let review = SnapshotReview(plan:plan,store:store)
        for path in plan.paths { review.checks[path] = NSButton(checkboxWithTitle:path,target:nil,action:nil) }
        review.show("a")
        XCTAssertEqual(review.selector.numberOfItems,2)
        XCTAssertTrue(review.text.string.contains("one"))
        XCTAssertEqual(try review.selection().proposed["a"],plan.target["a"])
        review.combine.performClick(nil)
        review.useSource.performClick(nil)
        review.selector.selectItem(at:1)
        _ = review.selector.sendAction(review.selector.action,to:review.selector.target)
        XCTAssertEqual(review.useSource.state,.off)
        XCTAssertTrue(review.text.string.contains("three"))
        review.show("new")
        XCTAssertTrue(review.text.string.contains("added"))
        review.show("a")
        XCTAssertEqual(review.useSource.state,.on)
        let selected = try review.selection()
        XCTAssertTrue(selected.conflicts.isEmpty)
        XCTAssertEqual(selected.proposed["a"],try entry("1\nb\nthree\n"))
    }

    func testLineMergePreservesIndependentInsertDeleteAndExactBytes() throws {
        let base = Data("one\r\ntwo\r\nthree\r\nfour".utf8)
        let source = Data("one\r\nnew\r\ntwo\r\nthree\r\nfour".utf8)
        let target = Data("one\r\ntwo\r\nfour".utf8)
        let merged = try XCTUnwrap(SnapshotText(base:base,source:source,target:target))
        XCTAssertFalse(merged.regions.contains { $0.conflict })
        XCTAssertEqual(merged.resolved(usingSource:[]),Data("one\r\nnew\r\ntwo\r\nfour".utf8))
        let composed = Data("\u{e9}\n".utf8), decomposed = Data("e\u{301}\n".utf8)
        XCTAssertEqual(SnapshotText(base:composed,source:decomposed,target:composed)?.resolved(usingSource:[]),decomposed)
        XCTAssertNil(SnapshotText(base:base,source:Data([0]),target:target))
    }

    func testOverlapsAreResolvedIndependently() throws {
        let base = Data("start\nA\nmiddle\nB\nend\n".utf8)
        let left = Data("start\nL\nmiddle\nX\nend\nadded\n".utf8)
        let right = Data("start\nR\nmiddle\nY\nend\n".utf8)
        let result = try XCTUnwrap(SnapshotText(base:base,source:left,target:right))
        XCTAssertEqual(result.regions.filter { $0.conflict }.count,2)
        XCTAssertEqual(result.resolved(usingSource:[0]),Data("start\nL\nmiddle\nY\nend\nadded\n".utf8))
        let insertions = try XCTUnwrap(SnapshotText(base:Data(),source:left,target:right))
        XCTAssertEqual(insertions.regions.map(\.conflict),[true])
        XCTAssertEqual(insertions.resolved(usingSource:[]),right)
        XCTAssertEqual(insertions.resolved(usingSource:[0]),left)
    }

    func testBlockProtocolRejectsInvalidRangesDuplicateBlocksAndWrongHash() throws {
        let base = Data(repeating:0,count:SnapshotDelta.block+1)
        let unchanged = SnapshotStore.hash(base)
        var updated = base
        updated[SnapshotDelta.block] = 1
        let hash = SnapshotStore.hash(updated)
        let tail = "1:AQ=="
        let reconstructed = try SnapshotDelta.decode([tail,hash],base:base)
        XCTAssertEqual(reconstructed.0,updated)
        XCTAssertEqual(reconstructed.1,1)
        XCTAssertEqual(try SnapshotDelta.decode([unchanged],base:base).1,0)
        for invalid in [[],[tail,unchanged],[tail,tail,hash],["-1:AQ==",hash],
                        ["2:AQ==",hash],["1:!!!",hash],["1:AQE=",hash],["0:AQ==",hash]] {
            XCTAssertThrowsError(try SnapshotDelta.decode(invalid,base:base))
        }
    }

    func testEncryptedMigrationTamperingAndMissingKey() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let data = Data("old workspace contents".utf8), secrets = snapshotTestSecrets()
        let digest = SnapshotStore.hash(data), file = dir.appendingPathComponent(digest)
        let manifest = dir.appendingPathComponent(digest+".json")
        let history = Data(#"{"base":{"private.txt":{"mode":420,"digest":"\#(digest)"}}}"#.utf8)
        try data.write(to:file)
        try history.write(to:manifest)
        do {
            let store = try SnapshotStore(dir,secrets:secrets)
            XCTAssertThrowsError(try SnapshotStore(dir,secrets:secrets))
            XCTAssertEqual(try store.read(digest),data)
            XCTAssertEqual(try store.openFile(manifest),history)
            XCTAssertNil(try Data(contentsOf:file).range(of:data))
            XCTAssertNil(try Data(contentsOf:manifest).range(of:Data("private.txt".utf8)))
            XCTAssertEqual(try store.read(store.save(Data())),Data())
        }
        XCTAssertThrowsError(try SnapshotStore(dir,secrets:snapshotTestSecrets()))
        let abandoned = dir.appendingPathComponent(UUID().uuidString)
        try data.write(to:abandoned)
        let reopened = try SnapshotStore(dir,secrets:secrets)
        XCTAssertFalse(FileManager.default.fileExists(atPath:abandoned.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:try reopened.url(SnapshotStore.hash(Data())).path))
        XCTAssertEqual(try reopened.read(digest),data)
        let ciphertext = try Data(contentsOf:file)
        try ciphertext.write(to:manifest)
        XCTAssertThrowsError(try reopened.openFile(manifest))
        var changed = ciphertext
        changed[changed.count-1] ^= 1
        try changed.write(to:file)
        XCTAssertThrowsError(try reopened.read(digest))
        try data.write(to:file)
        XCTAssertThrowsError(try reopened.read(digest))
    }
    @MainActor func testOverlapSymlinksAndChangesAfterTransfer() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
        for url in [a,b] { try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true) }
        let store = try SnapshotStore(root.appendingPathComponent("store"),secrets:snapshotTestSecrets())
        let source = try SnapshotEndpoint(root:a.path)
        let same = SnapshotHandoff(source:source,target:source,store:store)
        do { _ = try await same.preview(); XCTFail() } catch SnapshotFailure.unsafePath {}
        let job = try SnapshotHandoff(source:source,target:SnapshotEndpoint(root:b.path),store:store)
        let link = a.appendingPathComponent("outside")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:b)
        do { _ = try await job.preview(); XCTFail() } catch SnapshotFailure.unsafePath {}
        try FileManager.default.removeItem(at:link)
        try Data("new".utf8).write(to:link)
        let initial = try await job.preview()
        try await job.apply(initial)
        let copy = b.appendingPathComponent("outside")
        try Data("later".utf8).write(to:copy)
        do { _ = try await job.preview(undo:true); XCTFail() } catch SnapshotFailure.changed {}
        XCTAssertEqual(try String(contentsOf:copy),"later")
    }

    @MainActor func testIncrementMergeRollbackAndStalePreview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
        for url in [a,b] { try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true) }
        let store = try SnapshotStore(root.appendingPathComponent("store"),secrets:snapshotTestSecrets())
        let job = try SnapshotHandoff(source:SnapshotEndpoint(root:a.path),target:SnapshotEndpoint(root:b.path),store:store)
        func put(_ dir:URL,_ name:String,_ value:String) throws { try Data(value.utf8).write(to:dir.appendingPathComponent(name)) }
        try put(a,"x","1\n2\n")
        try put(a,".harborignore","*.log\n")
        for name in [".env","local.log","id_rsa","demo.key",".git"] { try put(a,name,"private") }
        try put(a,"binary","\0test")
        try FileManager.default.createDirectory(at:a.appendingPathComponent("empty"),withIntermediateDirectories:false)
        let first = try await job.preview()
        XCTAssertEqual(first.paths,["binary","empty","x"])
        try await job.apply(first)
        try put(a,"x","3\n2\n")
        try put(b,"x","1\n4\n")
        try FileManager.default.removeItem(at:a.appendingPathComponent("binary"))
        let second = try await job.preview()
        XCTAssertEqual(second.merged,["x"])
        XCTAssertEqual(second.paths,["binary","x"])
        try await job.apply(second)
        XCTAssertEqual(try String(contentsOf:b.appendingPathComponent("x")),"3\n4\n")
        let restart = SnapshotHandoff(source:job.source,target:job.target,store:store)
        let undo = try await restart.preview(undo:true)
        try await restart.apply(undo)
        XCTAssertEqual(try String(contentsOf:b.appendingPathComponent("x")),"1\n4\n")
        XCTAssertEqual(try String(contentsOf:b.appendingPathComponent("binary")),"\0test")
        let pending = try await restart.preview()
        try put(b,"x","other")
        do { try await restart.apply(pending); XCTFail() } catch SnapshotFailure.changed {}
        let conflict = try await restart.preview()
        XCTAssertEqual(conflict.conflicts,["x"])
        do { try await restart.apply(conflict); XCTFail() } catch SnapshotFailure.conflict {}
        XCTAssertEqual(try String(contentsOf:b.appendingPathComponent("x")),"other")
    }
}
