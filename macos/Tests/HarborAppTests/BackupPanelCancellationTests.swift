import AppKit
import XCTest
@testable import Harbor

final class BackupPanelCancellationTests: XCTestCase {
    func testCancellingTheActualImportFilePanelDoesNotPresentAReadError() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.makeKeyAndOrderFront(nil)
        let page = AppearancePanel(); window.contentView = page
        var cancelled = false
        let start = Date()
        let timer = Timer(timeInterval: 0.05, repeats: true) { timer in
            if let panel = NSApp.windows.compactMap({ $0 as? NSOpenPanel }).first(where: { $0.isVisible }) {
                cancelled = true; panel.cancel(nil); timer.invalidate()
            } else if Date().timeIntervalSince(start) > 5 {
                NSApp.abortModal(); timer.invalidate()
            }
        }
        for mode in [RunLoop.Mode.default, .common, RunLoop.Mode("NSModalPanelRunLoopMode")] {
            RunLoop.main.add(timer, forMode: mode)
        }
        defer {
            timer.invalidate()
            while let sheet = window.attachedSheet {
                DialogRegistry.shared.untrack(sheet); window.endSheet(sheet); sheet.orderOut(nil)
            }
            window.close()
        }
        page.importBackup()
        XCTAssertTrue(cancelled, "The actual native panel must have been cancelled")
        let dialogs = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(DialogRegistry.shared.json.utf8)) as? [[String: Any]])
        XCTAssertFalse(dialogs.contains { $0["kind"] as? String == "bk-toast" })
        XCTAssertNil(window.attachedSheet)
    }
}
