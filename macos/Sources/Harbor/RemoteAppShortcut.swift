import AppKit
import CryptoKit
import HarborKit

struct RemoteAppShortcut: Codable {
    let hostID: String
    let programHash: String

    private static func digest(_ value: String) -> String {
        SHA256.hash(data:Data(value.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    private var key: String { Self.digest(hostID + "\0" + programHash) }
    private func file(in dataDir: URL) -> URL {
        dataDir.appendingPathComponent("remote-app-shortcuts").appendingPathComponent(key + ".harborremoteapp")
    }
    static func resolve(_ url: URL, dataDir: URL) throws -> (String,RemoteAppLaunchRequest) {
        let directory = dataDir.appendingPathComponent("remote-app-shortcuts").resolvingSymlinksInPath()
        guard url.isFileURL, url.pathExtension == "harborremoteapp",
              url.deletingLastPathComponent().resolvingSymlinksInPath().path == directory.path,
              try url.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false
        else { throw CocoaError(.fileReadNoPermission) }
        let record = try JSONDecoder().decode(Self.self,from:Data(contentsOf:url))
        guard record.file(in:dataDir).lastPathComponent == url.lastPathComponent,
              !record.hostID.isEmpty, !record.hostID.contains("\0"),
              let program = try RemoteAppFavorites(dataDir:dataDir,hostID:record.hostID).load()
                .first(where:{ digest($0) == record.programHash }),
              let request = RemoteAppLaunchRequest(program:program)
        else { throw CocoaError(.fileReadCorruptFile) }
        return (record.hostID,request)
    }

    static func install(_ program: String, favorites: RemoteAppFavorites, icon: RemoteAppIcon? = nil,
                        applications: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Harbor RemoteApps"),
                        harbor: URL = Bundle.main.bundleURL) throws -> URL {
        guard try favorites.load().contains(program), harbor.isFileURL, harbor.pathExtension == "app" else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let record = Self(hostID:favorites.hostID,programHash:digest(program))
        let target = record.file(in:favorites.dataDir)
        let fm = FileManager.default
        let base = program.replacingOccurrences(of:"\\",with:"/") as NSString
        let stem = base.lastPathComponent as NSString
        let label = stem.deletingPathExtension.filter { $0.isLetter || $0.isNumber || " -_".contains($0) }.prefix(36)
        let name = (label.isEmpty ? "RemoteApp" : String(label)) + " " + record.key.prefix(8)
        let app = applications.appendingPathComponent(name + ".app")
        let staging = applications.appendingPathComponent("." + UUID().uuidString)
        let contents = staging.appendingPathComponent("Contents")
        let executable = contents.appendingPathComponent("MacOS/Launch")
        try fm.createDirectory(at:applications,withIntermediateDirectories:true)
        try fm.createDirectory(at:staging,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:staging) }
        try fm.createDirectory(at:executable.deletingLastPathComponent(),withIntermediateDirectories:true)
        var info = ["CFBundleExecutable":"Launch","CFBundlePackageType":"APPL","CFBundleName":name,
                    "CFBundleIdentifier":"app.harbor.remote." + record.key,"CFBundleVersion":"2",
                    "HarborApplication":harbor.path,"HarborShortcut":target.path]
        if let icon {
            let resources = contents.appendingPathComponent("Resources")
            try fm.createDirectory(at:resources,withIntermediateDirectories:true)
            try icon.writeICNS(to:resources.appendingPathComponent("RemoteApp.icns"))
            info["CFBundleIconFile"] = "RemoteApp.icns"
        }
        try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0)
            .write(to:contents.appendingPathComponent("Info.plist"))
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/RemoteAppProxy")
        try fm.copyItem(at:helper,to:executable)
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:executable.path)
        try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(record).write(to:target,options:.atomic)
        try fm.moveItem(at:staging,to:app)
        return app
    }
    static func stopProxy(_ key: String) {
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("HarborRemoteAppClosed"),
            object:"app.harbor.remote." + key,userInfo:nil,deliverImmediately:true)
    }
}
