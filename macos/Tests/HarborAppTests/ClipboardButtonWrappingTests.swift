import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ClipboardButtonWrappingTests: AppControllerTestCase {
    func testClipboardUsesTheActualHTMLButtonFontWithoutChangingOtherKinds() throws {
        let button = SSHFlowButton("Local → remote (A→B)", kind: .clipboard)
        XCTAssertEqual(button.contentFont.fontName, "Arial-BoldMT")
        XCTAssertEqual(button.contentFont.pointSize, 12.5)
        button.kind = .menu
        XCTAssertEqual(button.contentFont.fontName, "ArialMT")
        XCTAssertEqual(button.contentFont.pointSize, 13)
        button.kind = .primary
        XCTAssertEqual(button.contentFont, NSFont.systemFont(ofSize: 13, weight: .semibold))
    }
    func testEnglishAndChinesePolicyTextWrapInsideTheActualNarrowButtons() throws {
        let skin = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        let language = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        defer { Theme.appThemeID = skin; Theme.mode = mode; ViewEntrance.devReduceMotion = reduced; Theme.reapply(); Lang.apply(language.0.rawValue, preferredLanguages: [language.1], enTable: language.2) }
        Lang.apply("zh_CN")
        Theme.appThemeID = "harbor-light"; Theme.mode = .light; ViewEntrance.devReduceMotion = true; Theme.reapply()
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 90))
        root.wantsLayer = true; root.layer?.hbBg = "content"
        let button = SSHFlowButton("", kind: .clipboard); root.addSubview(button)
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = root; defer { window.close() }
        func pixels() throws -> NSBitmapImageRep {
            let bitmap = try XCTUnwrap(UICaptureBitmap(width: 300, height: 90))
            root.effectiveAppearance.performAsCurrentDrawingAppearance { bitmap.paint(root, in: root.bounds) }
            return try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(bitmap.png)))
        }
        func pixel(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> [Int] {
            var values = [Int](repeating: 0, count: 4); image.getPixel(&values, atX: x, y: y); return values
        }
        // Chrome's actual .clip-dir-btn, with the original CSS and localized
        // policy labels: these are the observed line counts, not a width formula.
        for (text, width, lines) in [
            ("Bidirectional (A↔B)", 233, 1), ("Bidirectional (A↔B)", 133, 1), ("Bidirectional (A↔B)", 113, 2),
            ("Local → remote (A→B)", 233, 1), ("Local → remote (A→B)", 133, 2), ("Local → remote (A→B)", 113, 2),
            ("Remote → local (B→A)", 133, 2), ("Remote → local (B→A)", 113, 2), ("Disabled", 113, 1),
            (L("双向转发 (A↔B)"), 113, 1), (L("本地 → 远端 (A→B)"), 133, 1), (L("本地 → 远端 (A→B)"), 113, 2),
            (L("远端 → 本地 (B→A)"), 113, 2), (L("不转发"), 113, 1)] {
            button.frame = NSRect(x: 30, y: 27, width: width, height: 36)
            button.text = ""; let background = try pixels()
            button.text = text; let rendered = try pixels()
            var outside = 0, upper = 0, lower = 0
            for y in 0..<90 { for x in 0..<300 {
                if pixel(background, x, y) == pixel(rendered, x, y) { continue }
                if x < 30 || x >= 30+width || y < 27 || y >= 63 { outside += 1 }
                if y >= 29 && y <= 37 { upper += 1 }
                if y >= 53 && y <= 60 { lower += 1 }
            } }
            XCTAssertEqual(outside, 0, "\(width)pt: \(text) must not paint over the adjacent policy")
            if lines == 2 {
                XCTAssertGreaterThan(upper, 0, "\(width)pt: \(text) needs its upper line")
                XCTAssertGreaterThan(lower, 0, "\(width)pt: \(text) needs its lower line")
            } else {
                XCTAssertEqual(upper, 0, "\(width)pt: \(text) stays on one centered line")
                XCTAssertEqual(lower, 0, "\(width)pt: \(text) stays on one centered line")
            }
            XCTAssertEqual(button.accessibilityLabel(), text)
            XCTAssertEqual(button.frame.height, 36)
        }
    }
}
