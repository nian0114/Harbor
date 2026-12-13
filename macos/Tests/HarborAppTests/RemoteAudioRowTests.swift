import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class RemoteAudioRowTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func view<T: NSView>(_ id: String, in editor: RemoteSettingsEditor, as type: T.Type) throws -> T {
        try XCTUnwrap(all(editor).first { $0.accessibilityIdentifier() == id } as? T)
    }
    private func language(_ code: String) throws {
        let root = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        Lang.apply(code, bundle: try XCTUnwrap(Bundle(url: root.appendingPathComponent("Harbor.app"))))
    }
    private func settle(_ editor: RemoteSettingsEditor, width: CGFloat) {
        for _ in 0..<5 {
            editor.frame.size = NSSize(width: width, height: editor.requiredHeight)
            editor.layoutSubtreeIfNeeded()
        }
    }
    func testRDPShowsTheRealLocalizedAudioDescriptionAndPublicFonts() throws {
        let saved = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        defer { Lang.apply(saved.0.rawValue, preferredLanguages: [saved.1], enTable: saved.2) }
        for code in ["zh_CN", "en"] {
            try language(code)
            let editor = RemoteSettingsEditor(session: true)
            let title = try view("rd-audio-title", in: editor, as: NSTextField.self)
            let detail = try view("rd-audio-detail", in: editor, as: NSTextField.self)
            XCTAssertEqual(title.stringValue, L("声音转发"))
            XCTAssertEqual(detail.stringValue, L("开启后将远端桌面音频实时转发到本机播放"))
            XCTAssertEqual(title.font?.pointSize, 13); XCTAssertEqual(detail.font?.pointSize, 11.5)
            if code == "en" { XCTAssertEqual(detail.stringValue, "Play remote desktop audio locally in real time when enabled") }
            for label in [title, detail] {
                let runs = CTLineGetGlyphRuns(CTLineCreateWithAttributedString(label.attributedStringValue)) as! [CTRun]
                for run in runs {
                    let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
                    let name = CTFontCopyPostScriptName(font) as String
                    XCTAssertFalse(name.contains("PingFangUIText"))
                    if code == "zh_CN" { XCTAssertEqual(name, label === title ? "PingFangSC-Semibold" : "PingFangSC-Regular") }
                }
            }
            var heights: [CGFloat] = []
            for width: CGFloat in [474, 274, 234] {
                settle(editor, width: width)
                let row = try view("rd-audio-row", in: editor, as: NSView.self)
                let a = title.alignmentRect(forFrame: title.frame), b = detail.alignmentRect(forFrame: detail.frame)
                XCTAssertEqual(b.minY-a.maxY, 2, accuracy: 0.01)
                XCTAssertEqual(a.minX, 0); XCTAssertEqual(b.minX, 0)
                XCTAssertEqual(a.width, width-48, accuracy: 0.01)
                XCTAssertEqual(b.maxY, row.bounds.height, accuracy: 0.01)
                heights.append(row.bounds.height)
            }
            if code == "zh_CN" { XCTAssertEqual(heights, [36, 36, 52], "Actual Chrome audio-row heights at the three reference widths") }
        }
    }
    func testSwitchCentersOnBothLinesAndVNCKeepsTheRequestedAudioPreference() throws {
        let editor = RemoteSettingsEditor(session: true)
        let toggle = try view("rd-audio-switch", in: editor, as: VSwitch.self)
        let row = try view("rd-audio-row", in: editor, as: NSView.self)
        var changes: [Bool] = []; editor.onChange = { if let value = $0 { changes.append(value.audio) } }
        for requested in [false, true] {
            var settings = RemoteDesktopSettings(); settings.audio = requested
            editor.fill(settings, vnc: false)
            for width: CGFloat in [474, 234, 474] {
                settle(editor, width: width)
                XCTAssertEqual(toggle.frame.midY, row.bounds.midY, accuracy: 0.01)
                XCTAssertEqual(toggle.frame.maxX, row.bounds.maxX, accuracy: 0.01)
                let title = try view("rd-audio-title", in: editor, as: NSTextField.self)
                XCTAssertEqual(toggle.frame.minX-title.alignmentRect(forFrame: title.frame).maxX, 10, accuracy: 0.01)
            }
            editor.setVNC(true); settle(editor, width: 234)
            XCTAssertTrue(row.isHidden)
            XCTAssertFalse(toggle.isEnabled); XCTAssertFalse(toggle.isOn)
            XCTAssertEqual(editor.value?.audio, requested)
            XCTAssertEqual(try view("rd-audio-title", in: editor, as: NSTextField.self).stringValue, L("VNC 不支持音频转发"))
            XCTAssertEqual(try view("rd-audio-detail", in: editor, as: NSTextField.self).stringValue, L("标准 VNC 没有通用音频通道"))
            XCTAssertFalse(toggle.accessibilityPerformPress())
            editor.setVNC(false); settle(editor, width: 234)
            XCTAssertFalse(row.isHidden)
            XCTAssertTrue(toggle.isEnabled); XCTAssertEqual(toggle.isOn, requested)
            XCTAssertTrue(toggle.accessibilityPerformPress())
            XCTAssertEqual(editor.value?.audio, !requested)
            XCTAssertEqual(changes.last, !requested)
        }
        XCTAssertEqual(changes.count, 2, "Layout, fill and protocol changes must not submit audio updates")
    }
    func testAudioRowReflowKeepsTheActiveDimensionEditorAndUpdatesItsParentHeight() throws {
        let saved = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        defer { Lang.apply(saved.0.rawValue, preferredLanguages: [saved.1], enTable: saved.2) }
        try language("en")
        let editor = RemoteSettingsEditor(session: true)
        var settings = RemoteDesktopSettings(); settings.resolution = "custom"
        editor.fill(settings, vnc: false)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 474, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView?.addSubview(editor); defer { window.close() }
        settle(editor, width: 474)
        XCTAssertTrue(window.makeFirstResponder(editor.widthField))
        let field = try XCTUnwrap(editor.widthField.currentEditor() as? NSTextView)
        field.setSelectedRange(NSRange(location: 1, length: 2))
        let wide = editor.requiredHeight; var resizes = 0
        editor.onResize = { resizes += 1; editor.frame.size.height = editor.requiredHeight }
        for width: CGFloat in [234, 474] {
            settle(editor, width: width)
            XCTAssertTrue(window.firstResponder === field); XCTAssertEqual(field.selectedRange(), NSRange(location: 1, length: 2))
            XCTAssertEqual(editor.value, settings)
            let row = try view("rd-audio-row", in: editor, as: NSView.self)
            let last = try view("rd-clip-none", in: editor, as: NSView.self)
            XCTAssertLessThan(row.frame.maxY, last.frame.maxY)
            let video = try XCTUnwrap(editor.videoMode.superview)
            XCTAssertFalse(video.isHidden)
            XCTAssertGreaterThan(video.frame.minY, editor.depth.superview!.frame.maxY)
            XCTAssertEqual(video.frame.maxY, editor.requiredHeight, accuracy: 0.01)
        }
        XCTAssertGreaterThanOrEqual(resizes, 2)
        XCTAssertEqual(editor.requiredHeight, wide, accuracy: 0.01)
    }
}
