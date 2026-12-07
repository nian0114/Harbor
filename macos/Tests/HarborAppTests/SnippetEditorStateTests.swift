import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SnippetEditorStateTests: XCTestCase {
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    private func control<T: NSView>(_ id: String, in view: NSView, as type: T.Type) throws -> T {
        try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == id } as? T)
    }
    private func mount(_ draft: SnippetDraft, hosts: [(id: String, label: String)] = [],
                       save: @escaping (SnippetDraft) -> Bool,
                       didSave: @escaping () -> Void = {}) -> (NSWindow, HModal, SnippetEditor) {
        _ = NSApplication.shared
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let modal = HModal(title: "Snippet state fixture")
        let form = SnippetEditor(draft: draft, hosts: hosts, save: save, didSave: didSave)
        form.install(in: modal)
        modal.present(kind: "snippet-state-test", in: parent) { _ in }
        return (parent, modal, form)
    }
    private func cleanup(_ parent: NSWindow, _ modal: HModal) {
        modal.dismiss(false); parent.close()
    }
    func testEmptyCommandHintsNeverEnterTheDraftOrClipboardAndReturnAfterClearing() throws {
        let probe = NSPasteboard(name: .init("HarborSnippetProbe-"+UUID().uuidString))
        defer { probe.releaseGlobally() }
        try XCTSkipUnless(probe.setString("probe", forType: .string), "Requires the macOS pasteboard service")
        var drafts: [SnippetDraft] = []
        let (parent, modal, form) = mount(
            SnippetDraft(id:nil,title:"",body:"",scope:"global",run:false),
            save: { drafts.append($0); return false })
        defer { cleanup(parent,modal) }
        let title = try control("snip-title",in:form,as:NSTextField.self)
        let text = try control("snip-body",in:form,as:SnippetCommandTextView.self)
        XCTAssertEqual(title.placeholderString,L("重启服务"))
        XCTAssertEqual(text.placeholder,"sudo systemctl restart {{service}}")
        XCTAssertTrue(text.showsPlaceholder); XCTAssertEqual(text.textStorage?.string,"")
        let save = try control("snip-save",in:modal,as:HBtn.self)
        save.performClick(nil)
        XCTAssertEqual(drafts.last?.title,""); XCTAssertEqual(drafts.last?.body,"")
        XCTAssertFalse(try XCTUnwrap(drafts.last).run)
        let window = try XCTUnwrap(modal.window)
        XCTAssertTrue(window.makeFirstResponder(text))
        let command = "printf 'retained \u{7ec8}\u{7aef}'\n\t echo second"
        text.insertText(command,replacementRange:NSRange(location:0,length:0))
        XCTAssertFalse(text.showsPlaceholder); XCTAssertEqual(text.string,command)
        text.setSelectedRange(NSRange(location:0,length:command.utf16.count))
        let board = NSPasteboard(name:.init("SnippetPlaceholderTests-"+UUID().uuidString))
        defer { board.releaseGlobally() }
        XCTAssertTrue(text.writeSelection(to:board,types:text.writablePasteboardTypes),
                      "selection=\(text.selectedRange()) types=\(text.writablePasteboardTypes)")
        XCTAssertEqual(board.string(forType:.string),command)
        save.performClick(nil); XCTAssertEqual(drafts.last?.body,command)
        text.insertText("",replacementRange:NSRange(location:0,length:text.string.utf16.count))
        XCTAssertTrue(text.showsPlaceholder); XCTAssertEqual(text.string,"")
        text.setMarkedText("\u{4e2d}",selectedRange:NSRange(location:1,length:0),replacementRange:NSRange(location:0,length:0))
        XCTAssertFalse(text.showsPlaceholder); XCTAssertTrue(text.hasMarkedText())
        text.unmarkText(); text.string = ""
        XCTAssertTrue(text.showsPlaceholder)
        save.performClick(nil); XCTAssertEqual(drafts.last?.body,"")
    }
    func testScopeSwitchesShowOnlyTheirOwnFieldAndRetainBothDrafts() throws {
        var saved: SnippetDraft?
        let (parent, modal, form) = mount(
            SnippetDraft(id: "stable", title: "Keep", body: "echo {{name=world}}", scope: "host:not-on-this-device", run: true),
            hosts: [("other-host", "Other")], save: { saved = $0; return false })
        defer { cleanup(parent, modal) }
        let scope = try control("snip-scope", in: form, as: NSPopUpButton.self)
        let host = try control("snip-host", in: form, as: NSPopUpButton.self)
        let group = try control("snip-group", in: form, as: NSTextField.self)
        XCTAssertFalse(host.isHiddenOrHasHiddenAncestor); XCTAssertTrue(group.isHiddenOrHasHiddenAncestor)
        scope.selectItem(at: 2); scope.sendAction(scope.action, to: scope.target)
        XCTAssertTrue(host.isHiddenOrHasHiddenAncestor); XCTAssertFalse(group.isHiddenOrHasHiddenAncestor)
        group.stringValue = "prod"
        scope.selectItem(at: 1); scope.sendAction(scope.action, to: scope.target)
        try control("snip-save", in: modal, as: HBtn.self).performClick(nil)
        XCTAssertEqual(saved?.scope, "host:not-on-this-device")
        XCTAssertEqual(saved?.id, "stable"); XCTAssertEqual(saved?.run, true)
        scope.selectItem(at: 2); scope.sendAction(scope.action, to: scope.target)
        XCTAssertEqual(group.stringValue, "prod")
    }
    func testRejectedWriteKeepsTheSameModalAndExactCommandForRetry() throws {
        let command = "  printf '{{name=world}}'\n\t echo second\n\n"
        var drafts: [SnippetDraft] = [], accept = false, replies = 0
        let (parent, modal, form) = mount(
            SnippetDraft(id: "original-id", title: "Retained", body: command, scope: "group:prod", run: true),
            save: { drafts.append($0); return accept }, didSave: { replies += 1 })
        defer { cleanup(parent, modal) }
        let sheet = try XCTUnwrap(modal.window)
        let button = try control("snip-save", in: modal, as: HBtn.self)
        button.performClick(nil)
        XCTAssertTrue(sheet.sheetParent === parent)
        let error = try control("snip-error", in: form, as: NSTextField.self)
        XCTAssertFalse(error.isHidden); XCTAssertEqual(replies, 0)
        XCTAssertEqual(try control("snip-body", in: form, as: NSTextView.self).string, command)
        XCTAssertEqual(button.keyEquivalent, "\r"); XCTAssertEqual(button.keyEquivalentModifierMask, .command)
        accept = true; button.performClick(nil)
        button.performClick(nil) // A queued second action must not insert twice.
        XCTAssertEqual(drafts.count, 2); XCTAssertEqual(replies, 1)
        XCTAssertTrue(drafts.allSatisfy { $0.id == "original-id" && $0.body == command && $0.scope == "group:prod" && $0.run })
    }
    func testEmptyHostOrGroupCannotSilentlySaveAsGlobal() throws {
        var writes = 0
        let (parent, modal, form) = mount(
            SnippetDraft(id: nil, title: "Draft", body: "echo hello", scope: "global", run: false),
            save: { _ in writes += 1; return true })
        defer { cleanup(parent, modal) }
        let scope = try control("snip-scope", in: form, as: NSPopUpButton.self)
        let save = try control("snip-save", in: modal, as: HBtn.self)
        for index in [1, 2] {
            scope.selectItem(at: index); scope.sendAction(scope.action, to: scope.target)
            save.performClick(nil)
            XCTAssertEqual(writes, 0)
            XCTAssertFalse(try control("snip-error", in: form, as: NSTextField.self).isHidden)
            XCTAssertNotNil(modal.window?.sheetParent)
        }
    }
    func testRegisteredSwitchFillChangesTheValueActuallySavedAndCancelDoesNotWrite() throws {
        var value: SnippetDraft?
        let (parent, modal, form) = mount(
            SnippetDraft(id: nil, title: "Draft", body: "echo hello", scope: "global", run: false),
            save: { value = $0; return false })
        defer { cleanup(parent, modal) }
        XCTAssertTrue(DialogRegistry.shared.fill(field: "snip-run", text: "1"))
        XCTAssertTrue(try control("snip-run", in: form, as: VSwitch.self).isOn)
        try control("snip-save", in: modal, as: HBtn.self).performClick(nil)
        XCTAssertEqual(value?.run, true)
        value = nil
        try control("snip-cancel", in: modal, as: HBtn.self).performClick(nil)
        try control("snip-save", in: modal, as: HBtn.self).performClick(nil)
        XCTAssertNil(value)
    }
    func testReturnInTheCommandInsertsANewlineAndCommandReturnSaves() throws {
        var writes: [SnippetDraft] = []
        let (parent, modal, form) = mount(
            SnippetDraft(id: nil, title: "Draft", body: "echo one", scope: "global", run: false),
            save: { writes.append($0); return false })
        defer { cleanup(parent, modal) }
        let window = try XCTUnwrap(modal.window)
        let text = try control("snip-body", in: form, as: NSTextView.self)
        window.makeFirstResponder(text); text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
        func enter(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        }
        text.keyDown(with: try enter([]))
        XCTAssertEqual(text.string, "echo one\n"); XCTAssertTrue(writes.isEmpty)
        XCTAssertTrue(window.performKeyEquivalent(with: try enter(.command)))
        XCTAssertEqual(writes.count, 1); XCTAssertEqual(writes.first?.body, "echo one\n")
    }
}
