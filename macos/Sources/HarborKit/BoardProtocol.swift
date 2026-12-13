import Foundation

public struct BoardStatus:Codable {
    public struct Work:Codable {
        public let id:UUID,name:String,kind:CollaborationGraph.WorkKind,round:Int,phase:CollaborationEngine.Phase,ticket:CollaborationEngine.Ticket?
    }
    public let channel:UUID,memberID:UUID,contractVersion:Int,input:AgentAvailability.Input,works:[Work]
}
public struct BoardTaskContext:Codable {
    public let work:CollaborationGraph.Work,workspaceGoal:String,assignment:CollaborationGraph.Assignment,ticket:CollaborationEngine.Ticket?
}
public struct BoardRPCRequest:Codable {
    public enum Operation:String,Codable { case hello,status,list,pending,read,ack,post,task }
    public var version = 1
    public var operation:Operation,credential:CollaborationBoard.Credential
    public var post:BoardPost?,id:UUID?,after:UUID?
    public init(operation:Operation,credential:CollaborationBoard.Credential) { self.operation=operation; self.credential=credential }
}
public struct BoardRPCReply:Codable {
    public var ok:Bool,version = 1,error:String?
    public var message:BoardMessage?,messages:[BoardMessage]?,detail:String?,status:BoardStatus?,task:BoardTaskContext?
    public init(ok:Bool,error:String? = nil) { self.ok=ok; self.error=error }
}
public final class BoardRPC {
    private let board:CollaborationBoard
    public var didMutate:(()->Void)?
    public init(board:CollaborationBoard) { self.board=board }
    public func handle(_ data:Data) -> Data {
        let reply:BoardRPCReply
        do {
            guard data.count <= BoardSocket.maximumBytes else { throw CollaborationError.invalidMessage }
            let request = try JSONDecoder().decode(BoardRPCRequest.self,from:data)
            guard request.version == 1 else { throw CollaborationError.invalidMessage }
            var result = BoardRPCReply(ok:true),mutated = false
            switch request.operation {
            case .hello: try board.hello(request.credential); mutated = true
            case .status: result.status = try board.status(request.credential)
            case .task:
                guard let id = request.id else { throw CollaborationError.invalidMessage }; result.task = try board.task(id,credential:request.credential)
            case .list,.pending:
                let all = try board.messages(request.credential)
                let start:Int
                if let after = request.after {
                    guard let i = all.firstIndex(where:{ $0.id == after }) else { throw CollaborationError.unauthorized }; start = i+1
                } else { start = 0 }
                let member = request.credential.memberID
                result.messages = Array(all.dropFirst(start).lazy.filter { message in
                    guard request.operation == .pending else { return true }
                    guard let receipt = message.deliveries[member] else { return false }
                    return receipt != .acknowledged
                }.prefix(10))
            case .read:
                guard let id = request.id else { throw CollaborationError.invalidMessage }
                let value = try board.read(id,credential:request.credential); result.message = value.0; result.detail = value.1
            case .ack:
                guard let id = request.id else { throw CollaborationError.invalidMessage }
                mutated = try board.acknowledge(id,credential:request.credential)
            case .post:
                guard let post = request.post else { throw CollaborationError.invalidMessage }
                result.message = try board.post(post,credential:request.credential,at:Date()); mutated = true
            }
            reply = result; if mutated { didMutate?() }
        } catch {
            let code:String
            switch error {
            case CollaborationError.unauthorized: code="unauthorized"
            case CollaborationError.staleRound: code="stale_round"
            case CollaborationError.storage,SessionLayoutError.tooLarge,SessionLayoutError.file(_),is POSIXError: code="storage"
            default: code="invalid_message"
            }
            reply = .init(ok:false,error:code)
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(reply),data.count <= BoardSocket.maximumBytes else { return Data(#"{"ok":false,"version":1,"error":"response_too_large"}"#.utf8) }; return data
    }
}
