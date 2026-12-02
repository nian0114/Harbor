import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TerminalChromeThemeTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func check(_ actual: CGColor?, _ expected: Theme.RGBA, file: StaticString = #filePath, line: UInt = #line) throws {
        let color = try XCTUnwrap(actual.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB), file: file, line: line)
        XCTAssertEqual(color.redComponent, expected.r, accuracy: 1.0/255, file: file, line: line)
        XCTAssertEqual(color.greenComponent, expected.g, accuracy: 1.0/255, file: file, line: line)
        XCTAssertEqual(color.blueComponent, expected.b, accuracy: 1.0/255, file: file, line: line)
        XCTAssertEqual(color.alphaComponent, expected.a, accuracy: 0.001, file: file, line: line)
    }
    func testEnabledTerminalButtonUsesOpaqueCssMixturesAcrossAllThemes() throws {
        let expected: [String: (UInt32, UInt32)] = [
            "harbor": (0x223a3b, 0x3d6e67), "nord": (0x414a4c, 0x67776f),
            "catppuccin": (0x343e40, 0x61786f), "gruvbox": (0x3d3f32, 0x6b6d4c),
            "everforest": (0x3b453f, 0x657662), "solarized": (0x153d2d, 0x3f6c3a),
            "paper-warm": (0xe4e4bf, 0xaab472), "light": (0xd0e3de, 0x8ab6ab),
            "ubuntu": (0x3b2c2e, 0x665f4f),
        ]
        let button = TBtn("Monitor", icon: "eye"); button.mode = .on
        for id in TermTheme.all.map(\.id) + ["ubuntu"] {
            button.applyTheme(TermTheme.for(id))
            let colors = try XCTUnwrap(expected[id])
            try check(button.layer?.backgroundColor, Theme.RGBA(colors.0))
            try check(button.layer?.borderColor, Theme.RGBA(colors.1))
        }
        let theme = TermTheme.for("harbor")
        button.applyTheme(theme); button.mode = .share
        try check(button.layer?.backgroundColor, theme.ansi[4].withAlpha(0.14))
        button.mode = .fullscreenExit
        try check(button.layer?.backgroundColor, Theme.RGBA(0xe5484d, 0.18))
        button.mode = .on; button.seamless = true
        XCTAssertEqual(button.layer?.backgroundColor?.alpha, 0)
    }
    func testEndedStatusKeepsExitCodeAndResolvesYellowAfterEachThemeChange() throws {
        let terminal = TerminalView(), leaf = TermTab(title: "fixture", view: NSView())
        leaf.term = terminal
        let ws = Workspace(seed: leaf)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = ws.view; defer { window.close() }
        leaf.showExit(code: 7)
        let state = try XCTUnwrap(descendants(ws.view).first { $0.accessibilityIdentifier() == "terminal-status-state" } as? NSTextField)
        let status = try XCTUnwrap(state.superview?.superview)
        let summary = try XCTUnwrap(descendants(ws.view).first { $0.accessibilityIdentifier() == "terminal-status-watch" } as? NSTextField)
        for id in TermTheme.all.map(\.id) + ["ubuntu"] {
            let theme = TermTheme.for(id); ws.applyChrome(theme); ws.layoutNow()
            XCTAssertEqual(status.frame.height, 27, accuracy: 0.5)
            XCTAssertEqual(state.stringValue, L("● 会话已结束"))
            XCTAssertEqual(state.textColor, theme.ansi[3].color)
            XCTAssertTrue(summary.stringValue.contains("7"))
            XCTAssertTrue(leaf.wsDead)
        }
    }
    func testRetainedPaneHeadersStayTransparentOnThemeChanges() throws {
        let first = TermTab(title: "one", view: NSView()), second = TermTab(title: "two", view: NSView())
        let ws = Workspace(seed: first); ws.addPane(second)
        let heads = descendants(ws.view).filter { String(describing: type(of: $0)) == "WorkspacePaneHeader" }
        XCTAssertEqual(heads.count, 2)
        for id in TermTheme.all.map(\.id) + ["ubuntu"] {
            ws.applyChrome(TermTheme.for(id))
            XCTAssertTrue(heads.allSatisfy { $0.layer?.backgroundColor?.alpha == 0 })
            XCTAssertEqual(ws.paneCount, 2)
        }
    }
}
