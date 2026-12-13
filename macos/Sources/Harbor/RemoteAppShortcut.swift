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

    static let applications = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Harbor RemoteApps")

    private func bundle(_ program:String, in directory:URL) -> URL {
        let base = program.replacingOccurrences(of:"\\",with:"/") as NSString
        let stem = base.lastPathComponent as NSString
        let label = stem.deletingPathExtension.filter { $0.isLetter || $0.isNumber || " -_".contains($0) }.prefix(36)
        let name = (label.isEmpty ? "RemoteApp" : String(label)) + " " + key.prefix(8)
        return directory.appendingPathComponent(name + ".app")
    }

    static func installed(_ program:String, favorites:RemoteAppFavorites, applications:URL = applications) -> Bool {
        let record = Self(hostID:favorites.hostID,programHash:digest(program))
        let app = record.bundle(program,in:applications)
        let target = record.file(in:favorites.dataDir)
        do {
            // An unfavorited launcher can still be removed. Launching requires resolve().
            let metadata = try target.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard metadata.isRegularFile == true, metadata.isSymbolicLink == false else { return false }
            let stored = try JSONDecoder().decode(Self.self,from:Data(contentsOf:target))
            guard stored.hostID == record.hostID, stored.programHash == record.programHash else { return false }
            let fm = FileManager.default
            func check(_ url:URL, children:Set<String>) throws -> Bool {
                guard try url.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false else { return false }
                let items = try fm.contentsOfDirectory(at:url,includingPropertiesForKeys:[.isSymbolicLinkKey])
                return try Set(items.map(\.lastPathComponent)) == children && items.allSatisfy {
                    try $0.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false
                }
            }
            let contents = app.appendingPathComponent("Contents")
            guard try check(app,children:["Contents"]),
                  let info = try PropertyListSerialization.propertyList(from:Data(contentsOf:contents.appendingPathComponent("Info.plist")),format:nil) as? [String:String],
                  info["CFBundleIdentifier"] == "app.harbor.remote." + record.key,
                  info["HarborShortcut"] == target.path, info["CFBundleVersion"] == "2",
                  info["CFBundleExecutable"] == "Launch" else { return false }
            let icon = info["CFBundleIconFile"] != nil
            guard try check(contents,children:icon ? ["Info.plist","MacOS","Resources"] : ["Info.plist","MacOS"]),
                  try check(contents.appendingPathComponent("MacOS"),children:["Launch"]),
                  try contents.appendingPathComponent("MacOS/Launch").resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else { return false }
            if !icon { return true }
            return try check(contents.appendingPathComponent("Resources"),children:["RemoteApp.icns"]) &&
                contents.appendingPathComponent("Resources/RemoteApp.icns").resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true
        } catch { return false }
    }

    static func trash(_ program:String, favorites:RemoteAppFavorites, applications:URL = applications,
                      recycle:(URL) throws -> Void = { try FileManager.default.trashItem(at:$0,resultingItemURL:nil) }) throws {
        guard installed(program,favorites:favorites,applications:applications) else { throw CocoaError(.fileWriteNoPermission) }
        let record = Self(hostID:favorites.hostID,programHash:digest(program))
        try recycle(record.bundle(program,in:applications))
        stopProxy(record.key)
        try FileManager.default.removeItem(at:record.file(in:favorites.dataDir))
    }

    static func install(_ program: String, favorites: RemoteAppFavorites, icon: RemoteAppIcon? = nil,
                        replacing:Bool = false, applications: URL = applications,
                        harbor: URL = Bundle.main.bundleURL) throws -> URL {
        guard try favorites.load().contains(program), harbor.isFileURL, harbor.pathExtension == "app" else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let record = Self(hostID:favorites.hostID,programHash:digest(program))
        let target = record.file(in:favorites.dataDir)
        let fm = FileManager.default
        let app = record.bundle(program,in:applications)
        let name = app.deletingPathExtension().lastPathComponent
        let staging = applications.appendingPathComponent("." + UUID().uuidString)
        if replacing, !installed(program,favorites:favorites,applications:applications) {
            throw CocoaError(.fileWriteNoPermission)
        }
        let contents = staging.appendingPathComponent("Contents")
        let executable = contents.appendingPathComponent("MacOS/Launch")
        try fm.createDirectory(at:applications,withIntermediateDirectories:true)
        try fm.createDirectory(at:staging,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:staging) }
        try fm.createDirectory(at:executable.deletingLastPathComponent(),withIntermediateDirectories:true)
        var info = ["CFBundleExecutable":"Launch","CFBundlePackageType":"APPL","CFBundleName":name,
                    "CFBundleIdentifier":"app.harbor.remote." + record.key,"CFBundleVersion":"2",
                    "HarborApplication":harbor.path,"HarborShortcut":target.path]
        let oldIcon = app.appendingPathComponent("Contents/Resources/RemoteApp.icns")
        if icon != nil || (replacing && fm.fileExists(atPath:oldIcon.path)) {
            let resources = contents.appendingPathComponent("Resources")
            try fm.createDirectory(at:resources,withIntermediateDirectories:true)
            let destination = resources.appendingPathComponent("RemoteApp.icns")
            if let icon { try icon.writeICNS(to:destination) }
            else { try fm.copyItem(at:oldIcon,to:destination) }
            info["CFBundleIconFile"] = "RemoteApp.icns"
        }
        try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0)
            .write(to:contents.appendingPathComponent("Info.plist"))
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/RemoteAppProxy")
        try fm.copyItem(at:helper,to:executable)
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:executable.path)
        try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        if replacing {
            guard installed(program,favorites:favorites,applications:applications) else { throw CocoaError(.fileWriteNoPermission) }
            _ = try fm.replaceItemAt(app,withItemAt:staging,options:.usingNewMetadataOnly)
        } else {
            guard !fm.fileExists(atPath:app.path) else { throw CocoaError(.fileWriteFileExists) }
            try record.publish(in:favorites.dataDir) {
                try fm.moveItem(at:staging,to:app)
            }
        }
        return app
    }
    func publish(in dataDir:URL, installBundle:() throws -> Void) throws {
        let target = file(in:dataDir)
        let fm = FileManager.default
        let directory = open(target.deletingLastPathComponent().path,O_RDONLY|O_DIRECTORY|O_CLOEXEC|O_NOFOLLOW)
        guard directory >= 0 else { throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO) }
        defer { close(directory) }
        guard flock(directory,LOCK_EX|LOCK_NB) == 0 else { throw POSIXError(.EBUSY) }
        let temporary = target.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
        try JSONEncoder().encode(self).write(to:temporary,options:.withoutOverwriting)
        defer { try? fm.removeItem(at:temporary) }
        // Keep a hard link until the bundle moves so rollback can identify our record.
        if link(temporary.path,target.path) != 0 {
            let code = errno
            guard code == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue:code) ?? .EIO) }
            guard try resolveExisting(target,in:dataDir) else { throw CocoaError(.fileWriteFileExists) }
            try installBundle()
            return
        }
        do {
            try installBundle()
        } catch {
            var original = stat(), current = stat()
            if lstat(temporary.path,&original) == 0, lstat(target.path,&current) == 0,
               original.st_dev == current.st_dev, original.st_ino == current.st_ino {
                unlink(target.path)
            }
            throw error
        }
    }
    private func resolveExisting(_ url:URL,in dataDir:URL) throws -> Bool {
        guard try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else { return false }
        return try Self.resolve(url,dataDir:dataDir).0 == hostID
    }
    static func stopProxy(_ key: String) {
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("HarborRemoteAppClosed"),
            object:"app.harbor.remote." + key,userInfo:nil,deliverImmediately:true)
    }
}
