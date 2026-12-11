import Foundation
import XCTest
@testable import HarborKit

final class AgentProcessDeclarationTests:XCTestCase {
    func testConfirmationPinsTheObservedProcessBindingAndChosenToolWithoutChangingDetection() throws {
        var member=CollaborationGraph.Member(name:"Node CLI",tool:.claude,binding:.init(tabID:UUID(),paneID:UUID()))
        let process=try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:42,birth:100,name:"node"))
        let declaration=try XCTUnwrap(AgentProcessDeclaration(member:member,processes:[process]))
        XCTAssertTrue(declaration.matches(member:member,processes:[process]));XCTAssertNil(process.suggestedTool)
        let helper=try XCTUnwrap(AgentProcessObservation(sessionID:process.sessionID,pid:43,birth:110,name:"helper"))
        XCTAssertTrue(declaration.matches(member:member,processes:[process,helper]),"A helper does not replace the explicitly selected process")
        member.tool = .gemini;XCTAssertFalse(declaration.matches(member:member,processes:[process]));member.tool = .claude
        member.binding?.paneID=UUID();XCTAssertFalse(declaration.matches(member:member,processes:[process]))
    }
    func testShellRemoteAmbiguousAndAlreadyRecognizedProcessesCannotBeManuallyGuessed() throws {
        var member=CollaborationGraph.Member(name:"Member",tool:.claude,binding:.init(tabID:UUID(),paneID:UUID()))
        let session=UUID(),shell=try XCTUnwrap(AgentProcessObservation(sessionID:session,pid:10,birth:100,name:"zsh",isShell:true))
        let node=try XCTUnwrap(AgentProcessObservation(sessionID:session,pid:11,birth:100,name:"node"))
        let other=try XCTUnwrap(AgentProcessObservation(sessionID:session,pid:12,birth:100,name:"node"))
        let known=try XCTUnwrap(AgentProcessObservation(sessionID:session,pid:13,birth:100,name:"codex"))
        XCTAssertNil(AgentProcessDeclaration(member:member,processes:[shell]));XCTAssertNil(AgentProcessDeclaration(member:member,processes:[node,other]))
        XCTAssertNil(AgentProcessDeclaration(member:member,processes:[known]));XCTAssertNil(AgentProcessDeclaration(member:member,processes:[node,known]))
        XCTAssertNotNil(AgentProcessDeclaration(member:member,processes:[shell,node]))
        member.binding?.hostID="remote";XCTAssertNil(AgentProcessDeclaration(member:member,processes:[node]))
    }
    func testReplacementSessionsBirthTimesExecutablesAndKnownChildInvalidateTheChoice() throws {
        let member=CollaborationGraph.Member(name:"Member",binding:.init(tabID:UUID(),paneID:UUID()))
        let process=try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:42,birth:100,name:"node"))
        let declaration=try XCTUnwrap(AgentProcessDeclaration(member:member,processes:[process]))
        for replacement in [AgentProcessObservation(sessionID:UUID(),pid:42,birth:100,name:"node"),AgentProcessObservation(sessionID:process.sessionID,pid:42,birth:101,name:"node"),AgentProcessObservation(sessionID:process.sessionID,pid:42,birth:100,name:"other")] {
            XCTAssertFalse(declaration.matches(member:member,processes:[try XCTUnwrap(replacement)]))
        }
        let child=try XCTUnwrap(AgentProcessObservation(sessionID:process.sessionID,pid:50,birth:120,name:"codex"))
        XCTAssertFalse(declaration.matches(member:member,processes:[process,child]));XCTAssertFalse(declaration.matches(member:member,processes:[]))
    }
}
