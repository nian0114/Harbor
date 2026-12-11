import Foundation
import Darwin
import XCTest
@testable import HarborKit

final class AgentLibraryTests:XCTestCase {
    private func store() -> AgentLibraryStore {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at:directory) }; return .init(directory:directory)
    }
    func testProfilesPersistNamesCandidatesAndVaultReferencesWithPrivateAtomicWrites() throws {
        let store=store(),profile=AgentConnectionProfile(name:"Private provider",tool:.claude,variables:[.init(key:"ANTHROPIC_BASE_URL",value:"https://example.invalid"),.init(key:"ANTHROPIC_AUTH_TOKEN",secretID:"vault-reference")],models:[.init(id:"third-party-id",name:"Display name")],estimatedCooldownSeconds:18000)
        try store.update { $0.profiles.append(profile) }
        let stored=try AgentLibraryStore(directory:store.directory).read()
        XCTAssertEqual(try stored.profile(profile.id,tool:.claude),profile)
        XCTAssertThrowsError(try stored.profile(profile.id,tool:.codex))
        let bytes=try String(contentsOf:store.directory.appendingPathComponent("agent-library.json"),encoding:.utf8)
        XCTAssertTrue(bytes.contains("vault-reference")); XCTAssertFalse(bytes.contains("resolved-token"))
        for (path,mode) in [(store.directory,0o700),(store.directory.appendingPathComponent("agent-library.json"),0o600)] {
            let attributes=try FileManager.default.attributesOfItem(atPath:path.path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue,mode)
        }
    }
    func testIndependentOwnersRereadLatestBeforeEditingAndFailuresKeepPreviousBytes() throws {
        let first=store(),second=AgentLibraryStore(directory:first.directory)
        XCTAssertTrue(try second.read().profiles.isEmpty)
        let a=AgentConnectionProfile(name:"A",tool:.codex),b=AgentConnectionProfile(name:"B",tool:.claude)
        try first.update { $0.profiles.append(a) }; try second.update { $0.profiles.append(b) }
        XCTAssertEqual(try first.read().profiles,[a,b])
        let file=first.directory.appendingPathComponent("agent-library.json"),before=try Data(contentsOf:file)
        XCTAssertThrowsError(try second.update { $0.profiles[0].variables=[.init(key:"API_KEY",value:"resolved-token")] })
        XCTAssertEqual(try Data(contentsOf:file),before)
        try first.update { $0.profiles.removeAll { $0.id == a.id } }
        XCTAssertThrowsError(try first.read().profile(a.id,tool:.codex),"Deleting a profile cannot silently choose inherited credentials")
    }
    func testUnsafeAndCorruptFilesAreRejectedWithoutReplacingTheirContent() throws {
        let store=store(); try store.update { _ in }
        let file=store.directory.appendingPathComponent("agent-library.json")
        try Data("broken json".utf8).write(to:file)
        XCTAssertThrowsError(try store.update { $0.profiles=[] })
        XCTAssertEqual(try String(contentsOf:file,encoding:.utf8),"broken json")
        try FileManager.default.removeItem(at:file)
        let target=store.directory.appendingPathComponent("target"); try Data("target bytes".utf8).write(to:target)
        try FileManager.default.createSymbolicLink(at:file,withDestinationURL:target)
        XCTAssertThrowsError(try store.read()); XCTAssertThrowsError(try store.update { _ in })
        XCTAssertEqual(try String(contentsOf:target,encoding:.utf8),"target bytes")
    }
    func testSavingCombinedEnvironmentPreservesDisabledOverridesAndExplicitRemovals() throws {
        let base:[AgentLaunchConfiguration.Variable]=[.init(key:"BASE",value:"profile"),.init(key:"DROP",value:"profile"),.init(key:"TOKEN",secretID:"obsolete")]
        let member:[AgentLaunchConfiguration.Variable]=[.init(key:"BASE",value:"disabled",enabled:false),.init(key:"DROP",removed:true),.init(key:"TOKEN",removed:true),.init(key:"EXTRA",value:"member")]
        var configuration=AgentLaunchConfiguration(); configuration.variables=member
        let before=try configuration.environment(inherited:["DROP":"inherited"],profile:base,secret:{ _ in XCTFail("Unused credential must not resolve"); return "" })
        configuration.variables=[]
        let after=try configuration.environment(inherited:["DROP":"inherited"],profile:AgentConnectionProfile.overlay(base,with:member),secret:{ _ in XCTFail("Unused credential must not resolve"); return "" })
        XCTAssertEqual(before,["BASE":"profile","EXTRA":"member"]); XCTAssertEqual(after,before)
    }
    func testPersonalPromptBodiesAndVersionsPersistWhileOldProfileOnlyLibrariesDecode() throws {
        let legacy=try JSONDecoder().decode(AgentLibrary.self,from:Data(#"{"schema":1,"profiles":[]}"#.utf8))
        XCTAssertNil(legacy.prompts)
        let store=store(),template=AgentPromptTemplate(name:"Personal review",role:.testing,prompt:"Check independently and attach evidence.")
        try store.update { $0.prompts=[template] }
        XCTAssertEqual(try store.read().prompts,[template])
        try store.update { $0.prompts?[0].prompt="New review draft"; $0.prompts?[0].version=2 }
        XCTAssertEqual(try store.read().prompts?.first?.version,2)
        let before=try Data(contentsOf:store.directory.appendingPathComponent("agent-library.json"))
        XCTAssertThrowsError(try store.update { $0.prompts?[0].prompt="" })
        XCTAssertEqual(try Data(contentsOf:store.directory.appendingPathComponent("agent-library.json")),before)
        try store.update { $0.prompts=[] }; XCTAssertTrue(try store.read().prompts?.isEmpty == true)
    }
}
