import Foundation

public struct BoardStatus:Codable {
    public struct Work:Codable {
        public let id:UUID,name:String,kind:CollaborationGraph.WorkKind,round:Int,phase:CollaborationEngine.Phase,ticket:CollaborationEngine.Ticket?
    }
    public let channel:UUID,memberID:UUID,contractVersion:Int,input:AgentAvailability.Input,works:[Work]
}
public struct BoardTaskContext:Codable {
    public internal(set) var channel:UUID?
    public internal(set) var peerIDs:[UUID]?
    public internal(set) var judgeIDs:[UUID]?
    public struct Target:Codable,Equatable {
        public let workID:UUID,memberIDs:[UUID]
    }
    public internal(set) var deliveryTargets:[Target]?
    public internal(set) var repairTarget:Target?
    public struct InputSummary:Codable,Equatable {
        public let id:UUID,kind:BoardPost.Kind,summary:String,hasDetail:Bool
    }
    public internal(set) var inputSummaries:[InputSummary]?
    public let work:CollaborationGraph.Work,workspaceGoal:String,assignment:CollaborationGraph.Assignment,ticket:CollaborationEngine.Ticket?
    public internal(set) var upstreamMessageIDs:[UUID]?
    public internal(set) var pendingInputIDs:[UUID]?
    public internal(set) var reviewMessageIDs:[UUID]?
    public internal(set) var reviewDecisions:[String:CollaborationEngine.Verdict]?
    public internal(set) var repairMessageIDs:[UUID]?
    public internal(set) var ownerRepairReason:String?
}
public struct BoardRPCRequest:Codable {
    public enum Operation:String,Codable { case hello,status,list,pending,read,ack,post,task,state,codexLimit,opencodeLimit,codebuddyLimit }
    public var retryAfter:Int?
    public var version = 1
    public var operation:Operation,credential:CollaborationBoard.Credential
    public var post:BoardPost?,id:UUID?,after:UUID?
    public var state:RemoteAgentStateEvent?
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
    public func handle(_ data:Data) -> Data { handle(data,bound:nil) }
    func handle(_ data:Data,bound:CollaborationBoard.Credential?) -> Data {
        let reply:BoardRPCReply
        do {
            guard data.count <= BoardSocket.maximumBytes else { throw CollaborationError.invalidMessage }
            let request:BoardRPCRequest
            if let bound {
                let remote = try JSONDecoder().decode(SSHBoardRequest.self,from:data)
                request = try remote.request(for:bound)
                if request.operation != .hello { try board.requireSSHHello(bound) }
            } else {
                request = try JSONDecoder().decode(BoardRPCRequest.self,from:data)
                if request.operation == .state { throw CollaborationError.unauthorized }
            }
            guard request.version == 1, request.retryAfter == nil || request.operation == .opencodeLimit else { throw CollaborationError.invalidMessage }
            var result = BoardRPCReply(ok:true),mutated = false
            switch request.operation {
            case .hello: try board.hello(request.credential); mutated = true
            case .codexLimit,.opencodeLimit,.codebuddyLimit:
                guard let ticket=request.id else { throw CollaborationError.invalidMessage }
                let tool:CollaborationGraph.Tool = request.operation == .codexLimit ? .codex :
                    (request.operation == .opencodeLimit ? .opencode : .codebuddy)
                try board.batchLimit(ticket:ticket,credential:request.credential,at:Date(),
                                     tool:tool,retryAfter:request.retryAfter)
                mutated=true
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
            case .state:
                guard let state = request.state else { throw CollaborationError.invalidMessage }
                mutated = try board.remoteState(state,credential:request.credential,at:Date())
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

private struct SSHBoardRequest:Decodable {
    let version:Int
    let retryAfter:Int?
    let operation:BoardRPCRequest.Operation
    let id,after:UUID?
    let post:BoardPost?
    let state:RemoteAgentStateEvent?

    func request(for credential:CollaborationBoard.Credential) throws -> BoardRPCRequest {
        guard version == 1,
              (post != nil) == (operation == .post),
              (id != nil) == [.task,.read,.ack,.codexLimit,.opencodeLimit,.codebuddyLimit].contains(operation),
              (state != nil) == (operation == .state),
              after == nil || operation == .list || operation == .pending else {
            throw CollaborationError.invalidMessage
        }
        var request = BoardRPCRequest(operation:operation,credential:credential)
        request.id = id
        request.retryAfter = retryAfter
        request.post = post
        request.after = after
        request.state = state
        return request
    }
}

/// One authenticated SSH attachment. Never transmit the local capability
/// to the remote process, even when returning an error.
public final class SSHBoardChannel {
    private let board:CollaborationBoard
    private let rpc:BoardRPC
    private let credential:CollaborationBoard.Credential

    public init(board:CollaborationBoard,member:UUID,binding:CollaborationGraph.Binding,process:UUID,
                tool:CollaborationGraph.Tool? = nil) throws {
        self.board = board
        rpc = BoardRPC(board:board)
        credential = try board.registerSSH(member:member,binding:binding,process:process,tool:tool)
    }

    public func handle(_ payload:Data) -> Data {
        rpc.handle(payload,bound:credential)
    }

    public func close() throws { try board.disconnectSSH(credential) }
    deinit { try? close() }
}
