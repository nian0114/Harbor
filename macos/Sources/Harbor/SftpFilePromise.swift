import AppKit
import UniformTypeIdentifiers

/// Own the delegate for as long as Finder owns the pasteboard writer. All
/// requests remain bound to the original connection, even after pane changes.
final class SftpFilePromise: NSFilePromiseProvider {
    private var request: Request?
    override init() { super.init() }
    static let pathType = NSPasteboard.PasteboardType("com.harbor.sftp-path")
    convenience init(pane:SftpPane, entry:FsEntry) {
        self.init()
        let request = Request(pane:pane,entry:entry)
        self.request = request
        fileType = entry.isDir ? UTType.folder.identifier : UTType.data.identifier
        delegate = request
        userInfo = entry.path
    }
    required init?(coder:NSCoder) { nil }
    override func writableTypes(for pasteboard:NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for:pasteboard) + [Self.pathType]
    }
    override func pasteboardPropertyList(forType type:NSPasteboard.PasteboardType) -> Any? {
        type == Self.pathType ? userInfo : super.pasteboardPropertyList(forType:type)
    }

    static func entries(from items: [NSPasteboardItem], shown: [FsEntry]) -> [FsEntry]? {
        guard !items.isEmpty else { return nil }
        var available = Dictionary(shown.map { (Data($0.path.utf8), $0) },
                                   uniquingKeysWith: { first, _ in first })
        var entries: [FsEntry] = []
        for item in items {
            guard let path = item.string(forType: pathType),
                  let entry = available.removeValue(forKey: Data(path.utf8)) else { return nil }
            entries.append(entry)
        }
        return entries
    }

    private final class Request:NSObject,NSFilePromiseProviderDelegate {
        weak var pane:SftpPane?
        let entry:FsEntry
        let generation:UUID
        init(pane:SftpPane,entry:FsEntry) {
            self.pane = pane; self.entry = entry; generation = pane.transferGeneration
        }
        func filePromiseProvider(_ provider:NSFilePromiseProvider,fileNameForType type:String) -> String { entry.name }
        func operationQueue(for provider:NSFilePromiseProvider) -> OperationQueue { .main }
        func filePromiseProvider(_ provider:NSFilePromiseProvider,writePromiseTo url:URL,
                                 completionHandler:@escaping (Error?) -> Void) {
            guard let pane, pane.transferGeneration == generation, pane.state == .browse, !pane.isLocal else {
                completionHandler(CocoaError(.fileReadUnknown)); return
            }
            pane.v.downloadPromise(from:pane,entry:entry,to:url,completion:completionHandler)
        }
    }
}
