import Foundation

/// Owner actions are separate from Agent deliveries and votes. They never
/// impersonate a member or manufacture an acknowledgment/input observation.
public struct BoardWorkAction:Codable,Equatable {
    public enum Kind:String,Codable { case approve,repair,invite }
    public let id:UUID,kind:Kind,workID:UUID,workName:String,round:Int,reason:String,createdAt:Date
    public let targetID:UUID?,targetName:String?
    public let sharedWithRepairTeam:Bool?
    public let phaseBefore:CollaborationEngine.Phase,phaseAfter:CollaborationEngine.Phase,roundAfter:Int
    static func validReason(_ reason:String)->Bool {
        !reason.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && reason.utf8.count<=4096 &&
        !reason.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\t" }
    }
    func validate() throws {
        guard (1...1_000_000).contains(round),(1...1_000_000).contains(roundAfter),
              !workName.isEmpty,workName.utf8.count<=512,!workName.contains("\u{0}"),Self.validReason(reason),
              createdAt.timeIntervalSince1970.isFinite,
              (kind == .repair) == (targetID != nil),
              sharedWithRepairTeam != true || kind == .repair,
              targetID.map({ _ in targetName.map { !$0.isEmpty && $0.utf8.count<=512 && !$0.contains("\u{0}") } ?? false }) ?? (targetName==nil) else { throw CollaborationError.invalidMessage }
    }
}
