import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostTitleAlignmentTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testIndependentHostTitleUsesTheSamePaddingEdgeAsTheSharedHeaderAcrossFontsAndResize() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        let skin = Theme.appThemeID, mode = Theme.mode
        Lang.apply("zh_CN")
        defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table); Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply() }
        for text in [L("新建主机"), L("共享 Console"), "Modal title"] {
            let window = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; defer { window.close() }
            let form = HostForm(frame: window.contentView!.bounds, title: text); window.contentView = form
            let title = try XCTUnwrap(all(form).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "modal-title" })
            let close = try XCTUnwrap(all(form).compactMap { $0 as? ModalCloseButton }.first), target = close.target, action = close.action
            form.initialField.stringValue = "alignment-draft"
            XCTAssertTrue(window.makeFirstResponder(form.initialField))
            let editor = try XCTUnwrap(form.initialField.currentEditor() as? NSTextView); editor.setSelectedRange(NSRange(location: 2, length: 4))
            var cancelled = 0; form.onCancel = { cancelled += 1 }
            for theme in ["harbor-light", "midnight-slate"] {
                Theme.appThemeID = theme; Theme.mode = AppTheme.for(theme).isDark ? .dark : .light; Theme.reapply()
                for width: CGFloat in [520, 320, 520] {
                    window.setContentSize(NSSize(width: width, height: 640)); for _ in 0..<6 { form.layoutSubtreeIfNeeded() }
                    let titleRect = form.convert(title.alignmentRect(forFrame: title.frame), from: title.superview)
                    let closeRect = form.convert(close.bounds, from: close)
                    XCTAssertEqual(titleRect.minX, 23, accuracy: 0.01)
                    XCTAssertEqual(closeRect.minX-titleRect.maxX, 8, accuracy: 0.01)
                    XCTAssertEqual(titleRect.midY, closeRect.midY, accuracy: 0.01)
                    XCTAssertEqual(titleRect.height, title.intrinsicContentSize.height, accuracy: 0.01)
                    XCTAssertEqual(width-closeRect.maxX, 23, accuracy: 0.01)
                    XCTAssertEqual(title.stringValue, text); XCTAssertTrue(close.target === target); XCTAssertEqual(close.action, action)
                    XCTAssertTrue(window.firstResponder === editor); XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 4))
                    XCTAssertEqual(form.initialField.stringValue, "alignment-draft")
                }
            }
            close.performClick(nil); XCTAssertEqual(cancelled, 1)
        }
    }
}
