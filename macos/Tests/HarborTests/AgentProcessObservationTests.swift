import XCTest
@testable import HarborKit

final class AgentProcessObservationTests:XCTestCase {
    func testWrapperChildrenResolveOnlyOneUnambiguousAgentInstance() throws {
        let session=UUID(),wrapper=AgentProcessObservation(sessionID:session,pid:100,birth:1,name:"node")!
        let cli=AgentProcessObservation(sessionID:session,pid:101,birth:2,name:"codex")!
        let helper=AgentProcessObservation(sessionID:session,pid:102,birth:3,name:"rg")!
        XCTAssertEqual(AgentProcessObservation.uniqueAgent(in:[wrapper,helper,cli]),cli)
        XCTAssertNil(AgentProcessObservation.uniqueAgent(in:[wrapper,helper]))
        let second=AgentProcessObservation(sessionID:session,pid:103,birth:4,name:"claude")!
        let native=AgentProcessObservation(sessionID:session,pid:104,birth:5,name:"claude.exe")!
        XCTAssertEqual(native.suggestedTool,.claude)
        XCTAssertNil(AgentProcessObservation.uniqueAgent(in:[second,native]))
        XCTAssertNil(AgentProcessObservation.uniqueAgent(in:[wrapper,cli,second]))
        XCTAssertNil(AgentProcessObservation.uniqueAgent(in:[cli,second]))
        XCTAssertNil(AgentProcessObservation.uniqueAgent(in:[second,cli]))
        XCTAssertEqual(AgentProcessObservation.existingAgent(in:[wrapper,second,cli],identity:cli.identity),cli)
        XCTAssertEqual(AgentProcessObservation.existingAgent(in:[cli,second],identity:cli.identity),cli)
        XCTAssertEqual(AgentProcessObservation.existingAgent(in:[second,cli],identity:cli.identity),cli)
        XCTAssertNil(AgentProcessObservation.existingAgent(in:[wrapper,second],identity:cli.identity))
        XCTAssertNil(AgentProcessObservation.existingAgent(in:[wrapper,second],identity:wrapper.identity))
        XCTAssertNil(AgentProcessObservation.uniqueAgent(in:[]))
    }
    func testExistingAgentRequiresExactPIDBirthSessionAndToolIdentity() throws {
        let session=UUID()
        let original=try XCTUnwrap(AgentProcessObservation(sessionID:session,pid:100,birth:200,name:"claude"))
        let reusedPID=try XCTUnwrap(AgentProcessObservation(sessionID:session,pid:100,birth:201,name:"claude"))
        let changedSession=try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:100,birth:200,name:"claude"))
        let changedTool=try XCTUnwrap(AgentProcessObservation(sessionID:session,pid:100,birth:200,name:"codex"))
        let changedPID=try XCTUnwrap(AgentProcessObservation(sessionID:session,pid:101,birth:200,name:"claude"))
        for other in [reusedPID,changedSession,changedTool,changedPID] {
            XCTAssertNil(AgentProcessObservation.existingAgent(in:[other],identity:original.identity))
        }
        XCTAssertNil(AgentProcessObservation.existingAgent(in:[reusedPID,changedSession,changedTool],identity:original.identity))
        XCTAssertEqual(AgentProcessObservation.existingAgent(in:[reusedPID,original],identity:original.identity),original)
        XCTAssertNil(AgentProcessObservation.existingAgent(in:[],identity:original.identity))
    }
    func testProvenanceIdentitySurvivesSamplingAndChangesWithProcessOrSession() throws {
        let session=UUID(),first=try XCTUnwrap(AgentProcessObservation(sessionID:session,pid:100,birth:200,name:"codex"))
        XCTAssertEqual(first.identity,AgentProcessObservation(sessionID:session,pid:100,birth:200,name:"codex")?.identity)
        for other in [AgentProcessObservation(sessionID:session,pid:100,birth:201,name:"codex"),AgentProcessObservation(sessionID:session,pid:101,birth:200,name:"codex"),AgentProcessObservation(sessionID:UUID(),pid:100,birth:200,name:"codex")] {
            XCTAssertNotEqual(first.identity,other?.identity)
        }
        XCTAssertEqual(first.suggestedTool,.codex)
    }
    func testOnlyKnownExecutableNamesSuggestAnEntryAndNeverAuthorizeInput() throws {
        for name in ["sh","zsh","node","cat","codex ready","echo claude","example-gemini"] {
            XCTAssertNil(AgentProcessObservation(sessionID:UUID(),pid:1,birth:1,name:name)?.suggestedTool)
        }
        XCTAssertNil(AgentProcessObservation(sessionID:UUID(),pid:1,birth:1,name:"codex",isShell:true)?.suggestedTool)
        XCTAssertNil(AgentProcessObservation(sessionID:UUID(),pid:0,birth:1,name:"codex"))
        XCTAssertNil(AgentProcessObservation(sessionID:UUID(),pid:1,birth:0,name:"codex"))
        let candidate=try XCTUnwrap(AgentProcessObservation(sessionID:UUID(),pid:1,birth:1,name:"claude"))
        var availability=AgentAvailability(); availability.processIdentity=candidate.identity
        XCTAssertFalse(availability.canReceive(at:Date()),"Name detection does not assert Agent, channel or input readiness")
    }
}
