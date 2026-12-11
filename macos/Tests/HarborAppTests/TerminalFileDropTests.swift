import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalFileDropTests: XCTestCase {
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

    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        return condition()
    }

    func testMultiplePathsRoundTripThroughShellWithoutExpansion() throws {
        let paths = ["/tmp/image.png", "/tmp/screen shot.png", "/tmp/a'b.png",
                     "/tmp/\u{56fe}\u{7247}.png", "/tmp/$(echo expanded);`echo expanded`*.png"]
        let drag = Drag(urls: paths.map { URL(fileURLWithPath: $0) })
        let text = try XCTUnwrap(TerminalFileDrop.text(from: drag.draggingPasteboard))
        let shell = Process(), output = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "printf '%s\\0' " + text]
        shell.standardOutput = output
        try shell.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        shell.waitUntilExit()
        XCTAssertEqual(shell.terminationStatus, 0)
        XCTAssertEqual(bytes, Data((paths.joined(separator: "\0") + "\0").utf8))
    }

    func testTextWebURLsAndControlCharactersAreRejected() {
        let drag = Drag(urls: [])
        XCTAssertNil(TerminalFileDrop.text(from: drag.draggingPasteboard))
        drag.draggingPasteboard.setString("/tmp/image.png", forType: .string)
        XCTAssertNil(TerminalFileDrop.text(from: drag.draggingPasteboard))
        for url in [URL(string: "https://example.com/image.png")!,
                    URL(fileURLWithPath: "/tmp/line\nbreak.png"),
                    URL(fileURLWithPath: "/tmp/escape\u{1b}.png")] {
            drag.draggingPasteboard.clearContents()
            drag.draggingPasteboard.writeObjects([url as NSURL])
            XCTAssertNil(TerminalFileDrop.text(from: drag.draggingPasteboard))
        }
    }

    func testFilenameOnlyDropPreservesShellQuotingAndDoesNotExposeParentPath() throws {
        let names = ["screen shot.png", "a'b.txt", "$(echo expanded);`echo expanded`*.md"]
        let drag = Drag(urls: names.map { URL(fileURLWithPath: "/tmp/private folder/" + $0) })
        let text = try XCTUnwrap(TerminalFileDrop.text(from: drag.draggingPasteboard, filenamesOnly: true))
        let shell = Process(), output = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "printf '%s\\0' " + text]
        shell.standardOutput = output
        try shell.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        shell.waitUntilExit()
        XCTAssertEqual(shell.terminationStatus, 0)
        XCTAssertEqual(bytes, Data((names.joined(separator: "\0") + "\0").utf8))
        XCTAssertFalse(text.contains("private folder"))
    }

    func testDropDeliversBracketedPasteToLocalForegroundProgramWithoutSubmitting() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let capture = directory.appendingPathComponent("input")
        let shell = directory.appendingPathComponent("shell")
        try "#!/bin/sh\nstty raw -echo\nexec /bin/cat > '\(capture.path)'\n"
            .write(to: shell, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shell.path)
        let session = Session(shell: shell.path, rows: 24, cols: 80, scrollback: 100)
        defer { session.close() }
        XCTAssertTrue(waitUntil { FileManager.default.fileExists(atPath: capture.path) })
        let terminal = TerminalView(); terminal.session = session
        XCTAssertTrue(terminal.registeredDraggedTypes.contains(.fileURL))
        let vt = try XCTUnwrap(session.vt)
        let enablePaste = "\u{1b}[?2004h"
        enablePaste.withCString { hb_vt_feed(vt, $0, enablePaste.utf8.count) }
        let drag = Drag(urls: [URL(fileURLWithPath: "/tmp/screen shot.png"),
                               URL(fileURLWithPath: "/tmp/second.png")])
        var focused = 0, mirrored: [String] = []
        terminal.onFocusRequest = { focused += 1 }
        terminal.inputMirror = { if case .paste(let text) = $0 { mirrored.append(text) } }
        XCTAssertEqual(terminal.draggingEntered(drag), .copy)
        XCTAssertEqual(terminal.draggingUpdated(drag), .copy)
        XCTAssertTrue(terminal.prepareForDragOperation(drag))
        XCTAssertTrue(terminal.performDragOperation(drag))
        let text = "'/tmp/screen shot.png' /tmp/second.png "
        let expected = Data(("\u{1b}[200~" + text + "\u{1b}[201~").utf8)
        XCTAssertTrue(waitUntil { (try? Data(contentsOf: capture)) == expected })
        XCTAssertEqual(mirrored, [text])
        XCTAssertEqual(focused, 1)

        // Recheck destination eligibility at every stage, including mouse-up.
        drag.draggingSourceOperationMask = .move
        XCTAssertEqual(terminal.draggingEntered(drag), [])
        XCTAssertFalse(terminal.performDragOperation(drag))
        drag.draggingSourceOperationMask = .copy
        terminal.offlineInput = { _ in XCTFail("File drops must not enter an offline queue") }
        XCTAssertFalse(terminal.performDragOperation(drag))
        terminal.offlineInput = nil
        terminal.extVt = vt; terminal.extWritable = true
        XCTAssertEqual(terminal.draggingUpdated(drag), [])
        XCTAssertFalse(terminal.performDragOperation(drag))
        terminal.extVt = nil
        let preview = TerminalView(preview: true); preview.session = session
        XCTAssertFalse(preview.registeredDraggedTypes.contains(.fileURL))
        XCTAssertFalse(preview.performDragOperation(drag))
        session.close()
        XCTAssertTrue(waitUntil { !session.alive })
        XCTAssertFalse(terminal.prepareForDragOperation(drag))
        XCTAssertFalse(terminal.performDragOperation(drag))
        XCTAssertEqual(mirrored, [text])
    }
}
