import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ModalFooterMetricsTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    // Independent Chromium normal-line/padding measurements, without button overrides.
    func testNaturalMetricsAndReactiveSmallCaptionsMatchBrowserAcrossScripts() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        Lang.apply("zh_CN"); defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        let pairs = [("Cancel", "Save", 68.46875, 57.640625, 31.0, 57.359375, 47.359375, 24.0),
                     (L("取消"), L("保存"), 54, 54, 34, 44, 44, 27),
                     (L("取消")+" Cancel", L("保存")+" Save", 98.078125, 87.25, 34, 84.6875, 74.6875, 27)]
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false; defer { parent.close() }
        let modal = HModal(title: "Footer fixture"), field = NSTextField()
        field.heightAnchor.constraint(equalToConstant: 30).isActive = true; modal.addBody(field)
        let cancel = modal.addFootBtn("Cancel", accept: false), save = modal.addFootBtn("Save", accept: true)
        var replies: [Bool] = []
        modal.present(kind: "footer-metrics-test", in: parent) { replies.append($0) }
        defer { modal.dismiss(false) }
        field.stringValue = "footer-draft"; XCTAssertTrue(modal.window!.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView); editor.setSelectedRange(NSRange(location: 2, length: 4))
        for p in pairs {
            cancel.titleText = p.0; save.titleText = p.1
            for small in [false, true, false] {
                cancel.sm = small; save.sm = small
                for _ in 0..<6 { modal.layoutSubtreeIfNeeded() }
                let h = CGFloat(small ? p.7 : p.4)
                XCTAssertEqual(cancel.intrinsicContentSize.width, small ? p.5 : p.2, accuracy: 0.02)
                XCTAssertEqual(save.intrinsicContentSize.width, small ? p.6 : p.3, accuracy: 0.02)
                XCTAssertEqual(modal.foot.frame.height, h, accuracy: 0.01)
                XCTAssertEqual(cancel.frame.height, h, accuracy: 0.01)
                XCTAssertEqual(save.frame.height, h, accuracy: 0.01)
                XCTAssertEqual(save.frame.minX-cancel.frame.maxX, 9, accuracy: 0.01)
                XCTAssertEqual(modal.foot.frame.minY, 21, accuracy: 0.01)
                XCTAssertEqual(modal.bounds.width-modal.foot.frame.maxX, 23, accuracy: 0.01)
                XCTAssertEqual(modal.window?.firstResponder as? NSTextView, editor)
                XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 4))
                XCTAssertEqual(field.stringValue, "footer-draft")
            }
        }
        cancel.sm = true; save.sm = false
        for _ in 0..<6 { modal.layoutSubtreeIfNeeded() }
        XCTAssertEqual(cancel.frame.height, save.frame.height, accuracy: 0.01)
        let textWidth = save.intrinsicContentSize.width
        save.icon = "check"
        XCTAssertEqual(save.intrinsicContentSize.width, textWidth+22, accuracy: 0.02)
        save.iconSizeOverride = 20
        XCTAssertEqual(save.intrinsicContentSize.height, 36, accuracy: 0.01)
        XCTAssertEqual(modal.foot.fittingSize.height, 36, accuracy: 0.01)
        save.icon = nil; save.iconSizeOverride = nil
        XCTAssertEqual(save.keyEquivalent, "\r")
        save.isEnabled = false; XCTAssertEqual(save.alphaValue, 0.45)
        save.performClick(nil); XCTAssertTrue(replies.isEmpty)
        save.isEnabled = true; XCTAssertEqual(save.alphaValue, 1)
        save.performClick(nil); XCTAssertEqual(replies, [true])
    }

    func testIndependentHostAndForwardBuildersUseNaturalFooterSizesWithoutLosingActions() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        Lang.apply("zh_CN"); defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        let host = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 640))
        let save = try XCTUnwrap(all(host).first { $0.accessibilityIdentifier() == "hf-save" } as? HBtn)
        let cancel = try XCTUnwrap(all(host).first { $0.accessibilityIdentifier() == "hf-cancel" } as? HBtn)
        var cancelled = 0; host.onCancel = { cancelled += 1 }
        host.initialField.stringValue = "keep-draft"
        for width: CGFloat in [520, 320, 520] {
            host.setFrameSize(NSSize(width: width, height: 640)); host.layoutSubtreeIfNeeded()
            let sr = host.convert(save.bounds, from: save), cr = host.convert(cancel.bounds, from: cancel)
            XCTAssertEqual(sr.width, 54, accuracy: 0.02); XCTAssertEqual(cr.width, 54, accuracy: 0.02)
            XCTAssertEqual(sr.height, 34, accuracy: 0.01); XCTAssertEqual(sr.minY, 21, accuracy: 0.01)
            XCTAssertEqual(width-sr.maxX, 23, accuracy: 0.01); XCTAssertEqual(sr.minX-cr.maxX, 9, accuracy: 0.01)
            XCTAssertEqual(host.initialField.stringValue, "keep-draft")
        }
        XCTAssertTrue(save.target === host); XCTAssertEqual(save.keyEquivalent, "\r")
        cancel.performClick(nil); XCTAssertEqual(cancelled, 1)
        let modal = HModal(title: "Forward fixture"), form = ForwardForm(frame: .zero)
        form.install(in: modal); modal.frame.size = NSSize(width: 520, height: 650)
        for _ in 0..<6 { modal.layoutSubtreeIfNeeded() }
        let buttons = modal.foot.arrangedSubviews.compactMap { $0 as? HBtn }
        XCTAssertEqual(buttons.count, 3)
        for button in buttons {
            XCTAssertEqual(button.frame.width, button.paddedContentSize.width, accuracy: 0.5)
            XCTAssertEqual(button.frame.height, 34, accuracy: 0.01)
            XCTAssertTrue(button.target === form); XCTAssertNotNil(button.action)
        }
        let start = try XCTUnwrap(buttons.last)
        XCTAssertEqual(start.keyEquivalent, "\r"); XCTAssertEqual(start.keyEquivalentModifierMask, [])
    }
}
