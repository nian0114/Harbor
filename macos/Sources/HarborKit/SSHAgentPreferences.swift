import Foundation

/// Device-local choices contain only object IDs; no key or passphrase material.
public struct SSHAgentPreferences: Codable, Equatable {
    public var enabled = false
    public var keyIDs: [String] = []
    public init() {}
    public static func load(from directory: URL) -> Self {
        guard let bytes = try? Data(contentsOf:directory.appendingPathComponent("ssh-agent.json")),
              let result = try? JSONDecoder().decode(Self.self,from:bytes) else { return Self() }
        return result
    }
    public func save(in directory: URL) throws {
        let file = directory.appendingPathComponent("ssh-agent.json")
        try JSONEncoder().encode(self).write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
}
