import Foundation
import Darwin

/// Owns the local socket returned by hb_ssh_board_open. The SSH worker owns
/// the other endpoint. No reads or writes go through the interactive PTY.
public final class SSHBoardLink {
    public enum State:Equatable {
        case connecting, ready(String), closed
    }
    private struct Greeting:Decodable {
        let version:Int
        let socket:String
    }
    public let binding:CollaborationGraph.Binding
    public let sessionID:UUID
    public let endpoint:String
    public let tool:CollaborationGraph.Tool
    private let lock = NSLock()
    private let source:DispatchSourceRead
    private var channel:SSHBoardChannel?
    private var current = State.connecting
    public var state:State {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    public init(fd:Int32,board:CollaborationBoard,member:UUID,binding:CollaborationGraph.Binding,
                sessionID:UUID,endpoint:String,tool:CollaborationGraph.Tool) {
        self.tool = tool
        self.binding = binding
        self.sessionID = sessionID
        self.endpoint = endpoint
        let queue = DispatchQueue(label:"harbor.board.ssh")
        source = DispatchSource.makeReadSource(fileDescriptor:fd,queue:queue)
        source.setCancelHandler { Darwin.close(fd) }
        source.setEventHandler { [weak self] in
            guard let self else { return }
            do {
                let data = try BoardSocket.receive(fd)
                if self.state == .connecting {
                    let path = try Self.socketPath(data)
                    self.lock.lock()
                    defer { self.lock.unlock() }
                    guard self.current == .connecting, !endpoint.isEmpty else { throw CollaborationError.unauthorized }
                    self.channel = try SSHBoardChannel(board:board,member:member,binding:binding,process:sessionID,tool:tool)
                    self.current = .ready(path)
                } else {
                    self.lock.lock()
                    let channel = self.channel
                    self.lock.unlock()
                    guard let channel else { return }
                    try BoardSocket.send(channel.handle(data),to:fd)
                }
            } catch { self.close() }
        }
        source.resume()
        queue.asyncAfter(deadline:.now()+10) { [weak self] in
            if self?.state == .connecting { self?.close() }
        }
    }

    static func socketPath(_ data:Data) throws -> String {
        let hello = try JSONDecoder().decode(Greeting.self,from:data)
        let path = hello.socket
        let components = path.split(separator:"/",omittingEmptySubsequences:false)
        guard hello.version == 1, path.utf8.count < 108, path.hasPrefix("/"),
              path.rangeOfCharacter(from:.controlCharacters) == nil,
              components.count >= 3, components.last == "board",
              !components.dropFirst().contains(where:{ $0.isEmpty || $0 == "." || $0 == ".." }),
              components[components.count-2].range(of:#"^\.hb-[a-z0-9_]{8}$"#,options:.regularExpression) != nil
        else { throw CollaborationError.invalidMessage }
        return path
    }

    public var command:String? {
        guard case .ready(let path) = state else { return nil }
        let quoted = "'" + path.replacingOccurrences(of:"'",with:"'\\''") + "'"
        return "python3 -I \"$HOME/.local/lib/harbor/harbor_board.py\" --socket " + quoted
    }

    public func close() {
        lock.lock()
        guard current != .closed else { lock.unlock(); return }
        current = .closed
        let old = channel
        channel = nil
        lock.unlock()
        // Cancellation waits for the current handler, which may be polling a partial frame.
        Darwin.shutdown(Int32(source.handle),SHUT_RDWR)
        source.cancel()
        try? old?.close()
    }

    deinit { close() }
}
