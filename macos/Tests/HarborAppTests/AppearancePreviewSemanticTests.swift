import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class AppearancePreviewSemanticTests: XCTestCase {
    private var saved: OpaquePointer?
    override func setUpWithError() throws {
        XCTAssertEqual(hb_vault_settings(Vault.shared.vault, &saved), HB_OK)
        XCTAssertTrue(TerminalPreferences.reset(in: Vault.shared.vault))
    }
    override func tearDown() {
        if let saved { _ = hb_vault_put(Vault.shared.vault, saved); hb_obj_free(saved) }
    }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func settleGrid() {
        let resized = expectation(description:"Preview receives settled terminal geometry")
        DispatchQueue.main.async { resized.fulfill() }
        wait(for:[resized],timeout:2)
    }
    private func fixture() throws -> (NSWindow, AppearancePanel, TerminalView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let page = AppearancePanel(); window.contentView = page
        for _ in 0..<5 { page.layoutSubtreeIfNeeded() }
        settleGrid()
        let term = try XCTUnwrap(descendants(page).compactMap { $0 as? TerminalView }.first)
        return (window, page, term)
    }
    private func checkSample(_ term: TerminalView, theme: TermTheme, file: StaticString = #filePath, line: UInt = #line) throws {
        let runs = (0..<term.rows()).flatMap { term.renderedRow($0)?.runs ?? [] }
        for (text, color) in [("Welcome", theme.dim), ("Applying edits", theme.dim),
                              ("ai-task", theme.ansi[15]), ("Task completed", theme.cursor),
                              ("Unicode:", theme.fg)] {
            let run = try XCTUnwrap(runs.first { $0.text.string.contains(text) }, file: file, line: line)
            XCTAssertEqual(run.color, color, theme.id+" "+text, file: file, line: line)
        }
        let prompts = runs.filter { $0.text.string.contains("nian@10.88.2.11:~$") }
        XCTAssertEqual(prompts.count, 2, file: file, line: line)
        XCTAssertTrue(prompts.allSatisfy { $0.color == theme.cursor }, file: file, line: line)
        let vt = try XCTUnwrap(term.extVt, file: file, line: line)
        var first = hb_cell()
        XCTAssertTrue(hb_vt_get_cell(vt, 0, 0, &first), file: file, line: line)
        XCTAssertEqual(first.attrs & UInt16(HB_ATTR_DIM), 0, "Semantic dim must not double-apply ANSI faint", file: file, line: line)
        XCTAssertFalse(term.extWritable, file: file, line: line)
        XCTAssertNil(term.session, file: file, line: line)
        let transcript = term.accessibilityValue() as? String ?? ""
        for sample in ["GNU/Linux 7.0.0 x86_64", "projects/  deploy/  src/server.c  docker-compose.yml",
                       "128 tests passed", "tests green. (6.1s)", "中文 / 日本語 / 한국어 / e\u{301} 🙂"] {
            XCTAssertTrue(transcript.contains(sample), sample, file: file, line: line)
        }
    }
    func testRetainedPreviewRefreshesSemanticColorsOnEveryThemeClickWithoutResizing() throws {
        let (window, page, term) = try fixture(); defer { window.close() }
        let grid = term.cellSizePx(), size = term.bounds.size
        for button in descendants(page).compactMap({ $0 as? AppearanceThemeButton }) {
            button.performClick(nil)
            XCTAssertEqual(term.bounds.size, size)
            XCTAssertEqual(term.cellSizePx(), grid)
            XCTAssertEqual(Vault.shared.setting("theme"), button.theme.id)
            try checkSample(term, theme: button.theme)
        }
    }
    func testThemeNotificationAndFontResizeRegenerateTheCompatibilityPreview() throws {
        let (window, _, term) = try fixture(); defer { window.close() }
        // A theme broadcast may update the retained terminal without a button
        // action or a grid-size change, including the persisted legacy theme.
        term.theme = TermTheme.for("ubuntu")
        try checkSample(term, theme: term.theme)
        term.fontName = "Menlo"; term.fontSize = 14; term.lineHeight = 1.3
        settleGrid()
        try checkSample(term, theme: term.theme)
        var rows:Int32 = 0, cols:Int32 = 0
        hb_vt_size(try XCTUnwrap(term.extVt),&rows,&cols)
        XCTAssertEqual(Int(rows),term.rows()); XCTAssertEqual(Int(cols),term.cols())
    }
}
