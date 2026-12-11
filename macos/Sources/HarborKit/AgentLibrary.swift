import Foundation
import Darwin

public struct AgentConnectionProfile:Codable,Equatable {
    public struct Model:Codable,Equatable {
        public var id:String,name:String
        public init(id:String,name:String) { self.id=id; self.name=name }
    }
    public var id:UUID,name:String,tool:CollaborationGraph.Tool
    public var variables:[AgentLaunchConfiguration.Variable],models:[Model]
    public var estimatedCooldownSeconds:Double?
    public init(id:UUID = UUID(),name:String,tool:CollaborationGraph.Tool,variables:[AgentLaunchConfiguration.Variable] = [],models:[Model] = [],estimatedCooldownSeconds:Double? = nil) {
        self.id=id; self.name=name; self.tool=tool; self.variables=variables; self.models=models; self.estimatedCooldownSeconds=estimatedCooldownSeconds
    }
    public func validate() throws {
        guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,name.utf8.count <= 512,!name.contains("\u{0}"),
              models.count <= 128,Set(models.map(\.id)).count == models.count,
              models.allSatisfy({ !$0.id.isEmpty && $0.id.utf8.count <= 512 && !$0.id.contains("\u{0}") && !$0.name.isEmpty && $0.name.utf8.count <= 512 && !$0.name.contains("\u{0}") }) else { throw CollaborationError.invalidConfiguration }
        var configuration=AgentLaunchConfiguration(); configuration.variables=variables; configuration.estimatedCooldownSeconds=estimatedCooldownSeconds; try configuration.validate()
    }
    public static func overlay(_ base:[AgentLaunchConfiguration.Variable],with overrides:[AgentLaunchConfiguration.Variable]) -> [AgentLaunchConfiguration.Variable] {
        var result=Dictionary(base.map { ($0.key,$0) },uniquingKeysWith:{ _,new in new })
        for variable in overrides {
            if variable.enabled && (variable.removed || variable.value != nil || variable.secretID != nil) { result[variable.key]=variable }
            else if result[variable.key] == nil { result[variable.key]=variable }
        }
        return result.values.sorted { $0.key < $1.key }
    }
}

public struct AgentPromptTemplate:Codable,Equatable {
    public var id:UUID,name:String,role:CollaborationGraph.Role,prompt:String,version:Int
    public init(id:UUID = UUID(),name:String,role:CollaborationGraph.Role,prompt:String,version:Int = 1) {
        self.id=id; self.name=name; self.role=role; self.prompt=prompt; self.version=version
    }
    public func validate() throws {
        guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,name.utf8.count <= 512,!name.contains("\u{0}"),
              !prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,prompt.utf8.count <= 65536,!prompt.contains("\u{0}"),
              (1...1_000_000).contains(version) else { throw CollaborationError.invalidConfiguration }
    }
}

public struct AgentLibrary:Codable,Equatable {
    public var schema=1
    public var profiles:[AgentConnectionProfile]=[]
    public var prompts:[AgentPromptTemplate]?
    public init() {}
    public func validate() throws {
        guard schema == 1,profiles.count <= 128,Set(profiles.map(\.id)).count == profiles.count else { throw CollaborationError.invalidConfiguration }
        try profiles.forEach { try $0.validate() }
        let templates=prompts ?? []
        guard templates.count <= 256,Set(templates.map(\.id)).count == templates.count else { throw CollaborationError.invalidConfiguration }
        try templates.forEach { try $0.validate() }
    }
    public func profile(_ id:UUID?,tool:CollaborationGraph.Tool) throws -> AgentConnectionProfile? {
        guard let id else { return nil }
        guard let profile=profiles.first(where:{ $0.id == id && $0.tool == tool }) else { throw AgentLaunchError.missingProfile }; return profile
    }
}

/// Shared by native windows, outside sync/export. Mutations lock and re-read the
/// latest file so an old inspector cannot overwrite another window's additions.
public final class AgentLibraryStore {
    public static let maximumBytes=2*1024*1024
    public let directory:URL
    public init(directory:URL) { self.directory=directory }
    public func read() throws -> AgentLibrary {
        let fd=open(directory.appendingPathComponent("agent-library.json").path,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK)
        if fd<0 { if errno == ENOENT { return AgentLibrary() }; throw SessionLayoutError.file(errno) }
        defer { close(fd) }; var info=stat()
        guard fstat(fd,&info) == 0,info.st_mode & S_IFMT == S_IFREG,info.st_uid == geteuid(),info.st_mode & 0o077 == 0 else { throw CollaborationError.storage }
        guard info.st_size <= Self.maximumBytes else { throw SessionLayoutError.tooLarge }
        let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:false); var bytes=Data()
        while let chunk=try handle.read(upToCount:65536),!chunk.isEmpty { bytes.append(chunk); guard bytes.count <= Self.maximumBytes else { throw SessionLayoutError.tooLarge } }
        let result=try JSONDecoder().decode(AgentLibrary.self,from:bytes); try result.validate(); return result
    }
    @discardableResult public func update(_ change:(inout AgentLibrary)throws->Void) throws -> AgentLibrary {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        var info=stat()
        guard lstat(directory.path,&info) == 0,info.st_mode & S_IFMT == S_IFDIR,info.st_uid == geteuid(),info.st_mode & 0o077 == 0 else { throw CollaborationError.storage }
        let lock=open(directory.appendingPathComponent(".agent-library-lock").path,O_RDWR|O_CREAT|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK,0o600)
        guard lock>=0 else { throw SessionLayoutError.file(errno) }; defer { close(lock) }
        guard fstat(lock,&info) == 0,info.st_mode & S_IFMT == S_IFREG,info.st_uid == geteuid(),info.st_mode & 0o077 == 0,flock(lock,LOCK_EX|LOCK_NB) == 0 else { throw CollaborationError.storage }
        var result=try read(); try change(&result); try result.validate()
        let encoder=JSONEncoder(); encoder.outputFormatting=[.sortedKeys]; let bytes=try encoder.encode(result)
        guard bytes.count <= Self.maximumBytes else { throw SessionLayoutError.tooLarge }
        let temporary=directory.appendingPathComponent(".agent-library-"+UUID().uuidString)
        let fd=open(temporary.path,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0o600)
        guard fd>=0 else { throw SessionLayoutError.file(errno) }
        defer { close(fd); try? FileManager.default.removeItem(at:temporary) }
        try FileHandle(fileDescriptor:fd,closeOnDealloc:false).write(contentsOf:bytes)
        guard fsync(fd) == 0,rename(temporary.path,directory.appendingPathComponent("agent-library.json").path) == 0 else { throw SessionLayoutError.file(errno) }
        return result
    }
}
