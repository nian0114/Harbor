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

extension WorkerCDropTests {
    func testWidePreviewFitsSummaryAndTargetAfterResizing() throws {
        let host = NSView(frame:NSRect(x:0,y:0,width:1400,height:480))
        let preview = FileDropPreview(identifier:"preview")
        let url = URL(fileURLWithPath:"/tmp/release.txt")
        let zone = FileDropZone(icon:"file",title:"Upload",target:"Example:~/projects/release.txt",hint:"Drop")
        for route in ["Local", "SSH", "RDP", "VNC"] {
            let detail = route + String(repeating:" transfer",count:22)
            preview.show(in:host,urls:[url],detail:detail,zone:zone,alternate:route == "SSH" ? zone : nil)
            let header = try XCTUnwrap(preview.subviews.first { $0.accessibilityIdentifier() == "file-drop-summary" })
            let labels = header.subviews.compactMap { $0 as? NSTextField }
            XCTAssertEqual(labels.count,2)
            let grid = try XCTUnwrap(preview.subviews.first { $0.accessibilityIdentifier() == "preview" })
            let targets = grid.subviews.flatMap { $0.subviews }.flatMap { $0.subviews }.compactMap { $0 as? NSTextField }
            XCTAssertEqual(targets.count,route == "SSH" ? 2 : 1)
            for width:CGFloat in [300,1400] {
                host.frame.size.width = width
                host.layoutSubtreeIfNeeded()
                for field in labels + targets {
                    let parent = try XCTUnwrap(field.superview)
                    XCTAssertTrue(parent.bounds.contains(field.frame),route)
                    if width == 1400 {
                        XCTAssertGreaterThanOrEqual(field.alignmentRect(forFrame:field.frame).width,
                                                    ceil(field.attributedStringValue.size().width),route)
                    }
                }
            }
        }
    }

    func testSSHDividerAndInsertPreviewUseReleasePolicy() throws {
        let file = URL(fileURLWithPath:"/tmp/a ' b.txt")
        let host = NSView(frame:NSRect(x:0,y:0,width:900,height:400))
        let preview = FileDropPreview(identifier:"ssh-file-drop-overlay")
        for mode in FileDropConfiguration.Mode.allCases {
            let config = FileDropConfiguration(mode:mode)
            for x in [0.61,0.62,0.63] {
                for option in [true,false] {
                    let plan = try XCTUnwrap(SSHDropPlan(config:config,urls:[file],relativeX:x,option:option,host:"host",directory:nil))
                    XCTAssertEqual(plan.action,config.action(relativeX:x,option:option))
                    if plan.action == .upload {
                        XCTAssertNil(plan.insertion); XCTAssertEqual(plan.primary.target,"→ host:~/a ' b.txt")
                    } else {
                        XCTAssertEqual(plan.insertion,TerminalFileDrop.text(paths:[plan.action == .filename ? file.lastPathComponent : file.path]))
                        XCTAssertEqual(plan.insertion,(plan.alternate ?? plan.primary).target)
                    }
                    preview.show(in:host,urls:[file],detail:"SSH",zone:plan.primary,alternate:plan.alternate,
                                 alternateActive:plan.alternate != nil && plan.action != .upload)
                    preview.layoutSubtreeIfNeeded()
                    let grid = try XCTUnwrap(preview.subviews.first { $0.accessibilityIdentifier() == "ssh-file-drop-overlay" })
                    XCTAssertEqual(grid.subviews.count,mode == .zones ? 2 : 1)
                    if mode == .zones {
                        let a = grid.subviews[0], b = grid.subviews[1]
                        XCTAssertEqual(b.frame.minX-a.frame.maxX,12,accuracy:0.5)
                        XCTAssertEqual((a.frame.maxX+b.frame.minX)/2,558,accuracy:0.5)
                        XCTAssertEqual((x < 0.62 ? a : b).accessibilityIdentifier(),"file-drop-active")
                    }
                }
            }
        }
    }
}

extension WorkerCDropTests {
    func testDesktopPreviewReflectsRouteAndRechecksPermissionAtRelease() throws {
        let canvas = RdCanvasView(frame:NSRect(x:0,y:0,width:560,height:320),composited:false)
        let drag = Drag(urls:[URL(fileURLWithPath:"/tmp/report.pdf")])
        var allowed = true, drops = 0
        canvas.onFilesHover = { allowed }
        canvas.onFilesDrop = { _ in drops += 1; return true }
        XCTAssertEqual(canvas.draggingEntered(drag),.copy)
        let preview = try XCTUnwrap(canvas.subviews.compactMap { $0 as? FileDropPreview }.first)
        XCTAssertTrue(fields(preview).contains { $0.contains("Ctrl+V") })
        XCTAssertTrue(fields(preview).contains("MS-RDPECLIP → report.pdf"))
        allowed = false; XCTAssertFalse(canvas.performDragOperation(drag)); XCTAssertNil(preview.superview)
        allowed = true
        var route:DesktopFileTransferController.Context?
        canvas.vncDropZone = { DesktopFileTransferController.preview($0,context:route,warning:"SSH required") }
        XCTAssertEqual(canvas.draggingEntered(drag),.copy)
        XCTAssertTrue(fields(canvas).contains("SSH required")); XCTAssertEqual(drops,0)
        route = .init(target:.init(hostID:"target",quickTarget:nil,endpoint:"verified"),directory:"~/Incoming")
        XCTAssertEqual(canvas.draggingUpdated(drag),.copy)
        XCTAssertTrue(fields(canvas).contains("SFTP → ~/Incoming/report.pdf"))
        XCTAssertFalse(fields(canvas).contains("SSH required")); XCTAssertEqual(drops,0)
        canvas.draggingExited(drag); XCTAssertFalse(canvas.subviews.contains { $0 is FileDropPreview })
        XCTAssertTrue(canvas.performDragOperation(drag)); XCTAssertEqual(drops,1)
    }
}
