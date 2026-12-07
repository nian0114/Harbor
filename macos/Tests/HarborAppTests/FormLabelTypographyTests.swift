import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class FormLabelTypographyTests: XCTestCase {
    private func all(_ v: NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
    private func check(_ label: NSTextField, cjk: Bool, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(label.font?.pointSize, 12, file: file, line: line)
        XCTAssertEqual(label.intrinsicContentSize.height, cjk ? 17 : 15, accuracy: 0.01, file: file, line: line)
        let runs = CTLineGetGlyphRuns(CTLineCreateWithAttributedString(label.attributedStringValue)) as! [CTRun]
        for run in runs {
            let attrs = CTRunGetAttributes(run) as NSDictionary, font = attrs[kCTFontAttributeName] as! CTFont
            let name = CTFontCopyPostScriptName(font) as String
            XCTAssertFalse(name.contains("PingFangUIText"), file: file, line: line)
            if name.contains("PingFang") { XCTAssertEqual(name, "PingFangSC-Semibold", file: file, line: line) }
            else {
                let variations = CTFontCopyVariation(font) as? [NSNumber: NSNumber]
                XCTAssertEqual(variations?[NSNumber(value: 0x77676874)]?.doubleValue ?? 0, 600, accuracy: 0.01, file: file, line: line)
            }
        }
    }
    func testBothFormBuildersUseTheCSSFallbackWeightLineAndFivePointLabelGap() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        Lang.apply("zh_CN")
        let translations = [L("地址"): "Address", L("绑定地址"): "Bind address", L("端口"): "Port"]
        for language in ["zh_CN", "en"] {
            Lang.apply(language, enTable: translations)
            let host = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 640))
            let modal = HModal(title: "Field fixture"), forward = ForwardForm(frame: .zero)
            forward.install(in: modal); modal.frame.size = NSSize(width: 520, height: 650)
            for _ in 0..<6 { modal.layoutSubtreeIfNeeded(); host.layoutSubtreeIfNeeded() }
            let h = try XCTUnwrap(all(host).compactMap { $0 as? NSTextField }.first { $0.stringValue == L("地址") && !$0.isEditable })
            let f = try XCTUnwrap(all(forward).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "fwdf-bind-label" })
            for label in [h, f] { check(label, cjk: language == "zh_CN") }
            let address = try XCTUnwrap(all(host).first { $0.accessibilityIdentifier() == "hf-address" }?.superview)
            let hr = h.alignmentRect(forFrame: h.frame)
            XCTAssertEqual(hr.minX, address.frame.minX, accuracy: 0.01)
            XCTAssertEqual(address.frame.minY-hr.maxY, 5, accuracy: 0.01)
            let input = try XCTUnwrap(all(forward).first { $0.accessibilityIdentifier() == "fwdf-bind" }?.superview)
            let parent = try XCTUnwrap(f.superview)
            let fr = f.alignmentRect(forFrame: f.frame)
            XCTAssertEqual(fr.minX, input.frame.minX, accuracy: 0.01)
            XCTAssertEqual(fr.width, parent.bounds.width, accuracy: 0.01)
            XCTAssertEqual(input.frame.minY-fr.maxY, 5, accuracy: 0.01)
        }
    }

    func testActualCaptionRasterUsesTheNormalBrowserBaseline() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table, skin = Theme.appThemeID, mode = Theme.mode
        Lang.apply("zh_CN")
        let translations = [L("绑定地址"): "Bind address", L("类型"): "Type", L("端口"): "Port",
            L("目标地址"): "Destination address", L("目标端口"): "Destination port",
            L("经由 SSH 主机"): "Via SSH host", L("取消"): "Cancel", L("保存"): "Save", L("保存并启动"): "Save and start"]
        Theme.appThemeID = "harbor-light"; Theme.mode = .light; Theme.reapply()
        defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table); Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply() }
        for (language, id, height, expected) in [
            ("zh_CN", "fwdf-bind-label", 17, NSRect(x: 1, y: 3, width: 46, height: 11)),
            ("zh_CN", "fwdf-via-label", 17, NSRect(x: 1, y: 3, width: 78, height: 11)),
            ("en", "fwdf-bind-label", 15, NSRect(x: 1, y: 3, width: 75, height: 9))] {
            Lang.apply(language, enTable: translations)
            let form = ForwardForm(frame: .zero)
            let modal = HModal(title: "Caption raster fixture")
            form.install(in: modal); modal.frame.size = NSSize(width: 520, height: 650)
            for _ in 0..<6 { modal.layoutSubtreeIfNeeded() }
            let label = try XCTUnwrap(all(form).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == id })
            let originalWidth = label.frame.width
            label.removeFromSuperview()
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 80)); root.wantsLayer = true; root.layer?.hbBg = "card"
            root.addSubview(label)
            label.translatesAutoresizingMaskIntoConstraints = true
            label.frame = NSRect(x: -2, y: 80-CGFloat(height), width: originalWidth, height: CGFloat(height))
            let bitmap = try XCTUnwrap(UICaptureBitmap(width: 600, height: 80)); bitmap.paint(root, in: root.bounds)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(bitmap.png)))
            var distances: [(Int, Int, CGFloat)] = []
            for y in 0..<Int(height) { for x in 0..<200 {
                let c = try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                distances.append((x, y, 3-c.redComponent-c.greenComponent-c.blueComponent))
            } }
            let threshold = distances.map { $0.2 }.max()! / 2
            let ink = distances.filter { $0.2 > threshold }
            let minX = ink.map { $0.0 }.min()!, minY = ink.map { $0.1 }.min()!, maxX = ink.map { $0.0 }.max()!, maxY = ink.map { $0.1 }.max()!
            XCTAssertEqual(NSRect(x: minX, y: minY, width: maxX-minX+1, height: maxY-minY+1), expected)
        }
    }

    func testHostLabelReflowRetainsDraftFocusSelectionAndRealSaveTarget() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        Lang.apply("zh_CN"); defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        let window = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let form = HostForm(frame: window.contentView!.bounds); window.contentView = form
        form.initialField.stringValue = "label-draft"; XCTAssertTrue(window.makeFirstResponder(form.initialField))
        let editor = try XCTUnwrap(form.initialField.currentEditor() as? NSTextView); editor.setSelectedRange(NSRange(location: 2, length: 4))
        let save = try XCTUnwrap(all(form).first { $0.accessibilityIdentifier() == "hf-save" } as? HBtn), target = save.target, action = save.action
        for width: CGFloat in [520, 320, 520] {
            window.setContentSize(NSSize(width: width, height: 640)); form.layoutSubtreeIfNeeded()
            let label = try XCTUnwrap(all(form).compactMap { $0 as? NSTextField }.first { $0.stringValue == L("地址") && !$0.isEditable })
            check(label, cjk: true)
            XCTAssertEqual(form.initialField.stringValue, "label-draft")
            XCTAssertTrue(window.firstResponder === editor); XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 4))
            XCTAssertTrue(save.target === target); XCTAssertEqual(save.action, action)
        }
    }

    func testSharedCaptionKeepsItsFallbackAfterTextChangesAndWidthDependentWrapping() {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        Lang.apply("zh_CN"); defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        let label = makeFormLabel("Bind address")
        check(label, cjk: false)
        label.preferredMaxLayoutWidth = 200
        label.stringValue = L("经由 SSH 主机")
        check(label, cjk: true)
        label.preferredMaxLayoutWidth = 60
        XCTAssertGreaterThan(label.intrinsicContentSize.height, 17)
        label.preferredMaxLayoutWidth = 200
        XCTAssertEqual(label.intrinsicContentSize.height, 17, accuracy: 0.01)
        XCTAssertEqual(label.accessibilityValue() as? String, L("经由 SSH 主机"))
        label.stringValue = "Address"
        check(label, cjk: false)
    }

    func testRemoteSettingsManualLabelsKeepNaturalLineBoxesAndFivePointInputGaps() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        Lang.apply("zh_CN")
        let translations = [L("默认分辨率"): "Default resolution", L("显示分辨率"): "Display resolution", L("颜色质量"): "Color quality"]
        defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        for language in ["zh_CN", "en"] { for session in [false, true] {
            Lang.apply(language, enTable: translations)
            let editor = RemoteSettingsEditor(session: session)
            editor.frame = NSRect(x: 0, y: 0, width: 474, height: 400); editor.layoutSubtreeIfNeeded()
            for (text, id) in [(session ? L("显示分辨率") : L("默认分辨率"), "rd-resolution"), (L("颜色质量"), "rd-color")] {
                let label = try XCTUnwrap(all(editor).compactMap { $0 as? FormFieldLabel }.first { $0.stringValue == text })
                let box = try XCTUnwrap(all(editor).first { $0.accessibilityIdentifier() == id }?.superview)
                check(label, cjk: language == "zh_CN")
                let r = label.alignmentRect(forFrame: label.frame)
                XCTAssertEqual(r.minX, box.frame.minX, accuracy: 0.01)
                XCTAssertEqual(box.frame.minY-r.maxY, 5, accuracy: 0.01)
                XCTAssertEqual(r.height, language == "zh_CN" ? 17 : 15, accuracy: 0.01)
            }
        } }
    }
}
