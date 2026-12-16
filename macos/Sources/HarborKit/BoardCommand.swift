import Foundation
import Darwin

/// The executable's `board` entry returns before NSApplication/Vault startup.
/// Capabilities are read from a private file, never command-line arguments.
public enum BoardCommand {
    private enum Failure:Error { case arguments }
    public static func run(arguments:[String],environment:[String:String],
                           output:(Data)->Void = { FileHandle.standardOutput.write($0) },
                           errorOutput:(Data)->Void = { FileHandle.standardError.write($0) }) -> Int32 {
        var requestID:UUID?
        func report(_ code:String) {
            var json:[String:Any] = ["ok":false,"error":code]
            if let requestID { json["request_id"] = requestID.uuidString.lowercased() }
            if let bytes = try? JSONSerialization.data(withJSONObject:json,options:[.sortedKeys]) { errorOutput(bytes+Data([10])) }
        }
        do {
            if arguments == ["--help"] || arguments.isEmpty {
                output(Data("harbor board hello|status|task ID|list [--after ID]|read ID|ack ID|post --work ID --round N --kind KIND --summary TEXT [--ticket ID] [--to work|all|IDS] [--evidence code:PATH:LINE|document:PATH#SECTION|message:ID] [--detail-file PATH]\nConnection: --socket PATH --credential PRIVATE_FILE, or HARBOR_BOARD_SOCKET/HARBOR_BOARD_CREDENTIAL.\n".utf8)); return 0
            }
            let common:Set<String> = ["--socket","--credential"],postFlags:Set<String> = ["--id","--work","--round","--kind","--summary","--to","--reply-to","--ticket","--result","--responsible-work","--detail-file","--evidence","--blocker"]
            let known = common.union(postFlags).union(["--after"])
            var flags:[String:[String]] = [:],positionals:[String] = [],i = 0
            while i < arguments.count {
                let value = arguments[i]
                if value.hasPrefix("--") {
                    guard known.contains(value),flags[value] == nil || value == "--evidence" else { throw Failure.arguments }
                    if value == "--blocker" { flags[value] = ["1"] }
                    else { i += 1; guard i < arguments.count else { throw Failure.arguments }; flags[value,default:[]].append(arguments[i]) }
                } else { positionals.append(value) }
                i += 1
            }
            guard let verb = positionals.first,let operation = BoardRPCRequest.Operation(rawValue:verb),
                  let path = flags["--socket"]?.first ?? environment["HARBOR_BOARD_SOCKET"],
                  let credentialPath = flags["--credential"]?.first ?? environment["HARBOR_BOARD_CREDENTIAL"] else { throw Failure.arguments }
            let allowed = operation == .post ? common.union(postFlags) : [.list,.pending].contains(operation) ? common.union(["--after"]) : common
            guard Set(flags.keys).isSubset(of:allowed) else { throw Failure.arguments }
            let bytes = try readFile(credentialPath,maximum:4096,privateFile:true)
            let credential = try JSONDecoder().decode(CollaborationBoard.Credential.self,from:bytes)
            var request = BoardRPCRequest(operation:operation,credential:credential)
            func required(_ key:String) throws -> String { guard let value = flags[key]?.first else { throw Failure.arguments }; return value }
            func uuid(_ value:String) throws -> UUID { guard let id = UUID(uuidString:value) else { throw Failure.arguments }; return id }
            if operation == .opencodeLimit,positionals.count == 3 {
                guard let seconds=Int(positionals.removeLast()) else { throw Failure.arguments }
                request.retryAfter=seconds
            }
            if [.read,.ack,.task,.codexLimit,.opencodeLimit,.codebuddyLimit].contains(operation) {
                guard positionals.count == 2 else { throw Failure.arguments }; request.id = try uuid(positionals[1])
            } else { guard positionals.count == 1 else { throw Failure.arguments } }
            if let after = flags["--after"]?.first { request.after = try uuid(after) }
            if operation == .post {
                let work = try uuid(required("--work")),summary = try required("--summary")
                guard let round = Int(try required("--round")),let kind = BoardPost.Kind(rawValue:try required("--kind")) else { throw Failure.arguments }
                var post = BoardPost(channel:credential.channel,workID:work,round:round,kind:kind,summary:summary)
                if let id = flags["--id"]?.first { post.id = try uuid(id) }; requestID = post.id
                if let to = flags["--to"]?.first {
                    if to == "all" || to == "@all" { post.audience = .all }
                    else if to != "work" && to != "@work" { post.audience = .members; post.recipients = try to.split(separator:",",omittingEmptySubsequences:false).map { try uuid(String($0)) } }
                }
                if let reply = flags["--reply-to"]?.first { post.replyTo = try uuid(reply) }
                if let ticket = flags["--ticket"]?.first { post.ticketID = try uuid(ticket) }
                if let result = flags["--result"]?.first { guard let parsed = CollaborationEngine.Verdict(rawValue:result) else { throw Failure.arguments }; post.result = parsed }
                if let target = flags["--responsible-work"]?.first { post.responsibleWork = try uuid(target) }
                post.blocker = flags["--blocker"] != nil
                for evidence in flags["--evidence"] ?? [] {
                    let parts = evidence.split(separator:":",maxSplits:1,omittingEmptySubsequences:false)
                    guard parts.count == 2,let kind = BoardPost.Evidence.Kind(rawValue:String(parts[0])) else { throw Failure.arguments }
                    post.evidence.append(.init(kind:kind,location:String(parts[1])))
                }
                if let file = flags["--detail-file"]?.first {
                    guard let detail = String(data:try readFile(file,maximum:256*1024,privateFile:false),encoding:.utf8) else { throw Failure.arguments }; post.detail = detail
                }
                try post.validate(); request.post = post
            }
            let payload = try JSONEncoder().encode(request)
            let response = try BoardSocket.request(path:path,payload:payload),decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
            let reply = try decoder.decode(BoardRPCReply.self,from:response)
            guard reply.version == 1 else { throw Failure.arguments }
            if reply.ok { output(response+Data([10])); return 0 }
            errorOutput(response+Data([10])); return 1
        } catch is Failure { report("invalid_arguments"); return 2 }
        catch CollaborationError.invalidMessage { report("invalid_message"); return 2 }
        catch { report("transport_or_private_file"); return 3 }
    }
    private static func readFile(_ path:String,maximum:Int,privateFile:Bool) throws -> Data {
        let fd = open(path,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK); guard fd >= 0 else { throw Failure.arguments }
        defer { close(fd) }; var info = stat()
        guard fstat(fd,&info) == 0,info.st_mode & S_IFMT == S_IFREG,info.st_size <= maximum,
              !privateFile || (info.st_uid == geteuid() && info.st_mode & 0o077 == 0) else { throw Failure.arguments }
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:false); var bytes = Data()
        while let chunk = try handle.read(upToCount:65536),!chunk.isEmpty { bytes.append(chunk); guard bytes.count <= maximum else { throw Failure.arguments } }; return bytes
    }
    public static func writeCredential(_ credential:CollaborationBoard.Credential,to file:URL) throws {
        let directory = file.deletingLastPathComponent(); var info = stat()
        guard lstat(directory.path,&info) == 0,info.st_mode & S_IFMT == S_IFDIR,info.st_uid == geteuid(),info.st_mode & 0o077 == 0 else { throw CollaborationError.storage }
        let temporary = directory.appendingPathComponent(".credential-"+UUID().uuidString)
        let fd = open(temporary.path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600); guard fd >= 0 else { throw CollaborationError.storage }
        defer { close(fd); try? FileManager.default.removeItem(at:temporary) }
        try FileHandle(fileDescriptor:fd,closeOnDealloc:false).write(contentsOf:JSONEncoder().encode(credential))
        guard fsync(fd) == 0,rename(temporary.path,file.path) == 0 else { throw CollaborationError.storage }
    }
}
