import Foundation
import Darwin
import XCTest
@testable import HarborKit

final class BoardLocalRuntimeTests:XCTestCase {
    private func fixture() throws -> (CollaborationBoard,BoardLocalRuntime,URL,UUID) {
        let directory=URL(fileURLWithPath:"/private/tmp/hb-runtime-"+String(UUID().uuidString.prefix(8)))
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        var graph=CollaborationGraph(); let member=CollaborationGraph.Member(name:"Private member",binding:.init(tabID:UUID(),paneID:UUID()))
        graph.members=[member]; var work=CollaborationGraph.Work(name:"Actual work"); work.assignments=[.init(memberID:member.id,prompt:"Private role draft")]; graph.works=[work]
        let board=try CollaborationBoard(directory:directory.appendingPathComponent("state"),initialGraph:graph)
        let executable=Bundle(for:Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Harbor")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath:executable.path))
        let runtime=BoardLocalRuntime(board:board,executable:executable,base:directory.appendingPathComponent("run"))
        addTeardownBlock { runtime.stop(); board.close(); try? FileManager.default.removeItem(at:directory) }
        return (board,runtime,directory,member.id)
    }
    private func observation(pid:Int64 = 42,birth:UInt64 = 100,session:UUID = UUID(),shell:Bool = false) -> AgentProcessObservation {
        .init(sessionID:session,pid:pid,birth:birth,name:shell ? "zsh" : "codex",isShell:shell)!
    }
    private func invoke(_ attachment:BoardLocalRuntime.Attachment,_ args:[String]) throws -> (Int32,Data,Data) {
        let process=Process(),out=Pipe(),err=Pipe(); process.executableURL=attachment.helper; process.arguments=args
        process.standardOutput=out; process.standardError=err; try process.run()
        let bytes=out.fileHandleForReading.readDataToEndOfFile(),errors=err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit(); return (process.terminationStatus,bytes,errors)
    }
    func testActualHelperHelloAndTaskUsePrivateFilesWithoutClaimingIdle() throws {
        let (board,runtime,_,id)=try fixture(),process=observation()
        try runtime.synchronize([id:process]); let entry=try XCTUnwrap(runtime.attachments[id])
        XCTAssertEqual(entry.processIdentity,process.identity)
        for (url,mode) in [(entry.directory,0o700),(entry.contract,0o600),(entry.helper,0o700),(entry.directory.appendingPathComponent("credential.json"),0o600)] {
            let actual=try XCTUnwrap(FileManager.default.attributesOfItem(atPath:url.path)[.posixPermissions] as? NSNumber)
            XCTAssertEqual(actual.intValue & 0o777,mode)
        }
        let credential=try JSONDecoder().decode(CollaborationBoard.Credential.self,from:Data(contentsOf:entry.directory.appendingPathComponent("credential.json")))
        XCTAssertEqual(try String(contentsOf:entry.contract),entry.contractText)
        XCTAssertFalse(entry.contractText.contains(credential.token)); XCTAssertFalse(entry.introduction.contains(credential.token))
        XCTAssertFalse(try String(contentsOf:entry.helper).contains(credential.token)); XCTAssertFalse(entry.contractText.contains("Private role draft"))
        XCTAssertFalse(board.snapshot.availability[id]?.contractAcknowledged ?? true)
        let hello=try invoke(entry,["hello"]); XCTAssertEqual(hello.0,0,String(decoding:hello.2,as:UTF8.self))
        XCTAssertTrue(board.snapshot.availability[id]?.contractAcknowledged == true)
        XCTAssertFalse(board.snapshot.availability[id]?.canReceive(at:Date()) ?? true)
        XCTAssertFalse(board.snapshot.availability[id]?.agentVerified ?? true)
        XCTAssertEqual(board.snapshot.availability[id]?.input,.unknown)
        let task=try invoke(entry,["task",board.snapshot.engine.graph.works[0].id.uuidString])
        XCTAssertEqual(task.0,0); XCTAssertTrue(String(decoding:task.1,as:UTF8.self).contains("Private role draft"))
        try runtime.synchronize([id:process]); XCTAssertEqual(runtime.attachments[id],entry)
        XCTAssertTrue(board.snapshot.availability[id]?.contractAcknowledged == true,"Polling must not reset a real hello")
    }
    func testPIDReuseRebindAndDisconnectRevokeOldCapabilitiesAndCleanFiles() throws {
        let (board,runtime,_,id)=try fixture(),session=UUID()
        try runtime.synchronize([id:observation(session:session)]); let first=try XCTUnwrap(runtime.attachments[id])
        let credential=try JSONDecoder().decode(CollaborationBoard.Credential.self,from:Data(contentsOf:first.directory.appendingPathComponent("credential.json")))
        try board.hello(credential)
        try runtime.synchronize([id:observation(birth:101,session:session)])
        let second=try XCTUnwrap(runtime.attachments[id]); XCTAssertNotEqual(first.processIdentity,second.processIdentity)
        XCTAssertFalse(FileManager.default.fileExists(atPath:first.directory.path)); XCTAssertThrowsError(try board.hello(credential))
        XCTAssertFalse(board.snapshot.availability[id]?.contractAcknowledged ?? true)
        var graph=board.snapshot.engine.graph; graph.members[0].binding = .init(tabID:UUID(),paneID:UUID()); try board.updateGraph(graph)
        try runtime.synchronize([id:observation(birth:101,session:session)])
        let third=try XCTUnwrap(runtime.attachments[id]); XCTAssertNotEqual(third.directory,second.directory)
        try runtime.synchronize([:]); XCTAssertTrue(runtime.attachments.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath:third.directory.path)); XCTAssertEqual(board.snapshot.availability[id]?.input,.ended)
    }
    func testSessionChangeReplacesAttachmentAndRevokesOldCredential() throws {
        let (board,runtime,_,id)=try fixture(),session=UUID()
        try runtime.synchronize([id:observation(pid:42,birth:100,session:session)])
        let first=try XCTUnwrap(runtime.attachments[id])
        let credential=try JSONDecoder().decode(CollaborationBoard.Credential.self,from:Data(contentsOf:first.directory.appendingPathComponent("credential.json")))
        try board.hello(credential)
        XCTAssertTrue(board.snapshot.availability[id]?.contractAcknowledged == true)
        try runtime.synchronize([id:observation(pid:42,birth:100,session:UUID())])
        let second=try XCTUnwrap(runtime.attachments[id])
        XCTAssertNotEqual(second.processIdentity,first.processIdentity)
        XCTAssertNotEqual(second.directory,first.directory)
        XCTAssertFalse(FileManager.default.fileExists(atPath:first.directory.path))
        XCTAssertThrowsError(try board.hello(credential))
        XCTAssertFalse(board.snapshot.availability[id]?.contractAcknowledged ?? true)
    }
    func testShellAndRemoteBindingNeverCreateLocalCapability() throws {
        let (board,runtime,directory,id)=try fixture()
        try runtime.synchronize([id:observation(shell:true)]); XCTAssertTrue(runtime.attachments.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath:directory.appendingPathComponent("run").path))
        var graph=board.snapshot.engine.graph; graph.members[0].binding?.hostID="remote-host"; try board.updateGraph(graph)
        try runtime.synchronize([id:observation()]); XCTAssertTrue(runtime.attachments.isEmpty)
    }
    func testStopRemovesOnlyOwnRunAndRevokesEvenWhenStorageFails() throws {
        let (board,runtime,directory,id)=try fixture()
        try runtime.synchronize([id:observation()]); let entry=try XCTUnwrap(runtime.attachments[id]),run=entry.directory.deletingLastPathComponent()
        let other=run.deletingLastPathComponent().appendingPathComponent("other-owner")
        try FileManager.default.createDirectory(at:other,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let credential=try JSONDecoder().decode(CollaborationBoard.Credential.self,from:Data(contentsOf:entry.directory.appendingPathComponent("credential.json")))
        let state=directory.appendingPathComponent("state/board-state.json")
        try FileManager.default.removeItem(at:state); try FileManager.default.createDirectory(at:state,withIntermediateDirectories:false)
        runtime.stop(); runtime.stop()
        XCTAssertThrowsError(try board.hello(credential)); XCTAssertFalse(FileManager.default.fileExists(atPath:run.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:other.path)); XCTAssertThrowsError(try runtime.synchronize([id:observation()]))
    }
    func testUnsafeRuntimeBaseIsRejectedWithoutFollowingLinkOrChangingPermissions() throws {
        let (board,_,directory,id)=try fixture(),unsafe=directory.appendingPathComponent("unsafe"),target=directory.appendingPathComponent("target")
        try FileManager.default.createDirectory(at:target,withIntermediateDirectories:false,attributes:[.posixPermissions:0o755])
        try FileManager.default.createSymbolicLink(at:unsafe,withDestinationURL:target)
        let runtime=BoardLocalRuntime(board:board,executable:URL(fileURLWithPath:"/bin/true"),base:unsafe); defer { runtime.stop() }
        XCTAssertThrowsError(try runtime.synchronize([id:observation()])); XCTAssertTrue(runtime.attachments.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:target.path).isEmpty)
    }
}
