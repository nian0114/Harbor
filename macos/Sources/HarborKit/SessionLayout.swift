import Foundation
import Darwin

/// Device-local layout metadata. Terminal text and credential material have no
/// representation in this schema and must never be added to its payloads.
public struct SessionLayout: Codable, Equatable {
    public enum Kind: String, Codable { case local, ssh, workspace, rdp, vnc, picker }
    public enum DesktopMode: String, Codable { case embedded, window, fullscreen }
    public struct AgentReference:Codable,Equatable {
        public var channel:UUID,memberID:UUID
        public init(channel:UUID,memberID:UUID) { self.channel=channel; self.memberID=memberID }
    }
    public struct Pane: Codable, Equatable {
        public var id: UUID
        public var kind: Kind
        public var hostID: String?
        public var quickTarget: String?
        public var cwd: String?
        public var title: String
        public var customTitle: String?
        public var persistent: PersistentSessionReference?
        public var agent:AgentReference?
        public init(id: UUID = UUID(), kind: Kind, hostID: String? = nil,
                    quickTarget: String? = nil, cwd: String? = nil, title: String = "", customTitle: String? = nil,
                    persistent: PersistentSessionReference? = nil,agent:AgentReference? = nil) {
            self.id = id; self.kind = kind; self.hostID = hostID
            self.quickTarget = quickTarget; self.cwd = cwd; self.title = title; self.customTitle = customTitle
            self.persistent = persistent
            self.agent=agent
        }
    }
    public struct Split: Codable, Equatable {
        public var paneID: UUID?
        public var horizontal: Bool
        public var fraction: Double
        public var children: [Split]
        public init(paneID: UUID) {
            self.paneID = paneID; horizontal = true; fraction = 0.5; children = []
        }
        public init(horizontal: Bool, fraction: Double, first: Split, second: Split) {
            paneID = nil; self.horizontal = horizontal; self.fraction = fraction; children = [first,second]
        }
        public func paneIDs(depth: Int = 0) throws -> [UUID] {
            guard depth < 8,fraction.isFinite,(0.18...0.82).contains(fraction) else { throw SessionLayoutError.invalid }
            if let paneID {
                guard children.isEmpty else { throw SessionLayoutError.invalid }
                return [paneID]
            }
            guard children.count == 2 else { throw SessionLayoutError.invalid }
            return try children.flatMap { try $0.paneIDs(depth:depth+1) }
        }
    }
    public struct RemoteDisplay: Codable, Equatable {
        public var resolution: String
        public var width: Int, height: Int, depth: Int
        public var audio: Bool, clipboard: String, toolbarPinned: Bool, passthrough: Bool
        public var mode: DesktopMode
        public var videoModeV1: String?
        public var viewOnly:Bool?,originalSize:Bool?
        public init(settings: RemoteDesktopSettings, mode: DesktopMode = .embedded, passthrough: Bool = false,
                    viewOnly:Bool = false,originalSize:Bool = false) {
            resolution = settings.resolution; width = settings.customWidth; height = settings.customHeight
            depth = settings.colorDepth; audio = settings.audio; clipboard = settings.clipboard.rawValue
            toolbarPinned = settings.toolbarPinned; self.mode = mode; self.passthrough = passthrough
            self.viewOnly = viewOnly; self.originalSize = originalSize
            videoModeV1 = settings.videoMode == .native ? nil : settings.videoMode.rawValue
        }
        public var settings: RemoteDesktopSettings {
            var result = RemoteDesktopSettings()
            result.videoMode = RemoteDesktopSettings.VideoMode(rawValue:videoModeV1 ?? "") ?? .native
            result.resolution = resolution; result.customWidth = width; result.customHeight = height
            result.colorDepth = depth; result.audio = audio; result.toolbarPinned = toolbarPinned
            result.clipboard = RemoteDesktopSettings.Clipboard(rawValue:clipboard) ?? .both
            return result
        }
    }
    public struct Tab: Codable, Equatable {
        public var id: UUID
        public var kind: Kind
        public var title: String
        public var customTitle: String?
        public var hostID: String?
        public var panes: [Pane]
        public var split: Split?
        public var focusedPaneID: UUID?
        public var remote: RemoteDisplay?
        public var collaboration:Bool?
        public init(id: UUID = UUID(),kind: Kind,title: String,customTitle: String? = nil,
                    hostID: String? = nil,panes: [Pane] = [],split: Split? = nil,
                    focusedPaneID: UUID? = nil,remote: RemoteDisplay? = nil,collaboration:Bool? = nil) {
            self.id = id; self.kind = kind; self.title = title; self.customTitle = customTitle
            self.hostID = hostID; self.panes = panes; self.split = split
            self.focusedPaneID = focusedPaneID; self.remote = remote
            self.collaboration=collaboration
        }
        public func validate() throws {
            guard SessionLayout.validText(title,limit:512),SessionLayout.validText(customTitle,limit:512),
                  customTitle.map({ $0.count <= 40 }) ?? true,
                  SessionLayout.validText(hostID,limit:256) else { throw SessionLayoutError.invalid }
            if kind == .rdp || kind == .vnc {
                guard collaboration != true else { throw SessionLayoutError.invalid }
                guard hostID?.isEmpty == false,panes.isEmpty,split == nil else { throw SessionLayoutError.invalid }
                if let remote {
                    guard remote.settings.isValid,RemoteDesktopSettings.Clipboard(rawValue:remote.clipboard) != nil else { throw SessionLayoutError.invalid }
                }
                return
            }
            guard !panes.isEmpty,panes.count <= 6,let split else { throw SessionLayoutError.invalid }
            let ids = try split.paneIDs()
            guard ids.count == panes.count,Set(ids).count == ids.count,Set(ids) == Set(panes.map(\.id)),
                  focusedPaneID.map({ ids.contains($0) }) ?? true else { throw SessionLayoutError.invalid }
            for pane in panes {
                if let target = pane.quickTarget {
                    guard pane.kind == .ssh, SSHQuickTarget(target)?.canonical == target else {
                        throw SessionLayoutError.invalid
                    }
                }
                guard pane.agent == nil || (pane.kind == .local && pane.hostID == nil && pane.quickTarget == nil) else { throw SessionLayoutError.invalid }
                if let persistent = pane.persistent {
                    guard pane.kind == .ssh,persistent.isValid else { throw SessionLayoutError.invalid }
                }
                guard pane.kind == .local || pane.kind == .ssh || pane.kind == .picker,
                      SessionLayout.validText(pane.title,limit:512),SessionLayout.validText(pane.cwd,limit:4096),
                      SessionLayout.validText(pane.customTitle,limit:512),pane.customTitle.map({ $0.count <= 40 }) ?? true,
                      SessionLayout.validText(pane.hostID,limit:256),SessionLayout.validText(pane.quickTarget,limit:1024),
                      pane.kind != .ssh || pane.hostID?.isEmpty == false || pane.quickTarget?.isEmpty == false else { throw SessionLayoutError.invalid }
            }
        }
    }
    public struct FileLocation: Codable, Equatable {
        public var hostID: String?
        public var path: String
        public init(hostID: String? = nil,path: String) { self.hostID = hostID; self.path = path }
    }
    public struct Window: Codable, Equatable {
        public var id: UUID
        public var x: Double, y: Double, width: Double, height: Double
        public var selectedTabID: UUID?
        public var selectedPinnedPage: String?
        public var fullScreen: Bool?
        /// All rectangles are in AppKit points. Put the fallback display first.
        public func restoredFrame(minimum: CGSize, visibleFrames: [CGRect]) -> CGRect {
            let saved = CGRect(x:x,y:y,width:max(width,minimum.width),height:max(height,minimum.height))
            let screens = visibleFrames.filter { !$0.isEmpty && !$0.isInfinite }
            guard var best = screens.first else { return saved }
            var area: CGFloat = 0
            for screen in screens {
                if screen.contains(saved) { return saved }
                let overlap = screen.intersection(saved)
                if overlap.isEmpty { continue }
                let covered = overlap.width * overlap.height
                if covered > area { best = screen; area = covered }
            }
            // Preserve intentional spans only if every strip is still visible.
            if screens.count > 1 {
                let edges = Set(screens.flatMap { [$0.minX,$0.maxX] }
                    .filter { $0 > saved.minX && $0 < saved.maxX } + [saved.minX,saved.maxX]).sorted()
                if zip(edges,edges.dropFirst()).allSatisfy({ left,right in
                    var top = saved.minY
                    for screen in screens.sorted(by:{ $0.minY < $1.minY })
                        where screen.minX <= left && screen.maxX >= right && screen.minY <= top {
                        top = max(top,screen.maxY)
                    }
                    return top >= saved.maxY
                }) { return saved }
            }
            let w = max(minimum.width,min(saved.width,best.width))
            let h = max(minimum.height,min(saved.height,best.height))
            let left = area == 0 ? best.midX - w/2 : saved.minX
            let top = area == 0 ? best.midY + h/2 : saved.maxY
            return CGRect(x:max(best.minX,min(left,best.maxX-w)),
                          y:min(best.maxY,max(top,best.minY+h))-h,width:w,height:h)
        }
        public var tabs: [Tab]
        public var detached: Bool
        public var sftpLeft: FileLocation?, sftpRight: FileLocation?
        public init(id: UUID = UUID(),x: Double,y: Double,width: Double,height: Double,
                    selectedTabID: UUID? = nil,selectedPinnedPage: String? = nil,tabs: [Tab],detached: Bool = false,
                    sftpLeft: FileLocation? = nil,sftpRight: FileLocation? = nil) {
            self.id = id; self.x = x; self.y = y; self.width = width; self.height = height
            self.selectedTabID = selectedTabID; self.selectedPinnedPage = selectedPinnedPage; self.tabs = tabs; self.detached = detached
            self.sftpLeft = sftpLeft; self.sftpRight = sftpRight
        }
    }
    public var schema = 1
    public var cleanExit: Bool
    public var restoreOnLaunch: Bool
    public var windows: [Window]
    public var pendingRecoveryWindows: [Window]?
    private enum CodingKeys: String, CodingKey {
        case schema, windows
        case cleanExit = "clean_exit"
        case restoreOnLaunch = "restore_on_launch"
        case pendingRecoveryWindows = "pending_recovery_windows"
    }
    public init(cleanExit: Bool = false,restoreOnLaunch: Bool = false,windows: [Window] = [],pendingRecoveryWindows: [Window]? = nil) {
        self.cleanExit = cleanExit; self.restoreOnLaunch = restoreOnLaunch; self.windows = windows; self.pendingRecoveryWindows = pendingRecoveryWindows
    }
    private static func validText(_ value: String?,limit: Int) -> Bool {
        guard let value else { return true }
        return value.utf8.count <= limit && value.rangeOfCharacter(from:.controlCharacters) == nil
    }
    public func validate() throws {
        guard schema == 1 else { throw SessionLayoutError.unsupportedVersion }
        if let pendingRecoveryWindows { try SessionLayout(windows:pendingRecoveryWindows).validate() }
        guard windows.count <= 32,Set(windows.map(\.id)).count == windows.count,
              windows.reduce(0,{ $0+$1.tabs.count }) <= 1024 else { throw SessionLayoutError.invalid }
        var tabIDs = Set<UUID>()
        for window in windows {
            guard [window.x,window.y,window.width,window.height].allSatisfy(\.isFinite),
                  abs(window.x) <= 1_000_000,abs(window.y) <= 1_000_000,
                  (200...12000).contains(window.width),(150...12000).contains(window.height),
                  window.tabs.count <= 256 else { throw SessionLayoutError.invalid }
            for tab in window.tabs {
                guard tabIDs.insert(tab.id).inserted else { throw SessionLayoutError.invalid }
                try tab.validate()
            }
            guard window.selectedPinnedPage == nil || ["vault","sftp"].contains(window.selectedPinnedPage!) else { throw SessionLayoutError.invalid }
            if let selected = window.selectedTabID, !window.tabs.contains(where:{ $0.id == selected }) { throw SessionLayoutError.invalid }
            for location in [window.sftpLeft,window.sftpRight].compactMap({ $0 }) {
                guard Self.validText(location.path,limit:4096),Self.validText(location.hostID,limit:256) else { throw SessionLayoutError.invalid }
            }
        }
    }
}

