import AppKit
import HarborKit

/// 追踪打开的 sheet/alert，供 dev hook `dialogs`/`dialog-fill`/`dialog-press`。
/// 每个被 present 的 NSAlert 的 window 注册进此表直到 dismiss。
final class DialogRegistry {
    static let shared = DialogRegistry()
    private var tracked: [(win: NSWindow, kind: String)] = []
    private var fields: [String: NSControl] = [:]
    private var textViews: [String: NSTextView] = [:]
    /// 待决的 .terminateLater；sheet 完成回调/手动应答后清位，防二次 reply。
    var pendingTerminate = false

    func present(alert: NSAlert, kind: String,
                 in window: NSWindow?,
                 requiresExplicitAction: Bool = false,
                 waitForDismissal: Bool = false,
                 dismissOnEscape: Bool = false,
                 done: @escaping (Bool) -> Void) {
        let initialInput = alert.accessoryView.flatMap { Self.firstInput(in: $0) }
        if let av = alert.accessoryView {
            Self.sizeAccessory(av)
            registerFields(av)
        }
        if let initialInput { alert.window.initialFirstResponder = initialInput }
        // NSAlert's automatic Escape mapping is lost when Cancel is also the
        // Return default. Handle both keys on the active alert, before a field
        // editor or the underlying terminal can consume them.
        var cancelKeys: Any?
        let explicitCancellation = requiresExplicitAction && alert.buttons.count >= 2
        // Close may be the destructive first action (for example closing a
        // live session). Prefer the explicit Cancel button before a dismiss-only Close.
        let cancelIndex = alert.buttons.firstIndex { $0.title == L("取消") }
            ?? alert.buttons.firstIndex { $0.title == L("关闭") }
        if explicitCancellation || cancelIndex != nil ||
            (dismissOnEscape && !alert.buttons.isEmpty) {
            if explicitCancellation {
                alert.buttons[0].keyEquivalent = ""
                alert.buttons[1].keyEquivalent = "\r"
            }
            cancelKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak alert] event in
                guard let alert, alert.window.isVisible, alert.window.attachedSheet == nil,
                      event.window == nil || event.window === alert.window,
                      event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                      (explicitCancellation ? [UInt16(53), 36, 76] : [UInt16(53)])
                        .contains(event.keyCode) else { return event }
                alert.buttons[explicitCancellation ? 1 : (cancelIndex ?? 0)].performClick(nil)
                return nil
            }
        }
        /* SSH 启动的实例常无 key/main window —— 兜底任一顶窗，
         * 避免 runModal 脱离 dev 追踪（TOFU 卡死即此因）。 */
        guard let root = window ?? NSApp.keyWindow ?? NSApp.mainWindow
                ?? NSApp.windows.first else {
            let r = alert.runModal()
            if let cancelKeys { NSEvent.removeMonitor(cancelKeys) }
            done(r == .alertFirstButtonReturn); return
        }
        let w = Self.sheetParent(for: root)
        FileHandle.standardError.write("[dlg] present kind=\(kind) win=\(w)\n".data(using: .utf8)!)
        alert.beginSheetModal(for: w) { [weak self] r in
            if let cancelKeys { NSEvent.removeMonitor(cancelKeys) }
            self?.untrack(alert.window)
            if waitForDismissal {
                Self.afterDismissal(of: alert.window) { done(r == .alertFirstButtonReturn) }
            } else { done(r == .alertFirstButtonReturn) }
        }
        tracked.append((alert.window, kind))
        // The accessory belongs to the sheet, never its presenting window.
        if let initialInput, alert.window.isVisible, alert.window.attachedSheet == nil {
            alert.window.makeFirstResponder(initialInput)
            (initialInput as? NSTextField)?.selectText(nil)
        }
    }

    private static func firstInput(in view: NSView) -> NSView? {
        guard !view.isHidden else { return nil }
        if let field = view as? NSTextField, field.isEditable, field.isEnabled { return field }
        if let text = view as? NSTextView, text.isEditable { return text }
        if let scroll = view as? NSScrollView, let document = scroll.documentView,
           let input = firstInput(in: document) { return input }
        return view.subviews.lazy.compactMap { firstInput(in: $0) }.first
    }

    /// AppKit may invoke completion while the closing sheet is still attached.
    /// A follow-up confirmation must wait instead of becoming its child sheet.
    private static func afterDismissal(of sheet: NSWindow, done: @escaping () -> Void) {
        guard sheet.sheetParent != nil else { done(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
            afterDismissal(of: sheet, done: done)
        }
    }

    /// Beginning another sheet on the main window queues it behind the current
    /// one. Attach child dialogs to the active sheet so they are usable now.
    static func sheetParent(for window: NSWindow) -> NSWindow {
        var parent = window
        while let child = parent.attachedSheet { parent = child }
        return parent
    }

    /// NSAlert consumes its accessory's frame. A zero-frame Auto Layout root
    /// can have a valid fittingSize yet disappear entirely from the alert.
    /// Resolve internal constraints before handing the root to AppKit's layout.
    static func sizeAccessory(_ view: NSView) {
        view.layoutSubtreeIfNeeded()
        let fitting = view.fittingSize
        view.setFrameSize(NSSize(width: max(view.frame.width, ceil(fitting.width)),
                                 height: max(view.frame.height, ceil(fitting.height))))
        view.translatesAutoresizingMaskIntoConstraints = true
        view.layoutSubtreeIfNeeded()
    }

    private func registerFields(_ v: NSView) {
        for s in v.subviews { registerFields(s) }
        if let sv = v as? NSScrollView, let d = sv.documentView {
            registerFields(d)
        }
        if let c = v as? NSControl {
            let id = c.accessibilityIdentifier()
            if !id.isEmpty { fields[id] = c }
        }
        if let tv = v as? NSTextView {
            let id = tv.accessibilityIdentifier()
            if !id.isEmpty { textViews[id] = tv }
        }
    }
    /// 手动 beginSheetModal 的 alert（present(done:) 只能回 Bool，
    /// 多分支响应需 raw response）——仍登记进 dev dialogs。
    /// 必须在 beginSheetModal 之后调用（alert.window 才存在）。
    func track(alert: NSAlert, kind: String) {
        if let av = alert.accessoryView { registerFields(av) }
        tracked.append((alert.window, kind))
    }
    func track(window: NSWindow, kind: String) {
        if let cv = window.contentView { registerFields(cv) }
        tracked.append((window, kind))
    }
    func untrack(alert: NSAlert) { untrack(alert.window) }

    func untrack(_ w: NSWindow) {
        tracked.removeAll { $0.win === w }
        fields.removeAll()
        textViews.removeAll()
    }

    /// beginSheetModal 在已有 sheet 时静默失败，其完成回调永不触发 →
    /// 记录滞留。读取前清掉「未 attach 且不可见」的窗。
    private func pruneStale() {
        tracked.removeAll { !$0.win.isVisible && $0.win.sheetParent == nil }
    }

    /// dev `dialogs`：JSON
    var json: String {
        pruneStale()
        var arr: [[String: Any]] = []
        for t in tracked {
            let title = (t.win as? NSPanel)?.title ?? ""
            var btns: [String] = []
            var btitles: [String] = []
            var fids: [String] = []
            findButtons(t.win.contentView, &btns, &btitles)
            findFields(t.win.contentView, &fids)
            arr.append(["kind": t.kind, "title": title,
                        "buttons": btns, "buttonTitles": btitles,
                        "fields": fids])
        }
        let d = try? JSONSerialization.data(withJSONObject: arr)
        return d.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
    private func findButtons(_ v: NSView?, _ out: inout [String],
                             _ titles: inout [String]) {
        guard let v else { return }
        for s in v.subviews {
            if let b = s as? NSButton {
                let id = b.accessibilityIdentifier()
                out.append(id.isEmpty ? b.title : id)
                titles.append(b.title)
            }
            if let sv = s as? NSScrollView, let d = sv.documentView {
                findButtons(d, &out, &titles)
            }
            findButtons(s, &out, &titles)
        }
    }
    private func findFields(_ v: NSView?, _ out: inout [String]) {
        guard let v else { return }
        for s in v.subviews {
            if let t = s as? NSTextField, t.isEditable {
                let id = t.accessibilityIdentifier()
                if !id.isEmpty { out.append(id) }
            }
            if let tv = s as? NSTextView {
                let id = tv.accessibilityIdentifier()
                if !id.isEmpty { out.append(id) }
            }
            if let sv = s as? NSScrollView, let d = sv.documentView {
                findFields(d, &out)
            }
            findFields(s, &out)
        }
    }
    /// dev `dialog-fill <field> <base64>`
    func fill(field id: String, text: String) -> Bool {
        if let tv = textViews[id] {
            tv.string = text
            return true
        }
        guard let c = fields[id] else { return false }
        if let toggle = c as? VSwitch {
            toggle.setOn(text == "1" || text == "true", notify: true)
        } else if let b = c as? NSButton {
            b.state = (text == "1" || text == "true") ? .on : .off
        } else {
            c.stringValue = text
            NotificationCenter.default.post(
                name: NSControl.textDidChangeNotification, object: c)
        }
        return true
    }
    /// dev `dialog-press <button-title-or-id>`
    func press(_ label: String) -> Bool {
        pruneStale()
        for t in tracked {
            if pressIn(t.win.contentView, label) { return true }
        }
        return false
    }
    private func pressIn(_ v: NSView?, _ label: String) -> Bool {
        guard let v else { return false }
        for s in v.subviews {
            if let b = s as? NSButton,
               (b.title == label || b.accessibilityIdentifier() == label) {
                b.performClick(nil); return true
            }
            if let sv = s as? NSScrollView, let d = sv.documentView,
               pressIn(d, label) { return true }
            if pressIn(s, label) { return true }
        }
        return false
    }
}
