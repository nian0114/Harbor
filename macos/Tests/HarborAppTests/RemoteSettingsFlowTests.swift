import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class RemoteSettingsFlowTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func english() throws -> (Lang.Choice, String, [String: String]?) {
        let saved = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        let root = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        Lang.apply("en", bundle: try XCTUnwrap(Bundle(url: root.appendingPathComponent("Harbor.app"))))
        XCTAssertEqual(L("颜色质量"), "Color quality")
        return saved
    }
    private func caption(_ text: String, in editor: RemoteSettingsEditor) throws -> NSRect {
        let label = try XCTUnwrap(all(editor).compactMap { $0 as? FormFieldLabel }.first { $0.stringValue == text })
        return label.alignmentRect(forFrame: label.frame)
    }
    private func box(_ control: NSControl) throws -> NSRect { try XCTUnwrap(control.superview).frame }
    private func settle(_ editor: RemoteSettingsEditor, width: CGFloat) {
        editor.setFrameSize(NSSize(width: width, height: editor.requiredHeight))
        for _ in 0..<4 {
            editor.setFrameSize(NSSize(width: width, height: editor.requiredHeight))
            editor.layoutSubtreeIfNeeded()
        }
    }
    func testVNCProtocolSwitchHidesAudioAndLimitsPixelFormatsWithoutSubmittingDraft() throws {
        for sessionStyle in [false,true] {
            let editor = RemoteSettingsEditor(session: sessionStyle)
            var settings = RemoteDesktopSettings()
            settings.resolution = "custom"; settings.colorDepth = 24; settings.audio = true
            editor.fill(settings,vnc:false); settle(editor,width:474)
            let rdpHeight = editor.requiredHeight
            var changes = 0; editor.onChange = { _ in changes += 1 }
            editor.widthField.stringValue = "1760"
            editor.setVNC(true); settle(editor,width:474)
            XCTAssertTrue(try XCTUnwrap(editor.audio.superview).isHidden)
            if sessionStyle {
                XCTAssertTrue(try XCTUnwrap(all(editor).first { $0.accessibilityIdentifier() == "rd-audio-row" }).isHidden)
            }
            XCTAssertEqual(editor.depth.itemArray.compactMap { $0.representedObject as? Int },[32,16,8])
            XCTAssertEqual(editor.value?.colorDepth,32)
            XCTAssertEqual(editor.value?.audio,true)
            XCTAssertEqual(editor.widthField.stringValue,"1760")
            if sessionStyle { XCTAssertLessThan(editor.requiredHeight,rdpHeight) }
            editor.setVNC(false); settle(editor,width:474)
            XCTAssertEqual(editor.depth.itemArray.compactMap { $0.representedObject as? Int },[32,24,16,8])
            XCTAssertEqual(editor.value?.colorDepth,24)
            XCTAssertEqual(editor.value?.customWidth,1760)
            XCTAssertEqual(changes,0,"Protocol presentation must not submit or overwrite the draft")
        }
    }
    func testHostRowsFollowTheirActualBottomWithoutFixedStrides() throws {
        let saved = try english()
        defer { Lang.apply(saved.0.rawValue, preferredLanguages: [saved.1], enTable: saved.2) }
        for vnc in [false, true] { for custom in [false, true] {
            let editor = RemoteSettingsEditor()
            var settings = RemoteDesktopSettings(); settings.resolution = custom ? "custom" : "auto"
            editor.fill(settings, vnc: vnc)
            for width: CGFloat in [474, 234, 474] {
                settle(editor, width: width)
                let firstBottom = vnc ? try box(editor.resolution).maxY : max(try box(editor.resolution).maxY, try box(editor.audio).maxY)
                let nextCaption = try caption(custom ? L("自定义宽度 (px)") : L("剪贴板转发方向"), in: editor)
                XCTAssertEqual(nextCaption.minY, firstBottom+11, accuracy: 0.01)
                if custom {
                    let bottom = max(try box(editor.widthField).maxY, try box(editor.heightField).maxY)
                    XCTAssertEqual(try caption(L("剪贴板转发方向"), in: editor).minY, bottom+11, accuracy: 0.01)
                }
                let previous = max(try box(editor.clipboard).maxY, try box(editor.depth).maxY)
                if !vnc {
                    XCTAssertEqual(try caption(L("画面模式"), in: editor).minY, previous+11, accuracy:0.01)
                }
                XCTAssertEqual(editor.requiredHeight, vnc ? previous : try box(editor.videoMode).maxY, accuracy: 0.01)
                XCTAssertEqual(editor.value, settings)
            }
        } }
    }
    func testSessionFieldsReflowWithThirteenPointGapsAndKeepClipboardGridMargins() throws {
        let saved = try english()
        defer { Lang.apply(saved.0.rawValue, preferredLanguages: [saved.1], enTable: saved.2) }
        for custom in [false, true] {
            let editor = RemoteSettingsEditor(session: true)
            var settings = RemoteDesktopSettings(); settings.resolution = custom ? "custom" : "auto"
            editor.fill(settings, vnc: false)
            for width: CGFloat in [474, 234, 474] {
                settle(editor, width: width)
                var bottom = try box(editor.resolution).maxY
                if custom {
                    XCTAssertEqual(try caption(L("自定义宽度 (px)"), in: editor).minY - bottom, 13, accuracy: 0.01)
                    bottom = max(try box(editor.widthField).maxY, try box(editor.heightField).maxY)
                }
                let row = try XCTUnwrap(all(editor).first { $0.accessibilityIdentifier() == "rd-audio-row" })
                XCTAssertEqual(row.frame.minY - bottom, 13, accuracy: 0.01)
                let label = try caption(L("剪贴板转发方向"), in: editor)
                XCTAssertEqual(label.minY - row.frame.maxY, 13, accuracy: 0.01)
                let buttons = all(editor).compactMap { $0 as? SSHFlowButton }
                // Chrome's actual block flow collapses the adjacent5px label
                // margin and4px grid margin to5px, rather than adding them.
                XCTAssertEqual(try XCTUnwrap(buttons.map(\.frame.minY).min()) - label.maxY, 5, accuracy: 0.01)
                let quality = try XCTUnwrap(all(editor).compactMap { $0 as? NSTextField }
                    .first { $0.stringValue == L("画质与带宽") }?.superview)
                XCTAssertEqual(quality.frame.minY - (try XCTUnwrap(buttons.map(\.frame.maxY).max())), 13, accuracy: 0.01)
                XCTAssertEqual(try caption(L("颜色质量"), in: editor).minY - quality.frame.maxY, 13, accuracy: 0.01)
                XCTAssertEqual(try caption(L("画面模式"), in: editor).minY, try box(editor.depth).maxY+13, accuracy:0.01)
                XCTAssertEqual(editor.requiredHeight, try box(editor.videoMode).maxY, accuracy: 0.01)
            }
        }
    }
    func testWidthChangesAndValidationResizeWithoutReplacingTheActiveDraft() throws {
        let saved = try english()
        defer { Lang.apply(saved.0.rawValue, preferredLanguages: [saved.1], enTable: saved.2) }
        for session in [false, true] {
            let editor = RemoteSettingsEditor(session: session)
            var settings = RemoteDesktopSettings(); settings.resolution = "custom"
            editor.fill(settings, vnc: false)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 474, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView?.addSubview(editor)
            defer { window.close() }
            settle(editor, width: 474)
            let wide = editor.requiredHeight
            var callbacks = 0
            editor.onResize = { callbacks += 1; editor.frame.size.height = editor.requiredHeight }
            XCTAssertTrue(window.makeFirstResponder(editor.widthField))
            let fieldEditor = try XCTUnwrap(editor.widthField.currentEditor() as? NSTextView)
            fieldEditor.setSelectedRange(NSRange(location: 1, length: 2))
            settle(editor, width: 234)
            XCTAssertGreaterThan(editor.requiredHeight, wide)
            XCTAssertGreaterThan(callbacks, 0)
            XCTAssertTrue(window.firstResponder === fieldEditor)
            XCTAssertEqual(fieldEditor.selectedRange(), NSRange(location: 1, length: 2))
            settle(editor, width: 474)
            XCTAssertEqual(editor.requiredHeight, wide, accuracy: 0.01)
            editor.widthField.stringValue = "639"
            editor.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: editor.widthField))
            settle(editor, width: 234)
            let error = try XCTUnwrap(all(editor).compactMap { $0 as? NSTextField }.first { $0.stringValue == L("宽度须为 640–5120，高度须为 480–2880 的整数") })
            XCTAssertNil(editor.value); XCTAssertFalse(error.isHidden)
            let last = try box(editor.videoMode).maxY
            XCTAssertEqual(error.frame.minY - last, 6, accuracy: 0.01)
            XCTAssertLessThanOrEqual(error.frame.maxY, editor.requiredHeight)
            XCTAssertEqual(editor.widthField.stringValue, "639")
            editor.resolution.selectItem(at: 0)
            editor.resolution.sendAction(editor.resolution.action, to: editor.resolution.target)
            settle(editor, width: 234)
            XCTAssertNotNil(editor.value); XCTAssertTrue(error.isHidden)
            XCTAssertEqual(editor.widthField.stringValue, "639")
        }
    }
    func testHostParentReservesTheMeasuredWidthBeforePlacingTheNextSection() throws {
        let saved = try english()
        defer { Lang.apply(saved.0.rawValue, preferredLanguages: [saved.1], enTable: saved.2) }
        let window = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 900), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let host = HostForm(frame: window.contentView!.bounds); window.contentView = host
        var record = HostRec(id: ""); record.proto = "vnc"; record.remote.resolution = "custom"
        host.fill(record)
        let editor = try XCTUnwrap(all(host).compactMap { $0 as? RemoteSettingsEditor }.first)
        for width: CGFloat in [520, 280, 520] {
            window.setContentSize(NSSize(width: width, height: 900))
            for _ in 0..<5 { host.layoutSubtreeIfNeeded() }
            XCTAssertEqual(editor.bounds.height, editor.requiredHeight, accuracy: 0.01)
            XCTAssertLessThanOrEqual(max(try box(editor.clipboard).maxY, try box(editor.audio).maxY), editor.bounds.height)
            XCTAssertEqual(editor.value, record.remote)
        }
    }
    func testActualSessionSheetRefitsOnWidthCustomAndErrorChanges() throws {
        let saved = try english()
        defer { Lang.apply(saved.0.rawValue, preferredLanguages: [saved.1], enTable: saved.2) }
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        hb_obj_set_str(object, "proto", "rdp"); hb_obj_set_str(object, "address", "flow.fixture.invalid")
        var settings = RemoteDesktopSettings(); settings.resolution = "custom"; settings.write(object)
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
        let id = hb_obj_id(object).str; defer { Vault.shared.delete(id) }
        let tab = DesktopTab(hostId: id, title: "Remote flow fixture")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = tab.view
        defer { tab.kill(); window.close() }
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("showRemoteSettings"), to: tab, from: nil))
        let modal = try XCTUnwrap(window.attachedSheet?.contentView as? HModal)
        defer { modal.dismiss(false) }
        let editor = try XCTUnwrap(all(modal).compactMap { $0 as? RemoteSettingsEditor }.first)
        for width: CGFloat in [1400, 305, 1400] {
            window.setContentSize(NSSize(width: width, height: 900)); modal.refitToContent()
            for _ in 0..<5 { modal.layoutSubtreeIfNeeded() }
            XCTAssertEqual(editor.bounds.height, editor.requiredHeight, accuracy: 0.01)
            let last = try XCTUnwrap(all(editor).first { $0.accessibilityIdentifier() == "rd-clip-none" })
            XCTAssertLessThanOrEqual(last.frame.maxY, editor.bounds.height)
        }
        for text in ["639", "1600"] {
            editor.widthField.stringValue = text
            editor.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: editor.widthField))
            for _ in 0..<5 { modal.layoutSubtreeIfNeeded() }
            XCTAssertEqual(editor.bounds.height, editor.requiredHeight, accuracy: 0.01)
            let done = try XCTUnwrap(all(modal).first { $0.accessibilityIdentifier() == "rd-settings-done" } as? NSButton)
            XCTAssertEqual(done.isEnabled, text == "1600")
        }
    }
}