public enum SessionLayoutError: Error { case invalid, unsupportedVersion, tooLarge, file(Int32) }

/// The UI debounces calls; I/O may run on its own serial queue. A failed write
/// leaves the preceding snapshot intact, and no reader follows a symlink.
public final class SessionLayoutStore {
    public static let maximumBytes = 2*1024*1024
    public let file: URL
    public init(directory: URL) { file = directory.appendingPathComponent("session-state.json") }
    public func read() throws -> SessionLayout? {
        let descriptor = open(file.path,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK)
        if descriptor < 0 { if errno == ENOENT { return nil }; throw SessionLayoutError.file(errno) }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor,&info) == 0,info.st_mode & S_IFMT == S_IFREG else { throw SessionLayoutError.invalid }
        guard info.st_size <= Self.maximumBytes else { throw SessionLayoutError.tooLarge }
        let handle = FileHandle(fileDescriptor:descriptor,closeOnDealloc:false)
        var data = Data()
        while let chunk = try handle.read(upToCount:65536),!chunk.isEmpty {
            data.append(chunk)
            guard data.count <= Self.maximumBytes else { throw SessionLayoutError.tooLarge }
        }
        // Foundation rejects overly nested JSON before the recursive split
        // decoder runs; valid workspaces contain at most six panes.
        _ = try JSONSerialization.jsonObject(with:data)
        let layout = try JSONDecoder().decode(SessionLayout.self,from:data)
        try layout.validate(); return layout
    }
    public func write(_ layout: SessionLayout) throws {
        try layout.validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(layout)
        guard data.count <= Self.maximumBytes else { throw SessionLayoutError.tooLarge }
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let temporary = directory.appendingPathComponent(".session-state-"+UUID().uuidString)
        let descriptor = open(temporary.path,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0o600)
        guard descriptor >= 0 else { throw SessionLayoutError.file(errno) }
        defer { close(descriptor); try? FileManager.default.removeItem(at:temporary) }
        try FileHandle(fileDescriptor:descriptor,closeOnDealloc:false).write(contentsOf:data)
        guard fsync(descriptor) == 0 else { throw SessionLayoutError.file(errno) }
        guard rename(temporary.path,file.path) == 0 else { throw SessionLayoutError.file(errno) }
    }
    /// Preserve the previous layout while atomically marking the new run dirty.
    @discardableResult public func beginRun() throws -> SessionLayout? {
        let previous = try read()
        var current = previous ?? SessionLayout(); current.cleanExit = false
        try write(current); return previous
    }
    /// Preserve invalid metadata without disabling all future checkpoints.
    /// Permission failures and unsafe filesystem objects still propagate.
    public func beginRecoverableRun() throws -> (previous:SessionLayout?,rejectedFile:URL?) {
        let previous:SessionLayout?
        do { previous = try read() }
        catch {
            let invalid:Bool
            switch error {
            case SessionLayoutError.invalid,SessionLayoutError.unsupportedVersion,SessionLayoutError.tooLarge,is DecodingError:
                invalid = true
            default:
                let cocoa = error as NSError
                invalid = cocoa.domain == NSCocoaErrorDomain && cocoa.code == 3840
            }
            guard invalid else { throw error }
            let descriptor = open(file.path,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK)
            guard descriptor >= 0 else { throw SessionLayoutError.file(errno) }
            defer { close(descriptor) }
            var info = stat()
            guard fstat(descriptor,&info) == 0,info.st_mode & S_IFMT == S_IFREG else { throw SessionLayoutError.invalid }
            guard fchmod(descriptor,0o600) == 0 else { throw SessionLayoutError.file(errno) }
            let rejected = file.deletingLastPathComponent().appendingPathComponent("session-state-rejected-"+UUID().uuidString+".json")
            guard rename(file.path,rejected.path) == 0 else { throw SessionLayoutError.file(errno) }
            try write(SessionLayout())
            return (nil,rejected)
        }
        var current = previous ?? SessionLayout(); current.cleanExit = false
        try write(current); return (previous,nil)
    }
}

/// Closed tabs are intentionally memory-only. A record is consumed only after
/// its replacement view has been installed successfully.
public final class ClosedSessionStack {
    public struct Entry {
        public let windowID: UUID, index: Int, tab: SessionLayout.Tab
        public init(windowID: UUID,index: Int,tab: SessionLayout.Tab) {
            self.windowID = windowID; self.index = max(2,index); self.tab = tab
        }
    }
    private var entries: [Entry] = []
    public init() {}
    public var count: Int { entries.count }
    public var latest: Entry? { entries.last }
    public func push(_ entry: Entry) throws {
        try entry.tab.validate(); entries.append(entry)
        if entries.count > 20 { entries.removeFirst(entries.count-20) }
    }
    @discardableResult public func consumeLatest() -> Entry? { entries.popLast() }
}
