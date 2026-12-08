import Foundation

/// Device-local endpoint selection, independent of account keys and sessions.
public struct SyncServerConfiguration {
    public static let defaultServer = "http://127.0.0.1:8787"
    private let file: URL
    public init(directory:URL) { file = directory.appendingPathComponent("sync-server.json") }
    public var server:String? {
        guard let data=try? Data(contentsOf:file),
              let value=try? JSONDecoder().decode(Selection.self,from:data) else { return nil }
        return SyncKit.checkServer(value.server)
    }
    public func save(_ server:String) throws {
        guard let normalized=SyncKit.checkServer(server) else { throw CocoaError(.fileWriteInvalidFileName) }
        let data=try JSONEncoder().encode(Selection(server:normalized))
        try data.write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
    private struct Selection:Codable { let server:String }
}
