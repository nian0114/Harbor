import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class FormControlHeightTests: XCTestCase {
    func testButtonTintAndLayerBorderResolveIndependentTokensOnThemeChange() {
        let oldSkin = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldSkin; Theme.mode = oldMode; Theme.reapply() }
        let button = NSButton()
        let border = CALayer()
        button.hbContentTint = "text"
        border.hbBorder = "line"
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id
            Theme.mode = skin.isDark ? .dark : .light
            Theme.reapply()
            XCTAssertEqual(button.contentTintColor, skin.color("text").color)
            XCTAssertEqual(border.borderColor, skin.color("line").color.cgColor)
        }
    }

    func testRetainedNativeSelectFollowsSkinTextWithoutReplacingItsMenuOrSelection() throws {
        let oldSkin = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldSkin; Theme.mode = oldMode; Theme.reapply() }
        let popup = NSPopUpButton()
        popup.addItems(withTitles: ["First", "Selected"])
        popup.selectItem(at: 1)
        let selected = try XCTUnwrap(popup.selectedItem), menu = try XCTUnwrap(popup.menu)
        let cell = try XCTUnwrap(popup.cell)
        selected.representedObject = "actual-target"
        let surface = formField(popup)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light
            Theme.reapply()
            let tint = try XCTUnwrap(popup.contentTintColor?.usingColorSpace(.sRGB))
            let expected = skin.color("text")
            XCTAssertEqual(tint.redComponent, expected.r, accuracy: 0.00001)
            XCTAssertEqual(tint.greenComponent, expected.g, accuracy: 0.00001)
            XCTAssertEqual(tint.blueComponent, expected.b, accuracy: 0.00001)
            XCTAssertTrue(popup.selectedItem === selected)
            XCTAssertTrue(popup.menu === menu); XCTAssertTrue(popup.cell === cell)
            XCTAssertTrue(popup.superview === surface)
            XCTAssertEqual(popup.selectedItem?.representedObject as? String, "actual-target")
            XCTAssertEqual(surface.fittingSize.height, 38, accuracy: 0.01)
        }
        popup.removeAllItems(); popup.addItems(withTitles: ["New item", "Other"])
        popup.selectItem(at: 1); popup.isEnabled = false
        Theme.reapply()
        XCTAssertEqual(popup.title, "Other"); XCTAssertFalse(popup.isEnabled)
        XCTAssertTrue(popup.menu === menu); XCTAssertTrue(popup.cell === cell)
        XCTAssertNotNil(popup.contentTintColor)
        popup.hbContentTint = nil
        Theme.reapply()
        XCTAssertNil(popup.contentTintColor)
    }

    private func all(_ v: NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
    func testSharedFactoryUsesTheBrowserTextAndSelectHeightsAndPreservesExplicitCompactSizes() throws {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        for (index, control) in ([NSTextField(string: "server"), NSSecureTextField(string: "secret"), NSPopUpButton()] as [NSControl]).enumerated() {
            if let popup = control as? NSPopUpButton { popup.addItems(withTitles: ["One", "Two"]) }
            let expected: CGFloat = control is NSPopUpButton ? 38 : 36
            let box = formField(control)
            box.frame.origin = NSPoint(x: 20, y: 40+CGFloat(index)*90); box.frame.size.width = 260
            root.addSubview(box); root.layoutSubtreeIfNeeded()
            XCTAssertEqual(box.bounds.height, expected, accuracy: 0.01)
            XCTAssertEqual(box.fittingSize.height, expected, accuracy: 0.01)
            XCTAssertEqual(control.frame.midY, box.bounds.midY, accuracy: 0.01)
        }
        let compact = NSPopUpButton(); compact.addItem(withTitle: "Compact")
        let box = formField(compact, height: 34)
        XCTAssertEqual(box.fittingSize.height, 34, accuracy: 0.01)
    }

    func testHandLaidHostRowsUseEachControlHeightAndAdvanceBelowTheTallestSurface() throws {
        let window = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let form = HostForm(frame: window.contentView!.bounds); window.contentView = form
        let proto = try XCTUnwrap(all(form).first { $0.accessibilityIdentifier() == "hf-proto" } as? NSPopUpButton)
        let alias = form.initialField
        alias.stringValue = "height-draft"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: alias))
        XCTAssertTrue(window.makeFirstResponder(alias))
        let editor = try XCTUnwrap(alias.currentEditor() as? NSTextView); editor.setSelectedRange(NSRange(location: 2, length: 4))
        for width: CGFloat in [520, 320, 520] {
            window.setContentSize(NSSize(width: width, height: 640)); form.layoutSubtreeIfNeeded()
            let pb = try XCTUnwrap(proto.superview), ab = try XCTUnwrap(alias.superview)
            XCTAssertEqual(pb.bounds.height, 38, accuracy: 0.01); XCTAssertEqual(ab.bounds.height, 36, accuracy: 0.01)
            XCTAssertEqual(pb.frame.maxY, ab.frame.maxY, accuracy: 0.01)
            let label = try XCTUnwrap(all(form).compactMap { $0 as? FormFieldLabel }.first { $0.stringValue == L("用户名（可选）") })
            // Host content is flipped: the following label starts13pt below
            // the row's tallest surface, rather than the shorter text field.
            let r = label.alignmentRect(forFrame: label.frame)
            XCTAssertEqual(r.minY-pb.frame.maxY, 13, accuracy: 0.01)
            XCTAssertEqual(alias.stringValue, "height-draft"); XCTAssertTrue(window.firstResponder === editor)
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 2, length: 4))
        }
    }

    func testRemoteSettingsUsesTallSelectsWithoutOverwritingTextHeightDuringManualLayout() {
        for session in [false, true] {
            let editor = RemoteSettingsEditor(session: session)
            for width: CGFloat in [474, 234, 474] {
                editor.frame = NSRect(x: 0, y: 0, width: width, height: editor.requiredHeight); editor.layoutSubtreeIfNeeded()
                XCTAssertEqual(editor.resolution.superview?.bounds.height ?? 0, 38, accuracy: 0.01)
                XCTAssertEqual(editor.depth.superview?.bounds.height ?? 0, 38, accuracy: 0.01)
                XCTAssertEqual(editor.widthField.superview?.bounds.height ?? 0, 36, accuracy: 0.01)
            }
        }
    }
}
