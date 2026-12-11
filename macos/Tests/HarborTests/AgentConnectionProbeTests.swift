import Foundation
import XCTest
import HarborNetworkTestSupport
@testable import HarborKit

final class AgentConnectionProbeTests:XCTestCase {
    private func plan(_ server:LoopbackHTTPServer,tool:CollaborationGraph.Tool = .codex,credential:Bool=true) throws -> AgentConnectionRequest {
        let base=tool == .codex ? "OPENAI_BASE_URL" : tool == .claude ? "ANTHROPIC_BASE_URL" : "GOOGLE_GEMINI_BASE_URL"
        let key=tool == .codex ? "OPENAI_API_KEY" : tool == .claude ? "ANTHROPIC_API_KEY" : "GEMINI_API_KEY"
        var configuration=AgentLaunchConfiguration();configuration.variables=[.init(key:base,value:server.baseURL+(tool == .codex ? "/v1" : ""))]
        if credential { configuration.variables.append(.init(key:key,secretID:"fixture")) }
        return try .prepare(tool:tool,configuration:configuration,inherited:[:],secret:{ _ in "fixture-only-api-key" })
    }
    private func run(_ request:AgentConnectionRequest,timeout:TimeInterval=3,action:((AgentConnectionProbe)->Void)?=nil) -> Result<AgentModelCatalog,AgentConnectionFailure> {
        let finished=expectation(description:"HTTP probe"),quiet=expectation(description:"one completion");quiet.isInverted=true
        var result:Result<AgentModelCatalog,AgentConnectionFailure>?,count=0
        let probe=AgentConnectionProbe.start(request,timeout:timeout) { value in
            XCTAssertTrue(Thread.isMainThread);count += 1;if count==1 { result=value;finished.fulfill() } else { quiet.fulfill() }
        }
        action?(probe);wait(for:[finished],timeout:5);probe.cancel();wait(for:[quiet],timeout:0.05)
        return result ?? .failure(.network)
    }
    func testActualHTTPPreservesProviderHeadersAndModelsWithoutStartingAConversation() throws {
        for tool in [CollaborationGraph.Tool.codex,.claude,.gemini] {
            let body=tool == .gemini ? "{\"models\":[{\"name\":\"models/fixture-model\",\"displayName\":\"Fixture\"}]}" : "{\"data\":[{\"id\":\"fixture-model\",\"display_name\":\"Fixture\"}]}"
            let server=try LoopbackHTTPServer { _ in .init(json:body) };defer { server.stop() }
            let request=try plan(server,tool:tool);XCTAssertFalse(String(reflecting:request).contains("fixture-only-api-key"))
            let result=try run(request).get();XCTAssertEqual(result.models,[.init(id:"fixture-model",name:"Fixture")]);XCTAssertTrue(result.usedCredential);XCTAssertFalse(result.limited)
            let received=try XCTUnwrap(server.requests.first);XCTAssertEqual(server.requests.count,1);XCTAssertEqual(received.method,"GET")
            XCTAssertEqual(received.path,tool == .gemini ? "/v1beta/models" : "/v1/models")
            XCTAssertEqual(received.headers[tool == .codex ? "authorization" : tool == .claude ? "x-api-key" : "x-goog-api-key"],tool == .codex ? "Bearer fixture-only-api-key" : "fixture-only-api-key")
            if tool == .claude { XCTAssertEqual(received.headers["anthropic-version"],"2023-06-01") }
        }
    }
    func testAuthPermissionQuotaRateLimitAndUnsupportedCatalogRemainDistinct() throws {
        let fixtures:[(Int,String,AgentConnectionFailure)]=[(401,"{}",.authentication),(403,"{}",.permission),(402,"{}",.quota),
            (429,"{\"error\":{\"code\":\"insufficient_quota\"}}",.quota),(404,"{}",.unsupportedCatalog),(405,"{}",.unsupportedCatalog),(503,"{}",.http(503))]
        for (status,body,expected) in fixtures {
            let server=try LoopbackHTTPServer { _ in .init(status:status,json:body) };defer { server.stop() }
            if case .failure(let error)=run(try plan(server)) { XCTAssertEqual(error,expected) } else { XCTFail("Expected a rejected catalog request") }
        }
        let limited=try LoopbackHTTPServer { _ in .init(status:429,json:"{}",headers:["Retry-After":"30"]) };defer { limited.stop() }
        if case .failure(.rateLimited(let date))=run(try plan(limited)) { XCTAssertEqual(try XCTUnwrap(date).timeIntervalSinceNow,30,accuracy:2) } else { XCTFail("Expected explicit rate-limit metadata") }
    }
    func testRedirectNeverForwardsCredentialsAndBodyLimitsApplyWithAndWithoutLength() throws {
        let target=try LoopbackHTTPServer { _ in .init(json:"{\"data\":[]}") };defer { target.stop() }
        let redirect=try LoopbackHTTPServer { _ in .init(status:302,headers:["Location":target.baseURL+"/other"],body:Data()) };defer { redirect.stop() }
        if case .failure(.http(302))=run(try plan(redirect)) {} else { XCTFail("Expected explicit redirect rejection") };XCTAssertTrue(target.requests.isEmpty)
        for length in [false,true] {
            let server=try LoopbackHTTPServer { _ in .init(headers:length ? ["Content-Length":"300000"] : [:],body:Data(repeating:32,count:300000),omitLength:!length) };defer { server.stop() }
            if case .failure(.tooLarge)=run(try plan(server)) {} else { XCTFail("Expected a bounded response") }
        }
    }
    func testCancellationTimeoutInvalidJSONAndTruncatedCatalog() throws {
        let slow=try LoopbackHTTPServer { _ in .init(json:"{\"data\":[]}",delay:1) };defer { slow.stop() }
        if case .failure(.cancelled)=run(try plan(slow),action:{ $0.cancel() }) {} else { XCTFail("Expected cancellation") }
        if case .failure(.timeout)=run(try plan(slow),timeout:0.2) {} else { XCTFail("Expected a timeout") }
        let invalid=try LoopbackHTTPServer { _ in .init(json:"{\"data\":[{\"name\":\"no-id\"}]}") };defer { invalid.stop() }
        if case .failure(.invalidResponse)=run(try plan(invalid)) {} else { XCTFail("Expected schema rejection") }
        let body=try JSONSerialization.data(withJSONObject:["data":(0..<140).map { ["id":"model-\($0)"] }])
        let many=try LoopbackHTTPServer { _ in .init(body:body) };defer { many.stop() }
        let result=try run(try plan(many,credential:false)).get();XCTAssertEqual(result.models.count,128);XCTAssertTrue(result.limited);XCTAssertFalse(result.usedCredential)
    }
    func testEnvironmentSourcesAndRejectedPlansDoNotResolveOverriddenCredentials() throws {
        var configuration=AgentLaunchConfiguration();configuration.profileID=UUID();configuration.variables=[.init(key:"OPENAI_API_KEY",secretID:"current")]
        let profile:[AgentLaunchConfiguration.Variable]=[.init(key:"OPENAI_API_KEY",secretID:"obsolete"),.init(key:"OPENAI_BASE_URL",value:"http://127.0.0.1:1/v1")]
        var reads:[String]=[]
        _=try AgentConnectionRequest.prepare(tool:.codex,configuration:configuration,inherited:[:],profile:profile) { id in reads.append(id);return "fixture-only-api-key" }
        XCTAssertEqual(reads,["current"])
        XCTAssertThrowsError(try AgentConnectionRequest.prepare(tool:.codex,configuration:configuration,inherited:[:],secret:{ _ in XCTFail("Missing profile must not resolve a credential");return "" }))
        configuration.hostID="remote"
        XCTAssertThrowsError(try AgentConnectionRequest.prepare(tool:.codex,configuration:configuration,inherited:[:],secret:{ _ in XCTFail("Remote test must not resolve local credentials");return "" }))
        for base in ["http://example.invalid/v1","https://user:password@example.invalid/v1","https://example.invalid/v1?key=hidden","file:///tmp/models"] {
            var candidate=AgentLaunchConfiguration();candidate.variables=[.init(key:"OPENAI_BASE_URL",value:base)]
            XCTAssertThrowsError(try AgentConnectionRequest.prepare(tool:.codex,configuration:candidate,inherited:[:],secret:{ _ in "" }))
        }
    }
    func testHTTPAuthenticationChallengeDoesNotFallBackAndGeminiUsesTheEffectiveKey() throws {
        let challenge=try LoopbackHTTPServer { _ in .init(status:401,json:"{}",headers:["WWW-Authenticate":"Basic realm=\"fixture\""]) };defer { challenge.stop() }
        if case .failure(.authentication)=run(try plan(challenge)) {} else { XCTFail("Expected explicit authentication failure") }
        XCTAssertEqual(challenge.requests.count,1)
        let server=try LoopbackHTTPServer { _ in .init(json:"{\"models\":[{\"name\":\"models/test\"}]}") };defer { server.stop() }
        var configuration=AgentLaunchConfiguration();configuration.variables=[.init(key:"GOOGLE_GEMINI_BASE_URL",value:server.baseURL)]
        let request=try AgentConnectionRequest.prepare(tool:.gemini,configuration:configuration,inherited:["GEMINI_API_KEY":"","GOOGLE_API_KEY":"fixture-google-key"],secret:{ _ in "unused" })
        XCTAssertEqual(try run(request).get().models.first?.id,"test");XCTAssertEqual(server.requests.first?.headers["x-goog-api-key"],"fixture-google-key")
    }
}
