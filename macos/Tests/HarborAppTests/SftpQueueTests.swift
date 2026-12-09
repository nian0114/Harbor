import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SftpQueueTests: XCTestCase {
    func testExistingQueueSurfaceAndDrawnSeparatorFollowEveryApplicationSkin() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let dock = TransferQueueDock()
        let row = TransferQueueRow(frame: NSRect(x: 0, y: 0, width: 300, height: 32))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 32,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            XCTAssertEqual(dock.layer?.backgroundColor, skin.color("surface-2").color.cgColor)
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
            NSColor.clear.setFill(); row.bounds.fill(using: .copy); row.draw(row.bounds)
            NSGraphicsContext.restoreGraphicsState()
            let pixel = try XCTUnwrap(bitmap.colorAt(x: 150, y: 31)?.usingColorSpace(.sRGB))
            let expected = try XCTUnwrap(skin.color("line-soft").color.usingColorSpace(.sRGB))
            XCTAssertEqual(pixel.redComponent, expected.redComponent, accuracy: 1.0 / 255)
            XCTAssertEqual(pixel.greenComponent, expected.greenComponent, accuracy: 1.0 / 255)
            XCTAssertEqual(pixel.blueComponent, expected.blueComponent, accuracy: 1.0 / 255)
            XCTAssertEqual(pixel.alphaComponent, 1)
        }
    }
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    private func settle(_ view: NSView, until: () -> Bool = { true }) {
        let end = Date(timeIntervalSinceNow: 4)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            for _ in 0..<4 { view.layoutSubtreeIfNeeded() }
        } while !until() && Date() < end
    }
    private func mount(_ view: NSView, width: CGFloat = 1400, height: CGFloat = 700) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.frame = window.contentView!.bounds; view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(view); settle(view)
        return window
    }
    func testRetentionKeepsAllFailuresAndRunsAndOnlyThreeLatestCompletedResults() {
        let jobs = (0..<10).map { i -> Xfer in
            let job = Xfer(); job.id = i; job.state = i == 0 ? .run : i == 1 ? .fail : .done
            job.finishedSequence = 10 - i; return job
        }
        let retained = TransferQueueRetention.retained(jobs)
        XCTAssertEqual(retained.map(\.id), [0, 1, 2, 3, 4])
        jobs[2].state = .cancel
        XCTAssertEqual(TransferQueueRetention.retained(jobs).map(\.id), [0, 1, 2, 3, 4])
    }

    func testEditedFileUsesTheQueueAndOriginalPathAfterBrowserNavigation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let original = dir.appendingPathComponent("original"), other = dir.appendingPathComponent("other")
        for path in [original,other] { try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true) }
        defer { try? FileManager.default.removeItem(at:dir) }
        let source = dir.appendingPathComponent("cached.txt"), target = original.appendingPathComponent("remote.txt")
        try Data("edited contents".utf8).write(to:source)
        try Data("old contents".utf8).write(to:target)
        let view = SftpView(notifications:NotifyCenter(system:NoopSystemNotifier())), window = mount(view)
        defer { view.teardown(); window.close() }
        let pane = view.panes[1]; pane.pick(nil)
        settle(view) { pane.state == .browse }
        pane.browseTo(other.path,nav:true); settle(view) { pane.cwd == other.path }
        view.enqueueEditedFile(localPath:source.path,remotePath:target.path,to:pane)
        settle(view) { !view.xers.isEmpty && view.xers.allSatisfy { $0.state != .run } }
        let transfer = try XCTUnwrap(view.xers.last)
        XCTAssertEqual(transfer.state,.done); XCTAssertNotNil(transfer.row)
        XCTAssertEqual(try Data(contentsOf:target),Data("edited contents".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath:other.appendingPathComponent("remote.txt").path))
        view.enqueueEditedFile(localPath:dir.appendingPathComponent("missing.txt").path,
            remotePath:original.appendingPathComponent("failure.txt").path,to:pane)
        settle(view) { view.xers.last?.state == .fail }
        XCTAssertEqual(view.xers.last?.state,.fail)
        XCTAssertFalse(view.xers.last?.err?.isEmpty ?? true)
    }

    func testRealCopiesKeepThreeResultsAndFailureClearDoesNotRemoveOtherHistory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let left = dir.appendingPathComponent("left"), right = dir.appendingPathComponent("right")
        for path in [left, right] { try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: dir) }
        for i in 0..<6 {
            let name = i.isMultiple(of: 2) ? "file-\(i).txt" : "资料-\(i).txt"
            try Data("real copy \(name)".utf8).write(to: left.appendingPathComponent(name))
        }
        let view = SftpView(notifications: NotifyCenter(system: NoopSystemNotifier())); let window = mount(view); defer { view.teardown(); window.close() }
        for pane in view.panes { pane.pick(nil) }; settle(view) { view.panes.allSatisfy { $0.state == .browse } }
        view.panes[0].browseTo(left.path, nav: true); view.panes[1].browseTo(right.path, nav: true)
        settle(view) { view.panes[0].shown.count == 6 && view.panes[1].cwd == right.path }
        let entries = view.panes[0].shown
        for entry in entries {
            view.xferEnqueue(sp: view.panes[0], items: [entry], dp: view.panes[1])
            view.xers.forEach { $0.notifyResult = false }
            settle(view) { view.xers.allSatisfy { $0.state != .run } }
            XCTAssertEqual(try Data(contentsOf: right.appendingPathComponent(entry.name)), Data("real copy \(entry.name)".utf8))
        }
        XCTAssertEqual(view.xers.count, 3)
        XCTAssertTrue(view.xers.allSatisfy { $0.pct?.stringValue == L("完成") })
        XCTAssertTrue(view.xers.allSatisfy { $0.statusIcon?.iconName == "check" })
        XCTAssertTrue(view.xers.allSatisfy { job in
            job.statusIcon?.layer?.sublayers?.first?.animation(forKey: "transfer-running") == nil
        })
        XCTAssertTrue(view.xers.allSatisfy { job in
            guard let progress = job.progress else { return false }
            return abs(progress.filledWidth - progress.bounds.width) < 0.5
        })
        XCTAssertTrue(view.xers.allSatisfy { $0.pct?.toolTip?.hasPrefix(L("完成")) == true })
        let dock = try XCTUnwrap(descendants(view).compactMap { $0 as? TransferQueueDock }.first)
        // The header follows localized natural text/button height. All three
        // retained results must remain visible without clipping the last row.
        let lastRow = try XCTUnwrap(view.xers.last?.row)
        let rowFrame = lastRow.convert(lastRow.bounds, to: dock.scroll.documentView)
        XCTAssertGreaterThan(rowFrame.height, 0)
        XCTAssertGreaterThanOrEqual(rowFrame.minY, dock.headerHeight - 0.5)
        XCTAssertLessThanOrEqual(rowFrame.maxY, dock.scroll.contentView.bounds.maxY + 0.5)
        try FileManager.default.removeItem(at: right)
        view.xferEnqueue(sp: view.panes[0], items: [try XCTUnwrap(entries.first)], dp: view.panes[1])
        view.xers.forEach { $0.notifyResult = false }
        settle(view) { view.xers.contains { $0.state == .fail } }
        XCTAssertEqual(view.xers.filter { $0.state == .fail }.count, 1)
        XCTAssertEqual(view.xers.first { $0.state == .fail }?.statusIcon?.iconName, "x")
        view.devClearDone(); XCTAssertEqual(view.xers.count, 1)
        let clear = try XCTUnwrap(descendants(view).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "xers-clear-failed" })
        clear.performClick(nil); settle(view)
        XCTAssertTrue(view.xers.isEmpty); XCTAssertEqual(dock.frame.height, 0)
    }

    func testDockCapsAtOneHundredEightyAndIncludesHeaderInScrollDocument() {
        let dock = TransferQueueDock(); dock.headerHeight = 41; dock.rowsHeight = 360
        dock.scroll.scrollerStyle = .legacy
        let window = mount(dock, width: 640, height: 180); defer { window.close() }
        XCTAssertEqual(dock.scroll.documentView?.frame.size, NSSize(width: dock.scroll.contentSize.width, height: 401))
        dock.scroll.contentView.scroll(to: NSPoint(x: 0, y: 222))
        XCTAssertGreaterThan(dock.scroll.contentView.bounds.minY, dock.headerHeight)
    }
}
