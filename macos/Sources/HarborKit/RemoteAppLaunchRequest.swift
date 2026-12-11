import Foundation

/// An explicit user request, kept in memory for this tab only. Arguments are
/// sent as the RAIL argument field; never interpolate them into a local shell.
public struct RemoteAppLaunchRequest: Equatable {
    public let program: String
    public let arguments, directory: String?
    public init?(program: String, arguments: String = "", directory: String = "") {
        func valid(_ s: String, limit: Int) -> Bool {
            s.utf8.count <= limit && !s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        }
        guard valid(program,limit:4096), valid(arguments,limit:8192), valid(directory,limit:4096) else { return nil }
        let program = program.trimmingCharacters(in:.whitespaces)
        guard !program.isEmpty else { return nil }
        self.program = program
        self.arguments = arguments.isEmpty ? nil : arguments
        self.directory = directory.isEmpty ? nil : directory
    }
}
