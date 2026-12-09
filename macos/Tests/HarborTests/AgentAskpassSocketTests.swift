import Foundation
import XCTest
@testable import HarborKit

final class AgentAskpassSocketTests: XCTestCase {
    func testStoppingTheBrokerRejectsAnOutstandingRequestWithoutWaitingForTheUI() throws {
        let directory = URL(fileURLWithPath:"/tmp/hb-askpass-test-"+UUID().uuidString.prefix(12))
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let server = AgentAskpassSocket(),path = directory.appendingPathComponent("ask.sock").path
        defer { server.stop(); try? FileManager.default.removeItem(at:directory) }
        let received = expectation(description:"request received"),cancelled = expectation(description:"request cancelled")
        try server.start(path:path) { _,_,_ in received.fulfill() }
        DispatchQueue.global().async {
            XCTAssertNil(AgentAskpassSocket.request(path:path,token:"pending",prompt:"fixture")); cancelled.fulfill()
        }
        wait(for:[received],timeout:2); server.stop(); wait(for:[cancelled],timeout:2)
    }
    func testPrivateBrokerReturnsOnlyTheAuthorizedRequestAndHasRestrictedPermissions() throws {
        let directory = URL(fileURLWithPath:"/tmp/hb-askpass-test-"+UUID().uuidString.prefix(12))
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let server = AgentAskpassSocket(),path = directory.appendingPathComponent("ask.sock").path
        defer { server.stop(); try? FileManager.default.removeItem(at:directory) }
        try server.start(path:path) { token,prompt,reply in reply(token == "known" && prompt == "fixture" ? "authorized reply" : nil) }
        XCTAssertEqual(AgentAskpassSocket.request(path:path,token:"known",prompt:"fixture"),"authorized reply")
        XCTAssertNil(AgentAskpassSocket.request(path:path,token:"unknown",prompt:"fixture"))
        let attributes = try FileManager.default.attributesOfItem(atPath:path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue,0o600)
        XCTAssertNil(AgentAskpassSocket.request(path:String(repeating:"a",count:200),token:"known",prompt:"fixture"))
    }
}
