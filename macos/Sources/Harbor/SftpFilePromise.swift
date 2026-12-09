import AppKit
import UniformTypeIdentifiers

/// Own the delegate for as long as Finder owns the pasteboard writer. All
/// requests remain bound to the original connection, even after pane changes.
final class SftpFilePromise: NSFilePromiseProvider {
    private var request: Request?
    override init() { super.init() }
    convenience init(pane:SftpPane, entry:FsEntry, payload:String) {
        self.init()
        let request = Request(pane:pane,entry:entry)
        self.request = request
        fileType = entry.isDir ? UTType.folder.identifier : UTType.data.identifier
        delegate = request
        userInfo = payload
    }
    required init?(coder:NSCoder) { nil }
    override func writableTypes(for pasteboard:NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for:pasteboard) + [.string]
    }
    override func pasteboardPropertyList(forType type:NSPasteboard.PasteboardType) -> Any? {
        type == .string ? userInfo : super.pasteboardPropertyList(forType:type)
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
