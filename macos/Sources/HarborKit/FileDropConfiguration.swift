import Foundation

public struct FileDropConfiguration: Equatable {
    public static let uploadFraction = 0.62
    public enum Mode:String,CaseIterable { case zones, upload, name }
    public enum Action:Equatable { case upload, filename, localPath }
    public var mode:Mode
    public var automaticPaths:Bool
    public init(mode:Mode = .zones,automaticPaths:Bool = false) { self.mode = mode; self.automaticPaths = automaticPaths }
    public init(setting:(String)->String?) {
        mode = Mode(rawValue:setting("ssh_drop_mode") ?? "") ?? .zones
        automaticPaths = setting("ssh_drop_insert_paths") == "1"
    }
    public func action(relativeX:Double,option:Bool) -> Action {
        switch mode {
        case .zones: return relativeX < Self.uploadFraction ? .upload : option ? .localPath : .filename
        case .upload: return option ? .filename : .upload
        case .name: return option ? .upload : .filename
        }
    }
}
