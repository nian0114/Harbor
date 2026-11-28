import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SSHConnectionProgressTests: XCTestCase {
    private func color(_ view: NSView) -> String {
        guard let cg = view.layer?.backgroundColor, let c = NSColor(cgColor: cg)?.usingColorSpace(.sRGB) else { return "nil" }
        return String(format: "%02x%02x%02x", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func mount(_ view: NSView, width: CGFloat = 700, height: CGFloat = 500) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.frame = window.contentView!.bounds; view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(view)
        window.contentView!.layoutSubtreeIfNeeded()
        return window
    }
    func testRealFiveStageEventsDriveNodesAndImmediateFlexibleBars() {
        let track = SSHConnectionProgress(frame: NSRect(x: 0, y: 0, width: 430, height: 22))
        track.layoutSubtreeIfNeeded()
        XCTAssertEqual(track.nodes.count, 5); XCTAssertEqual(track.bars.count, 4)
        XCTAssertTrue(track.nodes.allSatisfy { color($0) == "cfd6de" })
        for index in 0..<5 {
            track.advance(to: index)
            XCTAssertEqual(track.nodes.map(color), (0..<5).map { $0 <= index ? "2f7cf6" : "cfd6de" })
            XCTAssertEqual(track.bars.map(color), (0..<4).map { $0 < index ? "2f7cf6" : "cfd6de" })
            XCTAssertTrue(track.bars.allSatisfy { ($0.layer?.animationKeys() ?? []).isEmpty })
            for node in track.nodes {
                XCTAssertEqual(node.frame.size, NSSize(width: 22, height: 22))
                XCTAssertEqual(node.layer?.cornerRadius, 11)
                XCTAssertEqual(node.subviews.first?.frame.size, NSSize(width: 11, height: 11))
            }
        }
        XCTAssertEqual(track.bars[0].frame.size, NSSize(width: 80, height: 3))
        track.frame.size.width = 330; track.needsLayout = true; track.layoutSubtreeIfNeeded()
        XCTAssertEqual(track.bars[0].frame.width, 55)
        XCTAssertEqual(track.nodes.last?.frame.maxX, 330)
    }
    func testRepeatedHandshakeNewHopAndFailurePreserveActualStage() {
        let track = SSHConnectionProgress()
        track.advance(to: 2); track.advance(to: 2)
        XCTAssertEqual(track.current, 2)
        track.advance(to: -1); track.advance(to: 99)
        XCTAssertEqual(track.current, 2)
        track.stop()
        XCTAssertTrue(track.failed)
        XCTAssertTrue(track.nodes.allSatisfy { ($0.layer?.animationKeys() ?? []).isEmpty })
        XCTAssertEqual(track.bars.map(color), ["2f7cf6", "2f7cf6", "cfd6de", "cfd6de"])
        track.advance(to: 0) // The next jump hop resolves separately.
        XCTAssertEqual(track.current, 0); XCTAssertFalse(track.failed)
        XCTAssertTrue(track.bars.allSatisfy { color($0) == "cfd6de" })
    }
    func testProgressRetainsPendingGrayAndRecolorsReachedStagesOnThemeChange() {
        let previous = Theme.mode; defer { Theme.mode = previous; Theme.reapply() }
        Theme.mode = .light
        let track = SSHConnectionProgress(); track.advance(to: 2)
        Theme.mode = .dark; Theme.reapply()
        XCTAssertEqual(track.nodes.map(color), ["5a93f7", "5a93f7", "5a93f7", "cfd6de", "cfd6de"])
        XCTAssertEqual(track.bars.map(color), ["5a93f7", "5a93f7", "cfd6de", "cfd6de"])
        XCTAssertTrue(track.bars.allSatisfy { ($0.layer?.animationKeys() ?? []).isEmpty })
    }
    func testLogUsesContentHeightAndActualThirteenPointAttributedOutput() throws {
        let page = SSHConnectionPage(); let window = mount(page); defer { window.close() }
        for line in ["Resolving loopback", "TCP connection", "SSH handshake"] { page.append(line, error: false) }
        page.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.logCard.frame.width, 430)
        XCTAssertEqual(page.logCard.frame.height, 110)
        XCTAssertEqual(page.logCard.layer?.cornerRadius, 10); XCTAssertEqual(color(page.logCard), "f4f6f8")
        let rect = page.logLabel.alignmentRect(forFrame: page.logLabel.frame)
        XCTAssertEqual(rect, NSRect(x: 18, y: 16, width: 394, height: 78))
        let text = page.logLabel.attributedStringValue
        let font = try XCTUnwrap(text.attribute(.font, at: text.length - 1, effectiveRange: nil) as? NSFont)
        let paragraph = try XCTUnwrap(text.attribute(.paragraphStyle, at: text.length - 1, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(font.pointSize, 13); XCTAssertFalse(font.fontDescriptor.symbolicTraits.contains(.monoSpace))
        XCTAssertEqual(paragraph.minimumLineHeight, 26); XCTAssertEqual(paragraph.maximumLineHeight, 26)
        XCTAssertEqual(page.header.frame.minY, 40); XCTAssertEqual(page.progress.frame.minY, 92)
        XCTAssertEqual(page.logCard.frame.minY - page.progress.frame.maxY, 30)
    }
    func testHideShowCollapsesSpaceImmediatelyAndRetainsNewOutput() {
        let tab = SSHTab(hostId: nil, quickTarget: "127.0.0.1:22", window: nil, title: "fixture")
        let window = mount(tab.view); defer { window.close() }
        let page = descendants(tab.view).compactMap { $0 as? SSHConnectionPage }.first!
        tab.conn(tab.conn, stage: 2, line: "real callback-shaped line", mark: " ")
        page.layoutSubtreeIfNeeded(); let before = page.actions.frame.minY
        let button = descendants(tab.view).compactMap { $0 as? HBtn }.first { $0.accessibilityIdentifier() == "conn-hidelog" }!
        button.performClick(nil); page.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.logCard.isHidden); XCTAssertEqual(button.titleText, "Show logs")
        XCTAssertEqual(page.actions.frame.minY, 132); XCTAssertLessThan(page.actions.frame.minY, before)
        tab.conn(tab.conn, stage: 3, line: "authentication", mark: " ")
        button.performClick(nil); page.layoutSubtreeIfNeeded()
        XCTAssertFalse(page.logCard.isHidden); XCTAssertEqual(button.titleText, "Hide logs")
        XCTAssertTrue(page.logLabel.stringValue.contains("authentication"))
        XCTAssertEqual(page.progress.current, 3)
        XCTAssertTrue((page.logCard.layer?.animationKeys() ?? []).isEmpty)
    }
    func testLongWrappedLogsAndActionsRemainScrollableInShortLegacyWindow() {
        let page = SSHConnectionPage(); page.scrollerStyle = .legacy
        let window = mount(page, width: 360, height: 200); defer { window.close() }
        for _ in 0..<12 { page.append(String(repeating: "long endpoint ", count: 8), error: false) }
        page.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(page.logCard.frame.width, page.contentSize.width - 36)
        XCTAssertGreaterThan(page.logCard.frame.height, 12 * 26 + 32)
        XCTAssertEqual(page.content.frame.width, page.contentSize.width)
        XCTAssertGreaterThan(page.content.frame.height, page.contentSize.height)
        page.content.scrollToVisible(page.actions.frame)
        XCTAssertGreaterThan(page.contentView.bounds.minY, 0)
        XCTAssertTrue(page.contentView.bounds.contains(page.actions.frame))
        page.setLogsHidden(true); page.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.actions.frame.minY, 132)
        XCTAssertEqual(page.content.frame.height, 200)
    }
    func testHeaderUsesEffectivePrototypeTypeAndTheInheritedContentSurface() throws {
        let tab = SSHTab(hostId: nil, quickTarget: "127.0.0.1:2222", window: nil, title: "Long fixture host")
        let window = mount(tab.view); defer { window.close() }
        let page = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? SSHConnectionPage }.first)
        let labels = descendants(page.header).compactMap { $0 as? NSTextField }
        let name = try XCTUnwrap(labels.first { $0.accessibilityIdentifier() == "conn-stage-name" })
        let address = try XCTUnwrap(labels.first { $0.accessibilityIdentifier() == "conn-stage-address" })
        XCTAssertEqual(name.font?.pointSize, 14)
        XCTAssertEqual(address.font?.pointSize, 12)
        XCTAssertTrue(address.stringValue.contains("127.0.0.1"))
        XCTAssertEqual(color(page.content), "edf1f4")
        XCTAssertEqual(page.header.frame.width, 430)
        XCTAssertEqual(name.frame.minX, 48) // NSTextField optical margin adds 2pt to the visible 50pt start.
        XCTAssertEqual(name.frame.minY, 18) // Unflipped header: 38 - 3 - 17.
    }
    func testFailureDetailsAndRecoveryControlsRemainInScrollableDocument() throws {
        let tab = SSHTab(hostId: nil, quickTarget: nil, window: nil, title: "fixture")
        let window = mount(tab.view, height: 200); defer { window.close() }
        let page = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? SSHConnectionPage }.first)
        tab.conn(tab.conn, stage: 2, line: "handshake", mark: " ")
        tab.conn(tab.conn, stage: -1, line: "failure", mark: "e")
        tab.connFailed(tab.conn, code: 0, title: "fixture failure", details: String(repeating: "diagnostic line\n", count: 15))
        page.layoutSubtreeIfNeeded()
        let card = try XCTUnwrap(page.errorCard); let collapsed = card.frame.height
        XCTAssertGreaterThan(collapsed, 60)
        XCTAssertEqual(card.frame.width, page.logCard.frame.width)
        let expand = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "conn-error-exp" })
        expand.performClick(nil); page.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(card.frame.height, collapsed)
        XCTAssertGreaterThan(page.content.frame.height, page.contentSize.height)
        let retry = try XCTUnwrap(descendants(tab.view).first { $0.accessibilityIdentifier() == "conn-retry" })
        page.content.scrollToVisible(retry.convert(retry.bounds, to: page.content))
        XCTAssertTrue(page.contentView.bounds.contains(retry.convert(retry.bounds, to: page.content)))
        XCTAssertTrue(page.progress.failed)
        window.setContentSize(NSSize(width: 360, height: 200))
        window.contentView!.layoutSubtreeIfNeeded()
        XCTAssertEqual(card.frame.width, page.logCard.frame.width)
        XCTAssertLessThanOrEqual(card.frame.width, page.contentSize.width - 36)
        for id in ["conn-close", "conn-edit-host", "conn-retry"] {
            let button = try XCTUnwrap(descendants(tab.view).first { $0.accessibilityIdentifier() == id } as? HBtn)
            XCTAssertEqual(button.frame.height, 32)
            XCTAssertGreaterThanOrEqual(button.frame.width, 68)
            XCTAssertTrue(button.usesMeasuredContent)
        }
    }
}
