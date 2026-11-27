import AppKit
import XCTest
@testable import Harbor

final class SftpEmptyLayoutTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    func testSelectionHintFollowsTheHostListAndWrapsInsideTheScrollDocument() throws {
        let view = SftpView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))
        for size in [NSSize(width: 1400, height: 900), NSSize(width: 640, height: 300), NSSize(width: 1400, height: 900)] {
            view.setFrameSize(size)
            for _ in 0..<6 { view.needsLayout = true; view.layoutSubtreeIfNeeded() }
            for side in 0..<2 {
                let hint = try XCTUnwrap(descendants(view).compactMap { $0 as? NSTextField }.first {
                    $0.accessibilityIdentifier() == "sftp-selection-hint-\(side)" })
                let list = try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == "sftp-hostlist-\(side)" })
                let scroll = try XCTUnwrap(hint.enclosingScrollView)
                let doc = try XCTUnwrap(scroll.documentView)
                XCTAssertTrue(list.enclosingScrollView === scroll)
                let text = doc.convert(hint.alignmentRect(forFrame: hint.frame), from: hint.superview)
                let hosts = doc.convert(list.bounds, from: list)
                XCTAssertEqual(text.minY-hosts.maxY, 20, accuracy: 0.5)
                XCTAssertEqual(doc.bounds.height-text.maxY, 20, accuracy: 0.5)
                XCTAssertEqual(text.width, doc.bounds.width-40, accuracy: 0.5)
                XCTAssertEqual(hint.font?.pointSize, 14)
                let required = hint.attributedStringValue.boundingRect(with: NSSize(width: text.width,
                    height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
                XCTAssertGreaterThanOrEqual(hint.frame.height, ceil(required)-1)
                let local = try XCTUnwrap(descendants(view).compactMap { $0 as? NSButton }.first {
                    $0.accessibilityIdentifier() == "sftp-local-\(side)" })
                XCTAssertNotNil(local.target); XCTAssertNotNil(local.action)
            }
        }
    }
    func testFileEmptyTextBelongsBelowTheTableHeader() throws {
        let view = SftpView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900))
        for _ in 0..<5 { view.layoutSubtreeIfNeeded() }
        let label = try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == "sftp-file-empty-0" })
        let table = try XCTUnwrap(descendants(view).compactMap { $0 as? NSTableView }.first)
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        let parent = try XCTUnwrap(label.superview)
        let content = parent.convert(scroll.contentView.bounds, from: scroll.contentView)
        let text = parent.convert(label.alignmentRect(forFrame: label.frame), from: label.superview)
        XCTAssertEqual(content.maxY-text.maxY, 22, accuracy: 0.5)
        XCTAssertFalse(label.superview === scroll)
    }
}
