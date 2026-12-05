import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class PaletteLogExportTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }

    func testWindowExportWritesCSVAndReportsTheFileAndRecordCount() throws {
        let window = MainWindow(); window.isReleasedWhenClosed = false
        defer { OperationFeedback.dismissAll(in: window); window.close() }
        let root = try XCTUnwrap(window.contentView)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("palette-logs.csv")
        let expected = try VaultExport(vault: try XCTUnwrap(Vault.shared.vault), kind: .logsCSV)
        window.exportLogs(path: url.path)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), expected.text)
        let toast = try XCTUnwrap(all(root).compactMap { $0 as? SftpToast }.first)
        XCTAssertEqual(toast.kind, .info)
        XCTAssertTrue(toast.accessibilityLabel()?.contains(
            String(format: L("已导出 %d 条日志到 %@（全部记录）"), expected.count, url.lastPathComponent)) == true)
    }

    func testWindowExportReportsWriteFailureInsteadOfSilentlySucceeding() throws {
        let window = MainWindow(); window.isReleasedWhenClosed = false
        defer { OperationFeedback.dismissAll(in: window); window.close() }
        let root = try XCTUnwrap(window.contentView)
        // A regular file cannot also be the parent directory of the export.
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("not a directory".utf8).write(to: parent)
        defer { try? FileManager.default.removeItem(at: parent) }
        let target = parent.appendingPathComponent("logs.csv")
        window.exportLogs(path: target.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        let toasts = all(root).compactMap { $0 as? SftpToast }
        XCTAssertEqual(toasts.count, 1)
        XCTAssertEqual(toasts.first?.kind, .err)
        XCTAssertTrue(toasts.first?.accessibilityLabel()?.contains("logs.csv") == true)
    }
}
