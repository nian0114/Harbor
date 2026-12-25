import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class HostFormLayoutTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func settle(_ view: NSView) { for _ in 0..<5 { view.layoutSubtreeIfNeeded() } }
    func testAddressFirstHierarchyAndNetworkDisclosurePreserveDrafts() throws {
        _ = NSApplication.shared
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 540, height: 640))
        func view(_ id: String) throws -> NSView {
            try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == id })
        }
        func rect(_ id: String) throws -> NSRect {
            let control = try view(id), box = try XCTUnwrap(control.superview)
            return form.convert(box.bounds, from: box)
        }
        XCTAssertEqual(form.initialField.accessibilityIdentifier(), "hf-address")
        let address = try view("hf-address") as! NSTextField
        address.stringValue = "draft.example"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: address))
        XCTAssertLessThan(try rect("hf-address").minX, try rect("hf-port").minX)
        XCTAssertLessThan(try rect("hf-port").minX, try rect("hf-proto").minX)
        XCTAssertGreaterThan(try rect("hf-user").minY, try rect("hf-auth").maxY)
        XCTAssertGreaterThan(try rect("hf-auth").minY, try rect("hf-group").maxY)
        XCTAssertTrue(try view("hf-network-body").isHidden)
        let toggle = try view("hf-network-toggle") as! HBtn
        toggle.performClick(nil)
        XCTAssertFalse(try view("hf-network-body").isHidden)
        let keep = try view("hf-keepalive") as! NSTextField; keep.stringValue = "45"
        (try view("hf-network-toggle") as! HBtn).performClick(nil)
        (try view("hf-network-toggle") as! HBtn).performClick(nil)
        XCTAssertTrue(try view("hf-keepalive") === keep)
        XCTAssertEqual(keep.stringValue, "45")
        let proto = try view("hf-proto") as! NSPopUpButton
        proto.selectItem(at: 1); proto.sendAction(proto.action, to: proto.target)
        XCTAssertFalse(try view("hf-network-body").isHidden)
        XCTAssertTrue(try view("hf-address") === address)
        XCTAssertEqual(address.stringValue, "draft.example")
    }
    func testDisclosureChangesNaturalSheetHeightWithoutReplacingTheDraft() throws {
        _ = NSApplication.shared
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: .borderless, backing: .buffered, defer: false)
        let sheet = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 640),
            styleMask: .borderless, backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false; sheet.isReleasedWhenClosed = false
        defer { sheet.close(); parent.close() }
        let form = HostForm(frame: sheet.contentView!.bounds); sheet.contentView = form
        form.initialField.stringValue = "retain.example"
        // Validate the draft before measuring so a coalesced vault change from
        // an earlier test cannot clear a stale address error mid-measurement.
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: form.initialField))
        form.onContentResize = { [weak sheet] in DispatchQueue.main.async { [weak sheet] in sheet?.refit() } }
        sheet.fitToParent(parent) { width in form.preferredHeight(width: width) }
        let collapsed = sheet.frame.height, address = form.initialField
        let toggle = try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == "hf-network-toggle" } as? HBtn)
        toggle.performClick(nil)
        let expandedDeadline = Date(timeIntervalSinceNow: 1)
        while sheet.frame.height <= collapsed && Date() < expandedDeadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertGreaterThan(sheet.frame.height, collapsed)
        XCTAssertLessThanOrEqual(sheet.frame.height, 774)
        XCTAssertTrue(address === form.initialField); XCTAssertEqual(address.stringValue, "retain.example")
        (try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == "hf-network-toggle" } as? HBtn)).performClick(nil)
        let collapsedDeadline = Date(timeIntervalSinceNow: 1)
        while abs(sheet.frame.height-collapsed) > 0.5 && Date() < collapsedDeadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertEqual(sheet.frame.height, collapsed, accuracy: 0.5)
    }
    func testLocalizedInlineActionsFitAndKeepTheSameInputThroughNarrowReflow() throws {
        let choice = Lang.appliedChoice, code = Lang.activeCode, table = Lang.table
        defer { Lang.apply(choice.rawValue, preferredLanguages: [code], enTable: table) }
        for locale in ["zh", "en"] {
            Lang.apply(locale == "zh" ? "zh_CN" : "en", enTable: [
                "生成": "Generate", "导入": "Import", "选择…": "Choose…",
                "生成配套转发规则": "Create matching forward rules"])
            for proto in ["ssh", "rdp"] {
                let form = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 640))
                var host = HostRec(id: ""); host.proto = proto; host.address = "127.0.0.1"
                host.auth = proto == "ssh" ? "key" : "password"
                form.fill(host); settle(form)
                let inputID = proto == "ssh" ? "hf-key" : "hf-via"
                let original = try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == inputID })
                let buttonIDs = proto == "ssh" ? ["hf-keygen", "hf-keyimport"] : ["hf-genfwd"]
                for width: CGFloat in [520, 320, 520] {
                    form.setFrameSize(NSSize(width: width, height: 640)); settle(form)
                    let control = try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == inputID })
                    XCTAssertTrue(control === original)
                    let input = try XCTUnwrap(control.superview)
                    for id in buttonIDs {
                        let button = try XCTUnwrap(descendants(form).compactMap { $0 as? HBtn }
                            .first { $0.accessibilityIdentifier() == id })
                        XCTAssertTrue(button.target === form)
                        XCTAssertGreaterThanOrEqual(button.frame.width, button.measuredTextSize.width + 20)
                        XCTAssertFalse(input.frame.intersects(button.frame))
                        XCTAssertLessThanOrEqual(button.frame.maxX, button.superview!.bounds.width - (proto == "rdp" ? 11 : 22) + 0.5)
                        if button.frame.minY >= input.frame.maxY {
                            XCTAssertGreaterThanOrEqual(button.frame.minY-input.frame.maxY, 8-0.5)
                        } else {
                            XCTAssertGreaterThanOrEqual(button.frame.minX-input.frame.maxX, 8-0.5)
                            XCTAssertEqual(button.frame.midY, input.frame.midY, accuracy: 0.5)
                        }
                    }
                }
            }
        }
    }
    func testValidationMessagesSurviveNarrowAndWideReflow() throws {
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 640))
        let port = try XCTUnwrap(descendants(form).compactMap { $0 as? NSTextField }.first {
            $0.accessibilityIdentifier() == "hf-port" })
        port.stringValue = "0"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: port))
        func visibleMessages() -> Set<String> {
            Set(descendants(form).compactMap { $0 as? NSTextField }.filter {
                !$0.isHidden && $0.textColor == Theme.red.color && !$0.stringValue.isEmpty
            }.map(\.stringValue))
        }
        let original = visibleMessages()
        XCTAssertEqual(original.count, 2)
        for width: CGFloat in [320, 520] {
            form.setFrameSize(NSSize(width: width, height: 412)); settle(form)
            XCTAssertEqual(visibleMessages(), original)
            let save = try XCTUnwrap(descendants(form).compactMap { $0 as? NSButton }.first {
                $0.accessibilityIdentifier() == "hf-save" })
            XCTAssertFalse(save.isEnabled)
        }
    }
    func testLongGeneratedForwardReceiptReflowsWithoutPushingIntoTheNextSection() throws {
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 640))
        var host = HostRec(id: ""); host.proto = "rdp"; host.address = "127.0.0.1"; host.port = 3389
        form.fill(host)
        let receipt = try XCTUnwrap(descendants(form).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hf-genfwd-hint" })
        let original = String(repeating: "A long gateway receipt ", count: 8)
        receipt.stringValue = original
        form.setFrameSize(NSSize(width: 320, height: 640)); settle(form)
        let required = receipt.attributedStringValue.boundingRect(with: NSSize(width: receipt.alignmentRect(forFrame: receipt.frame).width,
            height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        XCTAssertGreaterThan(required, 25)
        XCTAssertGreaterThanOrEqual(receipt.frame.height, ceil(required)-1)
        XCTAssertEqual(receipt.stringValue, original)
    }
    func testOpenGroupSelectorDiscoversNewGroupsWithoutLosingItsSelection() throws {
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 640))
        let group = try XCTUnwrap(descendants(form).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityIdentifier() == "hf-group" })
        let object = try XCTUnwrap(hb_obj_new("group")); defer { hb_obj_free(object) }
        let name = "open-form-" + UUID().uuidString
        let id = String(cString: hb_obj_id(object)); defer { _ = hb_vault_delete(Vault.shared.vault, id) }
        hb_obj_set_str(object, "name", name)
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
        let deadline = Date(timeIntervalSinceNow: 2)
        repeat { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        while !group.itemTitles.contains(name) && Date() < deadline
        XCTAssertTrue(group.itemTitles.contains(name))
        XCTAssertEqual(group.indexOfSelectedItem, 0)
        group.selectItem(withTitle: name)
        hb_obj_set_str(object, "name", name + "-renamed")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        // A selected legacy value remains available until the user chooses
        // another group, even when its independent group record is renamed.
        XCTAssertEqual(group.selectedItem?.title, name)
        XCTAssertTrue(group.itemTitles.contains(name + "-renamed"))
    }
    func testVisiblePortDefaultsAndSavedOSFollowProtocolChanges() throws {
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 640))
        func field(_ id: String) throws -> NSTextField {
            try XCTUnwrap(descendants(form).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == id })
        }
        let port = try field("hf-port"), address = try field("hf-address")
        XCTAssertEqual(port.stringValue, "22")
        address.stringValue = "fixture.invalid"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: address))
        var saved: HostRec?
        form.onSave = { record, _ in saved = record }
        func save() throws {
            let button = try XCTUnwrap(descendants(form).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "hf-save" })
            button.performClick(nil)
        }
        try save(); XCTAssertEqual(saved?.os, "generic"); XCTAssertEqual(saved?.port, 22)
        let proto = try XCTUnwrap(descendants(form).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityIdentifier() == "hf-proto" })
        proto.selectItem(at: 1)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(proto.action), to: proto.target, from: proto))
        XCTAssertEqual(port.stringValue, "3389")
        try save(); XCTAssertEqual(saved?.os, "rdp"); XCTAssertEqual(saved?.proto, "rdp")
        port.stringValue = "4242"; proto.selectItem(at: 2)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(proto.action), to: proto.target, from: proto))
        XCTAssertEqual(port.stringValue, "4242")
        try save(); XCTAssertEqual(saved?.os, "vnc"); XCTAssertEqual(saved?.port, 4242)
        port.stringValue = "0"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: port))
        let button = try XCTUnwrap(descendants(form).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "hf-save" })
        XCTAssertFalse(button.isEnabled)
    }
    func testDesktopTunnelInstructionsFollowTheGatewayAndReflowWithTheSwitch() throws {
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 412))
        var host = HostRec(id: ""); host.proto = "rdp"; host.address = "127.0.0.1"; host.port = 3389
        form.fill(host); settle(form)
        let row = try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == "hf-tunnel-row" })
        let via = try XCTUnwrap(descendants(form).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityIdentifier() == "hf-via" })
        let sub = try XCTUnwrap(descendants(form).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hf-tunnel-subtitle" })
        let wide = row.frame.height
        let before = try XCTUnwrap(via.superview)
        let forward = try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == "hf-genfwd" })
        XCTAssertGreaterThan(before.frame.minY, row.frame.maxY)
        XCTAssertGreaterThan(forward.frame.minY, row.frame.maxY)
        XCTAssertEqual(sub.stringValue, L("目标只监听 127.0.0.1 时，借下方 SSH 主机自动建立本地转发"))
        let toggle = try XCTUnwrap(descendants(row).compactMap { $0 as? VSwitch }.first)
        toggle.setOn(true)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(toggle.action), to: toggle.target, from: toggle))
        XCTAssertTrue(via.isEnabled)
        form.setFrameSize(NSSize(width: 320, height: 412)); settle(form)
        let narrowRow = try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == "hf-tunnel-row" })
        let narrowSub = try XCTUnwrap(descendants(narrowRow).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hf-tunnel-subtitle" })
        let narrowSwitch = try XCTUnwrap(descendants(narrowRow).compactMap { $0 as? VSwitch }.first)
        XCTAssertGreaterThan(narrowRow.frame.height, wide)
        XCTAssertEqual(narrowSwitch.isOn, true)
        let required = narrowSub.attributedStringValue.boundingRect(with: NSSize(width: narrowSub.alignmentRect(forFrame: narrowSub.frame).width,
            height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        XCTAssertGreaterThanOrEqual(narrowSub.frame.height, ceil(required)-1)
        XCTAssertTrue(narrowRow.bounds.contains(narrowRow.convert(narrowSwitch.bounds, from: narrowSwitch)))
    }
    func testValidationReflowPreservesTheActiveSelection() throws {
        let window = HostEditorWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let form = HostForm(frame: window.contentView!.bounds); window.contentView = form
        let address = try XCTUnwrap(descendants(form).compactMap { $0 as? NSTextField }.first {
            $0.accessibilityIdentifier() == "hf-address" })
        XCTAssertTrue(window.makeFirstResponder(address))
        address.stringValue = "fixture.example"
        let editor = try XCTUnwrap(address.currentEditor() as? NSTextView)
        editor.string = address.stringValue
        editor.setSelectedRange(NSRange(location: 2, length: 4))
        // Clearing the initial required-address error rebuilds its row.
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: address))
        XCTAssertTrue(address.currentEditor() === window.firstResponder)
        XCTAssertEqual((address.currentEditor() as? NSTextView)?.selectedRange(), NSRange(location: 2, length: 4))
        XCTAssertEqual(address.stringValue, "fixture.example")
    }
    func testSyncDisclosureStaysVisibleWithSaveAtBothScrollEdges() throws {
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 412))
        settle(form)
        let hint = try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == "hf-sync-hint" })
        let save = try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == "hf-save" })
        let scroll = try XCTUnwrap(descendants(form).compactMap { $0 as? NSScrollView }.first)
        XCTAssertNil(hint.enclosingScrollView)
        let expected = form.convert(hint.bounds, from: hint)
        XCTAssertTrue(form.bounds.contains(expected))
        let saveRect = form.convert(save.bounds, from: save)
        XCTAssertEqual(expected.minY-saveRect.maxY, 13, accuracy: 0.5)
        XCTAssertEqual(saveRect.minY, 17, accuracy: 0.5)
        XCTAssertEqual(scroll.frame.minY, expected.maxY+13, accuracy: 0.5)
        for offset: CGFloat in [0, scroll.documentView!.bounds.height, 0] {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: offset)); settle(form)
            XCTAssertEqual(form.convert(hint.bounds, from: hint), expected)
            XCTAssertTrue(form.bounds.contains(form.convert(save.bounds, from: save)))
        }
    }
    func testNarrowSyncDisclosureWrapsWithoutClippingAndRestoresItsHeight() throws {
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 412))
        settle(form)
        let hint = try XCTUnwrap(descendants(form).first { $0.accessibilityIdentifier() == "hf-sync-hint" })
        let label = try XCTUnwrap(descendants(hint).compactMap { $0 as? NSTextField }.first)
        let original = label.stringValue, wide = hint.frame.height
        form.setFrameSize(NSSize(width: 320, height: 412)); settle(form)
        XCTAssertGreaterThan(hint.frame.height, wide)
        let paragraph = try XCTUnwrap(label.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        // The common hint label now keeps Chrome's1/64px layout grid.
        XCTAssertEqual(paragraph.maximumLineHeight, 18.59375)
        let required = label.attributedStringValue.boundingRect(with: NSSize(width: label.alignmentRect(forFrame: label.frame).width,
            height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        XCTAssertGreaterThanOrEqual(label.frame.height, ceil(required)-1)
        XCTAssertEqual(label.stringValue, original)
        XCTAssertTrue(form.bounds.contains(form.convert(hint.bounds, from: hint)))
        form.setFrameSize(NSSize(width: 520, height: 412)); settle(form)
        XCTAssertEqual(hint.frame.height, wide, accuracy: 1)
    }
}
