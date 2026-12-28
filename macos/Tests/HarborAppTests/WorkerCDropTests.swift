import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkerCDropTests: XCTestCase {
    private final class Drag: NSObject, NSDraggingInfo {
        let draggingPasteboard = NSPasteboard.withUniqueName()
        var draggingSourceOperationMask: NSDragOperation = .copy
        var draggingDestinationWindow: NSWindow? { nil }
        var draggingLocation: NSPoint { .zero }
        var draggedImageLocation: NSPoint { .zero }
        var draggedImage: NSImage? { nil }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 1 }
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 0
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
        func resetSpringLoading() {}
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?,
            classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
            using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        init(urls: [URL]) {
            super.init()
            draggingPasteboard.writeObjects(urls.map { $0 as NSURL })
        }
        deinit { draggingPasteboard.releaseGlobally() }
    }

    private func fields(_ view:NSView) -> [String] {
        [view].compactMap { ($0 as? NSTextField)?.stringValue } + view.subviews.flatMap(fields)
    }
    func testLocalPreviewStaysInOnePaneAndReactsToOptionWithoutInput() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("a ' \(UUID().uuidString)")
        try Data("preview".utf8).write(to:file)
        defer { try? FileManager.default.removeItem(at:file) }
        let session = Session(shell:"/bin/sh",rows:24,cols:80,scrollback:100)
        defer { session.close() }
        let pane = TerminalView(), sibling = TerminalView(), drag = Drag(urls:[file])
        pane.frame = NSRect(x:0,y:0,width:420,height:300); pane.session = session
        pane.inputMirror = { _ in XCTFail("Unexpected input") }; pane.onFocusRequest = { XCTFail("Unexpected focus") }
        XCTAssertTrue(pane.handleFileDrag(drag,perform:false,option:false))
        let preview = try XCTUnwrap(pane.subviews.compactMap { $0 as? FileDropPreview }.first)
        XCTAssertNil(preview.hitTest(.init(x:100,y:100)))
        XCTAssertTrue(fields(preview).contains(try XCTUnwrap(TerminalFileDrop.text(paths:[file.path]))))
        XCTAssertTrue(fields(preview).contains { $0.contains(ByteCountFormatter.string(fromByteCount:7,countStyle:.file)) })
        XCTAssertTrue(pane.handleFileDrag(drag,perform:false,option:true))
        XCTAssertTrue(fields(preview).contains(try XCTUnwrap(TerminalFileDrop.text(paths:[file.lastPathComponent]))))
        XCTAssertFalse(fields(preview).contains { $0.contains(file.deletingLastPathComponent().path) })
        XCTAssertFalse(sibling.subviews.contains { $0 is FileDropPreview })
        pane.draggingExited(drag); XCTAssertNil(preview.superview)
        XCTAssertEqual(pane.draggingEntered(drag),.copy)
        pane.draggingEnded(drag); XCTAssertFalse(pane.subviews.contains { $0 is FileDropPreview })
    }
}
