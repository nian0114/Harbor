import Foundation
import XCTest
@testable import HarborKit

final class CollaborationGraphTests: XCTestCase {
    private func chain() throws -> CollaborationGraph {
        var graph = CollaborationGraph()
        graph.works = ["A","B","C","D"].map { .init(name:$0) }
        for i in 0..<3 { try graph.connect(.init(from:graph.works[i].id,to:graph.works[i+1].id)) }
        return graph
    }
    func testPassDependenciesRejectCyclesButExplicitReworkCanLoop() throws {
        var graph = try chain(),before = graph
        let a = graph.works[0].id,d = graph.works[3].id
        XCTAssertThrowsError(try graph.connect(.init(from:d,to:a)))
        XCTAssertEqual(graph,before)
        try graph.transaction { $0.works[3].reworkTarget = a; $0.works[1].reworkTarget = $0.works[1].id }
        XCTAssertEqual(graph.downstream(a),Set(graph.works.dropFirst().map(\.id)))
        before = graph
        try graph.transaction { $0.works[3].position = .init(x:-100,y:-200) }
        XCTAssertEqual(graph.edges,before.edges,"Position alone must never change order")
        try graph.removeWork(graph.works[1].id)
        XCTAssertEqual(graph.downstream(a),[])
    }
    func testEndpointReconnectionIsAtomicRejectsCyclesAndKeepsReworkConflicts() throws {
        var original=try chain(); let a=original.works[0].id,b=original.works[1].id,c=original.works[2].id,d=original.works[3].id
        original.works[3].reworkTarget=a; original.works[1].reworkTarget=c
        let editor=try CollaborationEditor(original),edge=CollaborationGraph.Edge(from:a,to:b)
        try editor.edit { try $0.reconnect(edge,to:.init(from:a,to:c)) }
        XCTAssertEqual(editor.graph.downstream(a),[c,d]); editor.undo(); XCTAssertEqual(editor.graph,original)
        for replacement in [CollaborationGraph.Edge(from:d,to:b),.init(from:b,to:b),.init(from:b,to:c)] {
            XCTAssertThrowsError(try editor.edit { try $0.reconnect(edge,to:replacement) }); XCTAssertEqual(editor.graph,original)
        }
        try editor.edit { try $0.reconnectRework(.init(from:d,to:a),to:.init(from:d,to:d)) }
        XCTAssertEqual(editor.graph.work(d)?.reworkTarget,d); editor.undo(); XCTAssertEqual(editor.graph,original)
        XCTAssertThrowsError(try editor.edit { try $0.reconnectRework(.init(from:d,to:a),to:.init(from:b,to:a)) })
        XCTAssertEqual(editor.graph,original,"Moving a source cannot silently replace another work's rework route")
        try editor.edit { try $0.reconnectRework(.init(from:d,to:a),to:.init(from:a,to:c)) }
        XCTAssertNil(editor.graph.work(d)?.reworkTarget); XCTAssertEqual(editor.graph.work(a)?.reworkTarget,c)
        editor.undo(); XCTAssertEqual(editor.graph,original)
    }
    func testConnectedInsertionAndUndoAreOneAtomicDesignOperation() throws {
        let original = try chain(),editor = try CollaborationEditor(original)
        let a = original.works[0].id,b = original.works[1].id,c = original.works[2].id,d = original.works[3].id
        try editor.edit { try $0.insert(b,on:.init(from:c,to:d),at:.init(x:800,y:100)) }
        XCTAssertEqual(Set(editor.graph.edges),Set([.init(from:a,to:c),.init(from:c,to:b),.init(from:b,to:d)]))
        XCTAssertEqual(editor.graph.works[1].position,.init(x:800,y:100))
        let inserted = editor.graph
        editor.undo(); XCTAssertEqual(editor.graph,original)
        editor.redo(); XCTAssertEqual(editor.graph,inserted)
        XCTAssertThrowsError(try editor.edit { try $0.connect(.init(from:d,to:a)) })
        XCTAssertEqual(editor.graph,inserted)
        editor.undo(); try editor.edit { $0.goal = "New branch" }; XCTAssertFalse(editor.canRedo)
    }
    func testMemberMovementCopiesPromptsAndClearsInvalidLeaderWithoutDuplicatingIdentity() throws {
        var graph = try chain()
        let member = CollaborationGraph.Member(name:"Same visible name"),other = CollaborationGraph.Member(name:"Same visible name")
        graph.members = [member,other]
        let a = graph.works[0].id,b = graph.works[1].id
        try graph.assign(member.id,to:a)
        try graph.transaction { g in g.works[0].leaderID = member.id; g.works[0].assignments[0].prompt = "Keep edited role"; g.works[1].kind = .review }
        let editor = try CollaborationEditor(graph)
        try editor.edit { try $0.assign(member.id,to:b,duty:.onDemand,from:a) }
        XCTAssertTrue(editor.graph.works[0].assignments.isEmpty); XCTAssertNil(editor.graph.works[0].leaderID)
        XCTAssertEqual(editor.graph.works[1].assignments[0].prompt,"Keep edited role")
        try editor.edit { try $0.assign(member.id,to:b,duty:.participant,from:b) }
        XCTAssertEqual(editor.graph.works[1].assignments.count,1)
        XCTAssertEqual(editor.graph.works[1].assignments[0].duty,.participant)
        try editor.edit { try $0.assign(member.id,to:a,from:b,copy:true) }
        XCTAssertEqual(editor.graph.works[1].assignments.count,1)
        XCTAssertEqual(editor.graph.members.count,2)
        editor.undo(); editor.undo(); editor.undo(); XCTAssertEqual(editor.graph,graph)
    }
    func testDeletingWorkCleansReworkButPreservesRealSessionBindings() throws {
        var graph = try chain()
        let binding = CollaborationGraph.Binding(tabID:UUID(),paneID:UUID(),hostID:"remote")
        let member = CollaborationGraph.Member(name:"Renamed SSH",binding:binding)
        graph.members = [member]; graph.works[3].reworkTarget = graph.works[1].id
        try graph.assign(member.id,to:graph.works[1].id)
        try graph.removeWork(graph.works[1].id)
        XCTAssertNil(graph.works[2].reworkTarget)
        XCTAssertEqual(graph.members[0].binding,binding)
        graph.members.append(.init(name:"Another alias",binding:.init(tabID:UUID(),paneID:binding.paneID,hostID:"different")))
        XCTAssertThrowsError(try graph.validate())
    }
    func testMovingLeaderIntoOnDemandDutyClearsDesignationAndCanBeUndone() throws {
        var graph=try chain(); let member=CollaborationGraph.Member(name:"Leader")
        graph.members=[member]; graph.works[0].kind = .review
        graph.works[0].assignments=[.init(memberID:member.id)]; graph.works[0].leaderID=member.id
        let editor=try CollaborationEditor(graph),work=graph.works[0].id
        XCTAssertNoThrow(try editor.edit { try $0.assign(member.id,to:work,duty:.onDemand,from:work) })
        XCTAssertNil(editor.graph.works[0].leaderID)
        XCTAssertEqual(editor.graph.works[0].assignments.first?.duty,.onDemand)
        editor.undo(); XCTAssertEqual(editor.graph,graph)
    }
    func testPresetsShareDAGModelAndNeverPretendUnboundMembersAreProcesses() throws {
        for scene in CollaborationGraph.Scenario.allCases {
            let graph = try CollaborationGraph.preset(scene)
            try graph.validate()
            XCTAssertTrue(graph.members.allSatisfy { $0.binding == nil })
            XCTAssertEqual(try JSONDecoder().decode(CollaborationGraph.self,from:JSONEncoder().encode(graph)),graph)
            if scene == .development {
                XCTAssertEqual(graph.works.count,10)
                let planning = graph.works[2].id
                XCTAssertEqual(graph.edges.filter { $0.from == planning }.count,5)
                XCTAssertEqual(graph.upstream(graph.works[8].id).count,5)
                XCTAssertEqual(graph.works[8].assignments.filter { $0.duty == .onDemand }.count,1)
                XCTAssertEqual(graph.works[9].reworkTarget,graph.works[1].id)
            }
        }
    }
    func testLayoutUsesCurrentDependenciesAndRetainsPromptEditsAfterRenaming() throws {
        var graph = try chain(); graph.members = [.init(name:"Member")]
        try graph.assign(graph.members[0].id,to:graph.works[0].id)
        graph.works[0].assignments[0].prompt = "Edited prompt"; graph.works[0].name = "New name"
        let originalEdges = graph.edges
        try graph.arrange()
        XCTAssertEqual(graph.edges,originalEdges)
        XCTAssertEqual(graph.works[0].assignments[0].prompt,"Edited prompt")
        for i in 0..<3 { XCTAssertLessThan(graph.works[i].position.x,graph.works[i+1].position.x) }
        graph.works[0].position.x = .infinity
        XCTAssertThrowsError(try graph.validate())
        graph.works.append(graph.works[1])
        XCTAssertThrowsError(try graph.topologicalOrder(),"Untrusted duplicate IDs must not crash Dictionary construction")
    }
    func testEnvironmentMergeResolvesSecretsOnlyAtLaunchAndHonorsRemoval() throws {
        var config = AgentLaunchConfiguration()
        config.variables = [.init(key:"BASE",value:"member"),.init(key:"DROP",removed:true),.init(key:"TOKEN",secretID:"vault-secret")]
        let bytes = try JSONEncoder().encode(config)
        XCTAssertFalse(String(decoding:bytes,as:UTF8.self).contains("private-token"))
        var lookups:[String] = []
        let env = try config.environment(inherited:["BASE":"inherited","DROP":"yes","PATH":"/bin"],profile:[.init(key:"BASE",value:"profile")]) { id in
            lookups.append(id); return "private-token"
        }
        XCTAssertEqual(env,["BASE":"member","PATH":"/bin","TOKEN":"private-token"])
        XCTAssertEqual(lookups,["vault-secret"])
        config.modelID = "custom-provider-model"
        XCTAssertThrowsError(try config.environment(inherited:[:],profile:[.init(key:"ANTHROPIC_MODEL",value:"other")],secret:{ _ in "" }))
        config.variables.append(.init(key:"ANTHROPIC_MODEL",removed:true))
        XCTAssertNoThrow(try config.environment(inherited:[:],profile:[.init(key:"ANTHROPIC_MODEL",value:"other")],secret:{ _ in "" }))
        config.variables.append(.init(key:"BAD=KEY",value:"x"))
        XCTAssertThrowsError(try config.validate())
        config = AgentLaunchConfiguration(); config.variables = [.init(key:"ANTHROPIC_AUTH_TOKEN",value:"private-token")]
        XCTAssertThrowsError(try config.validate(),"Credential fields must refer to the Vault")
    }
    func testRemovedOrOverriddenProfileSecretsAreNeverReadAndConflictsFailBeforeLookup() throws {
        var config=AgentLaunchConfiguration()
        config.variables=[.init(key:"API_KEY",removed:true),.init(key:"BASE_URL",value:"member")]
        let profile:[AgentLaunchConfiguration.Variable]=[.init(key:"API_KEY",secretID:"deleted-credential"),.init(key:"BASE_URL",secretID:"unused-credential")]
        var lookups=0
        let result=try config.environment(inherited:["API_KEY":"inherited"],profile:profile) { _ in lookups += 1; throw AgentLaunchError.missingCredential }
        XCTAssertEqual(result,["BASE_URL":"member"]); XCTAssertEqual(lookups,0)
        config.modelID="explicit-model"; config.variables=[.init(key:"API_KEY",secretID:"unrelated-credential")]
        XCTAssertThrowsError(try config.environment(inherited:["ANTHROPIC_MODEL":"inherited-model"],profile:[]) { _ in lookups += 1; return "private" })
        XCTAssertEqual(lookups,0,"Check conflicts against the final metadata before resolving any credential")
    }
}
