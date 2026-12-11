import Foundation

/// An explicit user choice for an otherwise unrecognized local process. It is
/// ephemeral, is not official-binary attestation and never asserts input-idle.
public struct AgentProcessDeclaration:Equatable {
    public let memberID:UUID,binding:CollaborationGraph.Binding,tool:CollaborationGraph.Tool,observation:AgentProcessObservation
    public init?(member:CollaborationGraph.Member,processes:[AgentProcessObservation]) {
        guard let binding=member.binding,binding.hostID==nil,member.tool != .custom else { return nil }
        let candidates=processes.filter { !$0.isShell }
        guard candidates.count==1,let candidate=candidates.first,candidate.suggestedTool==nil else { return nil }
        memberID=member.id;self.binding=binding;tool=member.tool;observation=candidate
    }
    public func matches(member:CollaborationGraph.Member,processes:[AgentProcessObservation])->Bool {
        member.id==memberID && member.binding==binding && member.tool==tool &&
        processes.contains(observation) && processes.allSatisfy { $0.suggestedTool==nil }
    }
}
