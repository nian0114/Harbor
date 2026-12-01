import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class EmptyStateLayoutTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func settle(_ view: NSView) {
        for _ in 0..<5 { view.needsLayout = true; view.layoutSubtreeIfNeeded() }
    }
    func testTileAndTitleHaveTheExtraIconMargin() throws {
        let empty = vEmptyState(icon: "search", title: "No matches")
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 500))
        empty.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(empty)
        NSLayoutConstraint.activate([empty.widthAnchor.constraint(equalToConstant: 400),
            empty.topAnchor.constraint(equalTo: root.topAnchor), empty.leadingAnchor.constraint(equalTo: root.leadingAnchor)])
        settle(root)
        let icon = try XCTUnwrap(descendants(empty).compactMap { $0 as? NSImageView }.first)
        let tile = try XCTUnwrap(icon.superview)
        let title = try XCTUnwrap(descendants(empty).compactMap { $0 as? NSTextField }.first)
        XCTAssertEqual(tile.frame.size, NSSize(width: 58, height: 58))
        XCTAssertEqual(icon.frame, NSRect(x: 17, y: 17, width: 24, height: 24))
        let text = title.alignmentRect(forFrame: title.frame)
        XCTAssertEqual(text.minY - tile.frame.maxY, 16, accuracy: 0.5)
        XCTAssertEqual(empty.bounds.maxY - text.maxY, 60, accuracy: 0.5)
    }
    func testSubtitleReflowsWithoutLosingItsLastLine() throws {
        let original = String(repeating: "A long hint with words and spaces. ", count: 6)
        let empty = vEmptyState(icon: "broadcast", title: "Empty", sub: original)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 1000))
        root.addSubview(empty); empty.translatesAutoresizingMaskIntoConstraints = false
        let width = empty.widthAnchor.constraint(equalToConstant: 500)
        NSLayoutConstraint.activate([width, empty.topAnchor.constraint(equalTo: root.topAnchor),
            empty.leadingAnchor.constraint(equalTo: root.leadingAnchor)])
        settle(root)
        let sub = try XCTUnwrap(descendants(empty).compactMap { $0 as? NSTextField }.first { $0.stringValue == original })
        let wide = empty.frame.height
        XCTAssertLessThanOrEqual(sub.alignmentRect(forFrame: sub.frame).width, 380)
        width.constant = 220; settle(root)
        XCTAssertGreaterThan(empty.frame.height, wide)
        let paragraph = try XCTUnwrap(sub.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(paragraph.minimumLineHeight, 20)
        XCTAssertEqual(paragraph.maximumLineHeight, 20)
        XCTAssertEqual(paragraph.alignment, .center)
        let required = sub.attributedStringValue.boundingRect(with: NSSize(width: sub.alignmentRect(forFrame: sub.frame).width,
            height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        XCTAssertGreaterThanOrEqual(sub.frame.height, ceil(required)-1)
        XCTAssertEqual(sub.stringValue, original)
        width.constant = 500; settle(root)
        XCTAssertEqual(empty.frame.height, wide, accuracy: 1)
    }
    func testCenteredSubtitleActuallyDrawsBothLinesAroundTheSameCenter() throws {
        let empty = vEmptyState(icon: "search", title: "Empty", sub: "MMMMMMMM\nMM")
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        root.addSubview(empty); empty.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([empty.widthAnchor.constraint(equalToConstant: 400),
            empty.leadingAnchor.constraint(equalTo: root.leadingAnchor), empty.topAnchor.constraint(equalTo: root.topAnchor)])
        settle(root)
        let sub = try XCTUnwrap(descendants(empty).compactMap { $0 as? NSTextField }.first { $0.stringValue.contains("MMMM") })
        let width = Int(ceil(sub.bounds.width)), height = Int(ceil(sub.bounds.height))
        let canvas = try XCTUnwrap(UICaptureBitmap(width: width, height: height))
        canvas.paint(sub, in: NSRect(x: 0, y: 0, width: width, height: height))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.png)))
        func center(_ rows: Range<Int>) throws -> CGFloat {
            var columns: [Int] = []
            for y in rows { for x in 0..<width {
                var pixel = [Int](repeating: 0, count: 4); bitmap.getPixel(&pixel, atX: x, y: y)
                if pixel[3] > 100 { columns.append(x) }
            } }
            XCTAssertGreaterThan(columns.count, 10)
            return CGFloat(try XCTUnwrap(columns.min()) + XCTUnwrap(columns.max()))/2
        }
        let first = try center(0..<20), last = try center(20..<height)
        XCTAssertEqual(first, last, accuracy: 1.5)
        XCTAssertEqual(first, CGFloat(width)/2, accuracy: 2)
    }
    func testTileGradientRunsTopToBottomAndClipsCornersInBothThemes() throws {
        let previous = Theme.mode; defer { Theme.mode = previous; Theme.reapply() }
        let empty = vEmptyState(icon: "search", title: "Empty")
        let icon = try XCTUnwrap(descendants(empty).compactMap { $0 as? NSImageView }.first)
        let tile = try XCTUnwrap(icon.superview)
        for mode: Theme.Mode in [.light, .dark] {
            Theme.mode = mode; Theme.reapply(); tile.needsDisplay = true
            let canvas = try XCTUnwrap(UICaptureBitmap(width: 58, height: 58))
            canvas.paint(tile, in: NSRect(x: 0, y: 0, width: 58, height: 58))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.png)))
            func pixel(_ x: Int, _ y: Int) -> [Int] {
                var rgba = [Int](repeating: 0, count: 4)
                bitmap.getPixel(&rgba, atX: x, y: y); return rgba
            }
            let top = pixel(29, 1), bottom = pixel(29, 56)
            XCTAssertEqual(Double(top[0]), Theme.scroll1.r * 255, accuracy: 2)
            XCTAssertGreaterThan(top[0], bottom[0])
            XCTAssertEqual(pixel(0, 0)[3], 0)
        }
    }
    func testTableEmptyRowClearsTheHeaderAndSurvivesRowChanges() throws {
        let card = VTableCard()
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
        root.addSubview(card); card.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([card.widthAnchor.constraint(equalToConstant: 500),
            card.topAnchor.constraint(equalTo: root.topAnchor), card.leadingAnchor.constraint(equalTo: root.leadingAnchor)])
        for count in [0, 3, 0] {
            card.setRows(count, emptyText: "No matches"); settle(root)
            let text = try XCTUnwrap(descendants(card).compactMap { $0 as? NSTextField }.first { $0.stringValue == "No matches" })
            XCTAssertEqual(text.isHidden, count != 0)
            if count == 0 {
                let rect = card.contentSurface.convert(text.alignmentRect(forFrame: text.frame), from: text.superview)
                XCTAssertEqual(card.bounds.height - rect.maxY, 37+26, accuracy: 0.5)
                XCTAssertEqual(rect.minY, 26, accuracy: 0.5)
                XCTAssertEqual(text.font?.pointSize, 13)
            } else { XCTAssertEqual(card.frame.height, 37+3*40, accuracy: 0.5) }
        }
    }
    func testHostsEmptyStartsBelowItsHeadingAndKeepsItsActionsInAScrollDocument() throws {
        let page = HostsPage(frame: NSRect(x: 0, y: 0, width: 1200, height: 700))
        page.devSearch("no-matching-host-empty-layout-fixture")
        for size in [NSSize(width: 1200, height: 700), NSSize(width: 578, height: 280)] {
            page.setFrameSize(size); settle(page)
            let tile = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "empty-state-tile" })
            let empty = try XCTUnwrap(tile.superview)
            let scroll = try XCTUnwrap(empty.enclosingScrollView)
            XCTAssertFalse(scroll.isHidden)
            XCTAssertEqual(tile.frame.minY, 0, accuracy: 0.5)
            XCTAssertEqual(empty.frame.width, scroll.contentSize.width, accuracy: 0.5)
            let clear = try XCTUnwrap(descendants(empty).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "hosts-empty-clear" })
            let create = try XCTUnwrap(descendants(empty).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "hosts-empty-new" })
            XCTAssertTrue(clear.target === page); XCTAssertTrue(create.target === page)
            for button in [clear, create] {
                XCTAssertEqual(button.frame.width-ceil(button.attributedTitle.size().width), 20, accuracy: 0.5)
            }
            let buttonRect = empty.convert(create.bounds, from: create)
            XCTAssertLessThanOrEqual(buttonRect.maxY, empty.bounds.height-60)
            let document = try XCTUnwrap(scroll.documentView)
            XCTAssertGreaterThanOrEqual(document.bounds.height, scroll.contentSize.height)
            XCTAssertEqual(empty.frame.midY, document.bounds.midY, accuracy:0.5)
            if size.height == 280 { XCTAssertGreaterThan(empty.bounds.height, scroll.contentSize.height) }
        }
        let clear = try XCTUnwrap(descendants(page).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "hosts-empty-clear" })
        clear.performClick(nil)
        let search = try XCTUnwrap(descendants(page).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hosts-search" })
        XCTAssertEqual(search.stringValue, "")
    }
    func testShareEmptyIncludesTheRealToolbarInstructionWithinItsInlinePadding() throws {
        let page = SharePage(frame: NSRect(x: 0, y: 0, width: 578, height: 400))
        settle(page)
        let label = try XCTUnwrap(descendants(page).compactMap { $0 as? NSTextField }.first { $0.stringValue.contains("FR-12") })
        let empty = try XCTUnwrap(label.superview)
        let tile = try XCTUnwrap(empty.subviews.first { $0.accessibilityIdentifier() == "empty-state-tile" })
        XCTAssertEqual(tile.frame.minY, 40, accuracy: 0.5)
        let textRect = label.alignmentRect(forFrame: label.frame)
        XCTAssertEqual(empty.bounds.height-textRect.maxY, 40, accuracy: 0.5)
        XCTAssertLessThanOrEqual(textRect.width, 380)
        XCTAssertTrue(label.stringValue.contains(L("标签页")))
    }
}
