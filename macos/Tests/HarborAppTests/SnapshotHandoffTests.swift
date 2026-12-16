import Foundation
import XCTest
@testable import Harbor

final class SnapshotHandoffTests: XCTestCase {
    @MainActor func testOverlapSymlinksAndChangesAfterTransfer() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
        for url in [a,b] { try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true) }
        let store = try SnapshotStore(root.appendingPathComponent("store"))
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
        let store = try SnapshotStore(root.appendingPathComponent("store"))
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
