import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class ModalTitleTypographyTests: XCTestCase {
    override func setUp() { _ = NSApplication.shared }
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func title(in view: NSView) throws -> NSTextField {
        try XCTUnwrap(all(view).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "modal-title" })
    }
    private func check(_ label: NSTextField, cjk: Bool, latin: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let text = CTLineCreateWithAttributedString(label.attributedStringValue)
        let names = (CTLineGetGlyphRuns(text) as! [CTRun]).map { run -> String in
            let attrs = CTRunGetAttributes(run) as NSDictionary
            return CTFontCopyPostScriptName(attrs[kCTFontAttributeName] as! CTFont) as String
        }
        XCTAssertEqual(label.font?.pointSize, 15.5, file: file, line: line)
        XCTAssertEqual(label.intrinsicContentSize.height, cjk ? 21 : 18, accuracy: 0.01, file: file, line: line)
        if cjk { XCTAssertTrue(names.contains("PingFangSC-Semibold"), names.description, file: file, line: line) }
        if latin { XCTAssertTrue(names.contains(".SFNS-Bold"), names.description, file: file, line: line) }
        XCTAssertFalse(names.contains { $0.contains("PingFangUIText") }, names.description, file: file, line: line)
        XCTAssertEqual(label.lineBreakMode, .byTruncatingTail, file: file, line: line)
    }
    func testGenericAndIndependentHostTitlesUsePublicFallbackAndNaturalSingleLines() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        Lang.apply("zh_CN"); defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        for (text, cjk, latin) in [(L("新建主机"), true, false), (L("共享 Console"), true, true), ("Modal title", false, true)] {
            let modal = HModal(title: text), host = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 640), title: text)
            for container in [modal as NSView, host] {
                let label = try title(in: container); check(label, cjk: cjk, latin: latin)
                XCTAssertEqual(label.stringValue, text); XCTAssertEqual(label.accessibilityValue() as? String, text)
            }
        }
    }
    func testTitleRasterKeepsThePublicFontBaselineForEveryRun() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table, skin = Theme.appThemeID, mode = Theme.mode
        Lang.apply("zh_CN"); Theme.appThemeID = "harbor-light"; Theme.mode = .light
        defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table); Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply() }
        // Native raster goldens for the dae4358 title size: CJK21pt, Latin18pt.
        let fixtures = [(L("新建主机"), 21, NSRect(x: 3, y: 3, width: 60, height: 15)),
                        (L("共享 Console"), 21, NSRect(x: 3, y: 3, width: 94, height: 15)),
                        ("Modal title", 18, NSRect(x: 3, y: 3, width: 78, height: 12))]
        for (text, height, expected) in fixtures {
            let modal = HModal(title: text), label = try title(in: modal)
            label.removeFromSuperview()
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 140, height: height))
            root.wantsLayer = true; root.layer?.backgroundColor = Theme.card.color.cgColor
            root.addSubview(label); label.frame = root.bounds
            let capture = try XCTUnwrap(UICaptureBitmap(width: 140, height: height)); capture.paint(root, in: root.bounds)
            let image = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(capture.png)))
            var minX = 140, minY = height, maxX = -1, maxY = -1
            for y in 0..<height { for x in 0..<140 {
                let c = try XCTUnwrap(image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                // Keep the baseline golden stable across macOS font rasterizers:
                // macOS 26 leaves the last antialias row slightly lighter.
                if (c.redComponent+c.greenComponent+c.blueComponent)/3 < 160/255 {
                    minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
                }
            } }
            XCTAssertEqual(NSRect(x: minX, y: minY, width: maxX-minX+1, height: maxY-minY+1), expected)
        }
    }
    func testPresentedLongTitleRetainsItsFaceDraftSelectionAndCloseActionWhileResizingAndChangingSkins() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        let skin = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        Lang.apply("zh_CN"); ViewEntrance.devReduceMotion = true
        defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table); Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let full = String(repeating: L("共享 Console"), count: 10), modal = HModal(title: full), field = NSTextField(string: "title-draft@example.invalid")
        modal.addBody(formField(field)); var replies: [Bool] = []
        modal.addFootBtn("Cancel", accept: false); modal.addFootBtn("Save", accept: true)
        modal.present(kind: "title-typography-fixture", in: parent) { replies.append($0) }
        defer { modal.dismiss(false); parent.close() }
        let label = try title(in: modal), sheet = try XCTUnwrap(modal.window as? ModalWindow)
        let close = try XCTUnwrap(all(modal).compactMap { $0 as? ModalCloseButton }.first), target = close.target, action = close.action
        XCTAssertTrue(sheet.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView); editor.setSelectedRange(NSRange(location: 2, length: 4))
        for theme in ["harbor-light", "midnight-slate"] {
            Theme.appThemeID = theme; Theme.mode = AppTheme.for(theme).isDark ? .dark : .light; Theme.reapply()
            for width: CGFloat in [1400, 640, 1400] {
                parent.setContentSize(NSSize(width: width, height: 900)); sheet.refit()
                for _ in 0..<5 { modal.layoutSubtreeIfNeeded() }
                check(label, cjk: true, latin: true)
                XCTAssertEqual(label.stringValue, full); XCTAssertEqual(label.accessibilityValue() as? String, full)
                XCTAssertEqual(sheet.frame.width, 540, accuracy: 0.01); XCTAssertEqual(modal.headRow.bounds.height, 26, accuracy: 0.01)
                XCTAssertLessThanOrEqual(modal.convert(label.bounds, from: label).maxX, modal.convert(close.bounds, from: close).minX-8)
                XCTAssertTrue(close.target === target); XCTAssertEqual(close.action, action)
                XCTAssertTrue(sheet.firstResponder === editor); XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 4))
                XCTAssertEqual(field.stringValue, "title-draft@example.invalid")
            }
        }
        close.performClick(nil); XCTAssertEqual(replies, [false])
    }
}
