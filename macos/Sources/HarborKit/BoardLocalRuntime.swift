import Foundation
import Darwin

/// Ephemeral local transport owned by one workspace. Only process observations
/// supplied by the native owner can issue a capability; hello is not input-idle.
/// Call lifecycle methods from the owner's serial queue (AppKit uses main).
public final class BoardLocalRuntime {
    public struct Attachment:Equatable {
        public let memberID:UUID,processIdentity:UUID,binding:CollaborationGraph.Binding,tool:CollaborationGraph.Tool
        public let directory:URL,contract:URL,helper:URL,contractText:String
        public var command:String { BoardLocalRuntime.quote(helper.path) }
        public func noticeText(_ notice: CollaborationBoard.Notice) -> String {
            let hint: String
            switch notice {
            case .introduction: hint = introduction
            case .task(let work, let ticket):
                hint = "Harbor assignment \(ticket.uuidString). Read \(helper.path) task \(work.uuidString) and verify the ticket before working."
            case .message(let message):
                hint = "Harbor message \(message.uuidString). Use \(helper.path) read \(message.uuidString) then acknowledge after reading."
            }
            return hint
        }
        public func claudeNoticeLine(_ notice: CollaborationBoard.Notice) -> String? {
            let hint = noticeText(notice)
            guard hint.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
            // Delimit long pastes so Claude treats the trailing Return as submit.
            return "\u{1b}[200~" + hint + "\u{1b}[201~\r"
        }
        public var introduction:String { "Read the Harbor collaboration contract at " + contract.path + ". Run its hello command before using this channel. This is communication setup, not permission to start a task." }
    }
    private let board:CollaborationBoard,executable:URL,base:URL,socket=BoardSocket()
    private var root:URL?,rootInode:ino_t?,rpc:BoardRPC?,closed=false
    public private(set) var attachments:[UUID:Attachment]=[:]
    /// May run on a socket worker; UI callers must hop to their owner queue.
    public var didMutate:(()->Void)?
    public init(board:CollaborationBoard,executable:URL,base:URL? = nil) {
        self.board=board; self.executable=executable
        self.base=base ?? URL(fileURLWithPath:"/private/tmp/harbor-board-"+String(geteuid()),isDirectory:true)
    }
    deinit { stop() }
    private static func privateDirectory(_ url:URL,create:Bool) throws -> stat {
        if create,mkdir(url.path,0o700) != 0,errno != EEXIST { throw CollaborationError.storage }
        var info=stat()
        guard lstat(url.path,&info) == 0,info.st_mode & S_IFMT == S_IFDIR,info.st_uid == geteuid(),info.st_mode & 0o077 == 0 else { throw CollaborationError.storage }
        return info
    }
    private func start() throws -> URL {
        guard !closed else { throw CollaborationError.storage }
        if let root { return root }
        _=try Self.privateDirectory(base,create:true)
        guard executable.path.hasPrefix("/"),!executable.path.contains("\n"),!executable.path.contains("\u{0}"),FileManager.default.isExecutableFile(atPath:executable.path) else { throw CollaborationError.storage }
        // A fresh run never unlinks a previous owner's live or stale socket.
        let run=base.appendingPathComponent(String(UUID().uuidString.prefix(12)),isDirectory:true)
        guard mkdir(run.path,0o700) == 0 else { throw CollaborationError.storage }
        do {
            let info=try Self.privateDirectory(run,create:false),handler=BoardRPC(board:board)
            handler.didMutate={ [weak self] in self?.didMutate?() }
            try socket.start(path:run.appendingPathComponent("rpc.sock").path) { _,bytes in handler.handle(bytes) }
            root=run; rootInode=info.st_ino; rpc=handler; return run
        } catch { try? FileManager.default.removeItem(at:run); throw error }
    }
    private static func quote(_ value:String) -> String { "'"+value.replacingOccurrences(of:"'",with:"'\\''")+"'" }
    private static func write(_ text:String,to file:URL,mode:mode_t = 0o600) throws {
        let fd=open(file.path,O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW|O_CLOEXEC,mode)
        guard fd >= 0 else { throw CollaborationError.storage }; defer { Darwin.close(fd) }
        try FileHandle(fileDescriptor:fd,closeOnDealloc:false).write(contentsOf:Data(text.utf8))
        guard fsync(fd) == 0 else { throw CollaborationError.storage }
    }
    /// No keystrokes are sent here. Shells and remote bindings cannot receive a
    /// local capability; rebinding/restart always creates a new private instance.
    public func synchronize(_ observations:[UUID:AgentProcessObservation]) throws {
        guard !closed else { throw CollaborationError.storage }
        let graph=board.snapshot.engine.graph
        let eligible=observations.filter { id,observation in
            !observation.isShell && graph.members.contains { $0.id == id && $0.binding != nil && $0.binding?.hostID == nil }
        }
        for (id,entry) in attachments {
            let member=graph.members.first(where:{ $0.id == id })
            if eligible[id]?.identity != entry.processIdentity || member?.binding != entry.binding || member?.tool != entry.tool || board.snapshot.availability[id]?.processIdentity != entry.processIdentity {
                try revoke(id)
            }
        }
        for (id,observation) in eligible where attachments[id] == nil {
            guard let member=graph.members.first(where:{ $0.id == id }),let binding=member.binding else { continue }
            let run=try start(),directory=run.appendingPathComponent(UUID().uuidString,isDirectory:true)
            guard mkdir(directory.path,0o700) == 0 else { throw CollaborationError.storage }
            do {
                let credential=try board.register(member:id,process:observation.identity)
                var availability=board.snapshot.availability[id] ?? AgentAvailability()
                availability.processIdentity=observation.identity; availability.connected=true
                availability.agentVerified=false; availability.input = .unknown
                try board.updateAvailability(member:id,availability,at:Date())
                let file=directory.appendingPathComponent("credential.json"),helper=directory.appendingPathComponent("board"),contract=directory.appendingPathComponent("contract.md")
                try BoardCommand.writeCredential(credential,to:file)
                // Fixed trusted paths are quoted, user arguments remain separate.
                try Self.write("#!/bin/sh\nexec "+Self.quote(executable.path)+" board --socket "+Self.quote(run.appendingPathComponent("rpc.sock").path)+" --credential "+Self.quote(file.path)+" \"$@\"\n",to:helper,mode:0o700)
                let text=Self.contract(channel:graph.id,member:id,helper:helper)
                try Self.write(text,to:contract)
                attachments[id] = .init(memberID:id,processIdentity:observation.identity,binding:binding,tool:member.tool,directory:directory,contract:contract,helper:helper,contractText:text)
            } catch {
                try? board.revoke(member:id)
                try? FileManager.default.removeItem(at:directory); throw error
            }
        }
    }
    private static func contract(channel:UUID,member:UUID,helper:URL) -> String {
        let command=quote(helper.path)
        return """
        # Harbor board communication contract v1
        Channel: \(channel.uuidString.lowercased())
        Member: \(member.uuidString.lowercased())

        This private channel belongs to this observed local process instance.
        Do not copy its credential file, print tokens, or put provider secrets in messages.
        These communication rules are separate from your role prompt. They grant no
        permission to bypass approvals, start unassigned work, or change workflow policy.
        Confirm communication once by running:
        \(command) hello

        Discover assigned works, rounds and current tickets:
        \(command) status
        \(command) task WORK_UUID
        A task without a ticket is a preview, not an assignment. Use the exact current
        ticket and round for completion; an old process or ticket cannot complete new work.
        On connection and reconnection, fetch unacknowledged messages. Deduplicate
        by message UUID before acting. Pages contain at most 10 messages:
        \(command) pending
        \(command) pending --after MESSAGE_UUID
        Browse the full visible history:
        \(command) list
        \(command) list --after MESSAGE_UUID
        \(command) read MESSAGE_UUID
        \(command) ack MESSAGE_UUID
        Read any returned detail before acknowledging receipt. Never forward raw terminal
        output. Send an explicit, typed summary of at most 200 characters:
        \(command) post --id NEW_MESSAGE_UUID --work WORK_UUID --round N --kind propose --summary 'Summary' --to work
        Retry the same message UUID with identical content after an uncertain response.
        Check message.stale even when post returns ok. A stale result was archived
        for an earlier round. Refresh task before doing any new work. Use a new
        message UUID for a new result under the current ticket and round.
        Kinds: propose, question, reply, agree, reject, deliver, check, verdict, blocked.
        Use --ticket TICKET_UUID for a completion; check/verdict also require
        --result pass|fail|blocked. Rejection, failure or blocking requires evidence:
        --evidence code:path:LINE, document:path#section or message:MESSAGE_UUID.
        Long UTF-8 details use --detail-file PATH (256 KiB maximum).
        --to work is this work's members; --to all is the channel; --to UUID,UUID
        addresses specific members. Reply using --reply-to MESSAGE_UUID.
        For handoffs, read task again and use --to with the intended memberIDs
        from deliveryTargets (direct successors) or repairTarget (failed checks).
        Omit empty targets. Use the active ticket's round, including after rebinding.
        The service validates sender identity, audience, evidence and work round.
        Hello only confirms the channel contract. It does not attest an official CLI,
        input readiness, task acceptance, or authorize typing into an approval prompt.
        """+"\n"
    }
    private func revoke(_ id:UUID) throws {
        guard let entry=attachments[id] else { return }
        defer { attachments[id]=nil; try? FileManager.default.removeItem(at:entry.directory) }
        try board.revoke(member:id)
    }
    public func stop() {
        guard !closed else { return }; closed=true; socket.stop(); rpc=nil
        for id in Array(attachments.keys) { try? revoke(id) }
        attachments=[:]
        if let root,let info=try? Self.privateDirectory(root,create:false),info.st_ino == rootInode { try? FileManager.default.removeItem(at:root) }
        root=nil; rootInode=nil
    }
}
