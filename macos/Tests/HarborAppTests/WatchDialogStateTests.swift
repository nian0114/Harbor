import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class WatchDialogStateTests: XCTestCase {
    func testIdleThresholdsAndSoundControlsPersistAndRejectInvalidDurations() throws {
        let originalN = WatchSettings.int("watch_idle_n",10), originalM = WatchSettings.int("watch_idle_m",5)
        let originalSound = WatchSettings.bool_("watch_sound",false)
        defer {
            WatchSettings.save("watch_idle_n",int:originalN); WatchSettings.save("watch_idle_m",int:originalM)
            WatchSettings.save("watch_sound",bool:originalSound)
        }
        let (parent,leaf,modal) = try open(); defer { withExtendedLifetime(leaf) {}; close(parent,modal) }
        try control("watch-advanced",in:modal,as:ModalAdvancedSection.self).setExpanded(true)
        for (key,value) in [("watch_idle_n","2"),("watch_idle_m","3")] {
            let input = try control(key,in:modal,as:NSTextField.self)
            let dialog = try XCTUnwrap(input.delegate as? WatchDialog)
            input.stringValue = value
            dialog.controlTextDidEndEditing(Notification(name:NSControl.textDidEndEditingNotification,object:input))
            XCTAssertEqual(WatchSettings.int(key,0),Int64(value))
            input.stringValue = "0"
            dialog.controlTextDidEndEditing(Notification(name:NSControl.textDidEndEditingNotification,object:input))
            XCTAssertEqual(input.stringValue,value)
        }
        let sound = try control("watch-sound",in:modal,as:VSwitch.self)
        XCTAssertTrue(sound.accessibilityPerformPress())
        XCTAssertEqual(WatchSettings.bool_("watch_sound",false),!originalSound)
        let config = try XCTUnwrap(WatchCtl.buildCfg(hostId:nil,signals:WatchCtl.SIG_IDLE))
        defer { WatchCtl.freeCfg(config) }
        XCTAssertEqual(config.pointee.idle_active_ms,2000); XCTAssertEqual(config.pointee.idle_quiet_ms,3000)
    }
    override func setUp() { _ = NSApplication.shared }
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    private func control<T: NSView>(_ id: String, in view: NSView, as type: T.Type) throws -> T {
        try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == id } as? T)
    }
    private func open() throws -> (NSWindow, TermTab, HModal) {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let leaf = TermTab(title: "Watch state fixture", view: parent.contentView!)
        WatchDialog.present(leaf: leaf)
        return (parent, leaf, try XCTUnwrap(NSApp.windows.first { $0.sheetParent === parent }?.contentView as? HModal))
    }
    private func close(_ parent: NSWindow, _ modal: HModal) {
        if let child = NSApp.windows.first { $0.sheetParent === modal.window }?.contentView as? HModal { child.dismiss(false) }
        modal.dismiss(false); parent.close()
    }
    func testSSHMonitorUsesHostIdentityAfterTheTerminalTitleChanges() throws {
        try XCTSkipUnless(Bundle.main.bundleURL.pathExtension == "app", "Requires an application host for SSH notifications")
        var host = HostRec(id:""); host.name="Monitored host"; host.address="192.0.2.10"
        let store = HostStore()
        let id = try withExtendedLifetime(store) {
            let object = try XCTUnwrap(store.apply(host))
            return String(cString:hb_obj_id(object))
        }
        defer { Vault.shared.delete(id) }
        let leaf = SSHTab(hostId:id,quickTarget:nil,window:nil,title:host.label)
        let parent = NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        parent.isReleasedWhenClosed=false; parent.contentView=leaf.view
        leaf.title="vim /tmp/task"
        WatchDialog.present(leaf:leaf)
        let modal = try XCTUnwrap(NSApp.windows.first { $0.sheetParent === parent }?.contentView as? HModal)
        defer { leaf.kill(); close(parent,modal) }
        let title = try XCTUnwrap(descendants(modal.headRow).compactMap { $0 as? NSTextField }.first)
        XCTAssertEqual(title.stringValue,L("会话监控 · ")+host.name)
        XCTAssertNil(leaf.session)
    }
    func testEverySwitchUpdatesOnlyItsActualSessionFlagAndDoesNotRewriteDefaults() throws {
        let defaultSSH = WatchSettings.bool_("watch_default_ssh", true)
        let defaultLocal = WatchSettings.bool_("watch_default_local", false)
        let (parent, leaf, modal) = try open(); defer { close(parent, modal) }
        for bit: UInt32 in [1, 2, 4, 8, 16, 32] {
            let toggle = try control("watch-signal-\(bit)", in: modal, as: VSwitch.self)
            let before = leaf.watchSignals
            XCTAssertTrue(toggle.accessibilityPerformPress())
            XCTAssertEqual(leaf.watchSignals, before ^ bit)
            XCTAssertTrue(toggle.accessibilityPerformPress())
            XCTAssertEqual(leaf.watchSignals, before)
        }
        let before = leaf.watchSignals
        let enabled = try control("watch-enabled", in: modal, as: VSwitch.self)
        let original = leaf.watchOn
        XCTAssertTrue(enabled.accessibilityPerformPress())
        XCTAssertEqual(leaf.watchOn, !original); XCTAssertEqual(leaf.watchSignals, before)
        XCTAssertEqual(WatchSettings.bool_("watch_default_ssh", true), defaultSSH)
        XCTAssertEqual(WatchSettings.bool_("watch_default_local", false), defaultLocal)
        modal.cancelOperation(nil) // These are immediate settings, not cancelable drafts.
        XCTAssertEqual(leaf.watchOn, !original)
    }
    func testValidRulesSaveImmediatelyButInvalidRuleDraftNeverReplacesTheEngineConfig() throws {
        let old = WatchSettings.strv("watch_rules"); defer { WatchSettings.save("watch_rules", strv: old) }
        let (parent, leaf, modal) = try open(); defer { withExtendedLifetime(leaf) {}; close(parent, modal) }
        try control("watch-advanced", in: modal, as: ModalAdvancedSection.self).setExpanded(true)
        let text = try control("watch-rules", in: modal, as: NSTextView.self)
        let error = try control("watch-rules-error", in: modal, as: NSTextField.self)
        text.string = "# fixture\n ok: ^HARBOR_DONE$\n!bad: ^HARBOR_FAILED$\n"; text.didChangeText()
        let saved = WatchSettings.strv("watch_rules")
        XCTAssertEqual(saved, ["# fixture", "ok: ^HARBOR_DONE$", "!bad: ^HARBOR_FAILED$"])
        XCTAssertTrue(error.isHidden)
        text.string = "ok: ^HARBOR_DONE$\ninvalid: ["; text.didChangeText()
        XCTAssertFalse(error.isHidden); XCTAssertTrue(error.stringValue.contains("2"))
        XCTAssertEqual(WatchSettings.strv("watch_rules"), saved)
        try control("watch-rule-tester", in: modal, as: HBtn.self).performClick(nil)
        let tester = try XCTUnwrap(NSApp.windows.first { $0.sheetParent === modal.window }?.contentView as? HModal)
        let sample = try control("watch-rule-test-text", in: tester, as: NSTextView.self)
        sample.string = "HARBOR_DONE"
        try control("watch-rule-test-run", in: tester, as: HBtn.self).performClick(nil)
        XCTAssertTrue(try control("watch-rule-test-result", in: tester, as: NSTextField.self).stringValue.contains("ok (ok)"))
        tester.cancelOperation(nil)
        XCTAssertEqual(text.string, "ok: ^HARBOR_DONE$\ninvalid: [")
        text.string = "fixed: ^HARBOR_FIXED$"; text.didChangeText()
        XCTAssertTrue(error.isHidden); XCTAssertEqual(WatchSettings.strv("watch_rules"), [text.string])
        let window = try XCTUnwrap(modal.window)
        window.makeFirstResponder(text); text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        XCTAssertFalse(window.performKeyEquivalent(with: enter))
        text.keyDown(with: enter); XCTAssertTrue(text.string.hasSuffix("\n"))
        XCTAssertTrue(window.sheetParent === parent)
    }
    func testPrivacyAndDNDApplyWithoutChangingOtherSettingsAndFlushOnClose() throws {
        let oldFocus = WatchSettings.bool_("watch_focus_dnd", true)
        let oldBody = WatchSettings.str("notify_body") ?? "full"
        let oldDND = WatchSettings.str("watch_dnd") ?? ""
        defer {
            WatchSettings.save("watch_focus_dnd", bool: oldFocus)
            WatchSettings.save("notify_body", str: oldBody); WatchSettings.save("watch_dnd", str: oldDND)
        }
        let (parent, leaf, modal) = try open(); defer { withExtendedLifetime(leaf) {}; close(parent, modal) }
        let focus = try control("watch-focus-dnd", in: modal, as: VSwitch.self)
        XCTAssertTrue(focus.accessibilityPerformPress())
        XCTAssertEqual(WatchSettings.bool_("watch_focus_dnd", true), !oldFocus)
        try control("watch-advanced", in: modal, as: ModalAdvancedSection.self).setExpanded(true)
        let privacy = try control("watch-host-only", in: modal, as: VSwitch.self)
        XCTAssertTrue(privacy.accessibilityPerformPress())
        XCTAssertEqual(WatchSettings.str("notify_body"), oldBody == "host" ? "full" : "host")
        let dnd = try control("watch-dnd", in: modal, as: NSTextField.self)
        dnd.stringValue = " 22:00-08:00 "
        dnd.delegate?.controlTextDidEndEditing?(Notification(name: NSControl.textDidEndEditingNotification, object: dnd))
        XCTAssertEqual(WatchSettings.str("watch_dnd"), "22:00-08:00")
        dnd.stringValue = " 23:00-07:00 "
        modal.cancelOperation(nil)
        XCTAssertEqual(WatchSettings.str("watch_dnd"), "23:00-07:00")
    }
    func testTesterUsesRealSuccessFailureAndNoMatchResultsWithReturnReservedForText() throws {
        let old = WatchSettings.strv("watch_rules"); defer { WatchSettings.save("watch_rules", strv: old) }
        WatchSettings.save("watch_rules", strv: ["ok: ^HARBOR_DONE$", "!bad: ^HARBOR_FAILED$"])
        let (parent, leaf, watch) = try open(); defer { close(parent, watch) }
        WatchTester.present(leaf: leaf, signals: WatchCtl.SIG_RULES, in: watch.window)
        let modal = try XCTUnwrap(NSApp.windows.first { $0.sheetParent === watch.window }?.contentView as? HModal)
        let text = try control("watch-rule-test-text", in: modal, as: NSTextView.self)
        let result = try control("watch-rule-test-result", in: modal, as: NSTextField.self)
        let button = try control("watch-rule-test-run", in: modal, as: HBtn.self)
        XCTAssertEqual(button.keyEquivalent, "\r"); XCTAssertEqual(button.keyEquivalentModifierMask, .command)
        XCTAssertTrue(result.isHidden)
        for (sample, expected) in [("HARBOR_DONE", "ok (ok)"), ("HARBOR_FAILED", "bad (err)"), ("Nothing to match", L("未命中"))] {
            text.string = sample; button.performClick(nil)
            XCTAssertFalse(result.isHidden); XCTAssertTrue(result.stringValue.contains(expected), result.stringValue)
            XCTAssertEqual(text.string, sample)
        }
        let window = try XCTUnwrap(modal.window)
        window.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
        func enter(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        }
        XCTAssertFalse(window.performKeyEquivalent(with: try enter([])))
        text.keyDown(with: try enter([])); XCTAssertTrue(text.string.hasSuffix("\n"))
        text.string = "HARBOR_DONE"
        XCTAssertTrue(window.performKeyEquivalent(with: try enter(.command)))
        XCTAssertTrue(result.stringValue.contains("ok (ok)"))
        WatchSettings.save("watch_rules", strv: ["long: ^HARBOR_LONG "])
        // Keep this sample below the Core's existing 200-byte hit-line limit;
        // the regression concerns UI wrapping, not changing engine semantics.
        let longLine = "HARBOR_LONG " + String(repeating: "visible sample ", count: 10) + "done"
        text.string = longLine; button.performClick(nil)
        for _ in 0..<5 { modal.layoutSubtreeIfNeeded() }
        XCTAssertTrue(result.stringValue.contains(longLine))
        XCTAssertGreaterThan(result.frame.height, 28)
        XCTAssertTrue(modal.bounds.contains(modal.foot.frame))
        modal.cancelOperation(nil); XCTAssertTrue(watch.window?.sheetParent === parent)
    }
}
