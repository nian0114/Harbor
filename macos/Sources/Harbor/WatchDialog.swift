import AppKit
import CHarbor
import HarborKit

private enum WatchForm {
    static func field(_ text: String, input: NSView, textarea: Bool = false) -> NSView {
        formLabeledGroup(text, input: input, textarea: textarea)
    }
    static func toggle(_ title: String, _ subtitle: String, on: Bool,
                       id: String, separated: Bool = false, primary: Bool = false) -> (NSView, VSwitch) {
        let row = VFlippedStack()
        row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 10
        let labels = VFlippedStack()
        labels.orientation = .vertical; labels.alignment = .leading; labels.spacing = 2
        let titleLabel = CheckRowLabel(title, role: primary ? .boldTitle : .title)
        let subtitleLabel = CheckRowLabel(subtitle, role: .detail)
        labels.addArrangedSubview(titleLabel); labels.addArrangedSubview(subtitleLabel)
        for label in [titleLabel, subtitleLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true
        }
        let toggle = VSwitch(frame: .zero)
        toggle.setOn(on)
        toggle.setAccessibilityIdentifier(id); toggle.setAccessibilityLabel(title)
        toggle.translatesAutoresizingMaskIntoConstraints = false
        toggle.widthAnchor.constraint(equalToConstant: 38).isActive = true
        toggle.heightAnchor.constraint(equalToConstant: 22).isActive = true
        row.addArrangedSubview(labels); row.addArrangedSubview(toggle)
        labels.translatesAutoresizingMaskIntoConstraints = false
        labels.widthAnchor.constraint(equalTo: row.widthAnchor, constant: -48).isActive = true
        guard separated else { return (row, toggle) }
        let box = NSView()
        box.setAccessibilityIdentifier(id + "-row")
        row.translatesAutoresizingMaskIntoConstraints = false
        let line = NSView(); line.wantsLayer = true; line.layer?.hbBg = "rowLine"
        line.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(row); box.addSubview(line)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            row.topAnchor.constraint(equalTo: box.topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: line.topAnchor, constant: -7),
            line.heightAnchor.constraint(equalToConstant: 1),
            line.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            line.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])
        return (box, toggle)
    }
}

/// Session switches apply immediately; only valid rules replace saved rules.
final class WatchDialog: NSObject, NSTextViewDelegate, NSTextFieldDelegate {
    private static var live: [WatchDialog] = []
    private weak var leaf: TermTab?
    private weak var modal: HModal?
    private var rulesText: NSTextView!
    private var rulesErr: NSTextField!
    private var dndInput: NSTextField!
    private var idleInputs: [(NSTextField,String)] = []
    private var hostRules: NSTextView?
    private var hostRulesError: NSTextField?
    private var switchActions: [(VSwitch, (Bool) -> Void)] = []

    static func present(leaf: TermTab) {
        let dialog = WatchDialog(); dialog.leaf = leaf
        live.append(dialog); dialog.show()
    }
    private func release() { Self.live.removeAll { $0 === self } }
    private func toggle(_ title: String, _ subtitle: String, on: Bool, id: String,
                        primary: Bool = false, separated: Bool = false,
                        apply: @escaping (Bool) -> Void) -> NSView {
        let (row, control) = WatchForm.toggle(title, subtitle, on: on, id: id,
                                             separated: separated, primary: primary)
        control.target = self; control.action = #selector(swChanged(_:))
        switchActions.append((control, apply)); return row
    }
    @objc private func swChanged(_ control: VSwitch) {
        switchActions.first { $0.0 === control }?.1(control.isOn)
    }
    private func show() {
        guard let leaf, let parent = leaf.view.window else { release(); return }
        let host: String
        if let ssh = leaf as? SSHTab {
            host = ssh.hostDisplayName
        } else { host = L("本地") }
        let modal = HModal(title: L("会话监控 · ") + host, icon: "eye", iconSize: 13)
        self.modal = modal
        modal.permitsDismissal = { [weak modal] _ in modal?.window?.attachedSheet == nil }
        modal.addBody(toggle(L("启用会话监控"),
            L("完成或等待人工处理 → 标签页角标 + 通知中心 + 系统通知"),
            on: leaf.watchOn, id: "watch-enabled", primary: true) { [weak self, weak leaf] on in
                leaf?.watchOn = on; leaf?.applyWatch(); self?.refreshEye()
            })
        modal.addBody(toggle(L("聚焦本标签页时免打扰"), L("仅更新角标，不弹系统通知"),
            on: WatchSettings.bool_("watch_focus_dnd", true), id: "watch-focus-dnd", primary: true) { on in
                WatchSettings.save("watch_focus_dnd", bool: on)
            })
        let signals = VFlippedStack()
        signals.orientation = .vertical; signals.alignment = .leading; signals.spacing = 0
        let rows: [(UInt32, String, String)] = [
            (WatchCtl.SIG_EOF, L("会话/进程结束（EOF）"), L("最强信号")),
            (WatchCtl.SIG_RULES, L("AI CLI 输出预设"), L("Claude Code / Codex / aider / 编译 / pytest / 下载等")),
            (WatchCtl.SIG_INPUT, L("等待人工处理"), L("Codex 请求批准操作或等待回答问题时提醒")),
            (WatchCtl.SIG_OSC133, L("OSC 133 shell 集成"), L("含退出码，可区分成败")),
            (WatchCtl.SIG_IDLE, L("空闲启发式"), L("达到配置的持续输出和静默时长后提醒，置信度低")),
            (WatchCtl.SIG_TERMNOTIFY, L("终端通知（BEL · OSC 9/777）"), L("应用主动请求的通知")),
        ]
        for (bit, title, subtitle) in rows {
            let row = toggle(title, subtitle, on: leaf.watchSignals & bit != 0,
                             id: "watch-signal-\(bit)", separated: true) { [weak self, weak leaf] on in
                guard let leaf else { return }
                if on { leaf.watchSignals |= bit } else { leaf.watchSignals &= ~bit }
                leaf.applyWatch(); self?.refreshEye()
            }
            signals.addArrangedSubview(row); row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalTo: signals.widthAnchor).isActive = true
        }
        modal.addBody(modalSectionLabel(L("提醒信号（任一命中即提醒）")))
        modal.addBody(signals)
        let advanced = ModalAdvancedSection(L("高级 · 自定义正则规则"), id: "watch-advanced")
        modal.addBody(advanced)
        let policy = vWrappedLabel(WatchCtl.defaultPolicyDescription,
            font: .systemFont(ofSize: 11.5), token: "text3")
        policy.setAccessibilityIdentifier("watch-default-policy"); advanced.addBody(policy)
        for (key,title,fallback) in [("watch_idle_n",L("空闲兜底：最少持续输出（秒）"),10),
                                    ("watch_idle_m",L("空闲兜底：最少静默（秒）"),5)] {
            let input = NSTextField(string:String(WatchSettings.int(key,Int64(fallback))))
            input.delegate = self; input.setAccessibilityIdentifier(key); input.setAccessibilityLabel(title)
            idleInputs.append((input,key)); advanced.addBody(WatchForm.field(title,input:formField(input)))
        }
        advanced.addBody(toggle(L("提示音"),L("命中完成信号时播放提示音"),
            on:WatchSettings.bool_("watch_sound",false),id:"watch-sound") { on in
                WatchSettings.save("watch_sound",bool:on)
            })

        rulesText = NSTextView(); rulesText.delegate = self
        rulesText.setAccessibilityIdentifier("watch-rules")
        rulesText.setAccessibilityLabel(L("自定义规则（正则，命中后需安静片刻确认）"))
        rulesText.string = WatchSettings.strv("watch_rules").joined(separator: "\n")
        advanced.addBody(WatchForm.field(L("自定义规则（正则，命中后需安静片刻确认）"),
            input: WatchTextEditor.rulesSurface(editor: rulesText), textarea: true))
        advanced.addBody(vWrappedLabel(L("每行一条：name: 正则 = 成功 · !name: 正则 = 失败 · " + "# 开头为注释"),
            font: .systemFont(ofSize: 11.5), token: "text3"))
        rulesErr = vWrappedLabel("", font: .systemFont(ofSize: 11.5), token: "red")
        rulesErr.setAccessibilityIdentifier("watch-rules-error"); rulesErr.isHidden = true
        advanced.addBody(rulesErr)
        if let id = leaf.wsHostId, let object = Vault.shared.get(id) {
            defer { hb_obj_free(object) }
            let editor = NSTextView(); editor.delegate = self
            editor.setAccessibilityIdentifier("watch-host-rules")
            var values: UnsafeMutablePointer<UnsafePointer<CChar>?>?
            let count = hb_obj_get_strv(object,"watch_rules",&values)
            editor.string = (0..<count).compactMap { values?[$0]?.str }.joined(separator:"\n"); free(values)
            hostRules = editor
            advanced.addBody(WatchForm.field(L("仅此主机的规则"),input:WatchTextEditor.rulesSurface(editor:editor),textarea:true))
            let error = vWrappedLabel("",font:.systemFont(ofSize:11.5),token:"red")
            error.isHidden = true; hostRulesError = error; advanced.addBody(error)
        }
        advanced.addBody(toggle(L("通知正文仅显示主机名"), L("隐藏命令与输出内容，防敏感外显"),
            on: WatchSettings.str("notify_body") == "host", id: "watch-host-only") { on in
                WatchSettings.save("notify_body", str: on ? "host" : "full")
            })
        dndInput = NSTextField(); dndInput.delegate = self
        dndInput.stringValue = WatchSettings.str("watch_dnd") ?? ""
        dndInput.setAccessibilityIdentifier("watch-dnd"); dndInput.setAccessibilityLabel(L("免打扰时段"))
        let dndSurface = formField(dndInput, placeholder: "22:00-08:00")
        dndInput.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        advanced.addBody(WatchForm.field(L("免打扰时段"), input: dndSurface))
        advanced.addBody(vWrappedLabel(L("HH:MM-HH:MM · 空=关"), font: .systemFont(ofSize: 11.5), token: "text3"))
        let installer = HBtn(L("安装 shell 集成…"), style: .gray)
        installer.setAccessibilityIdentifier("watch-installer")
        installer.onTap = { [weak self] in self?.openInstaller() }
        installer.constrainToContent(minimumWidth: 180)
        let installerRow = NSStackView(views: [installer, NSView()])
        installerRow.orientation = .horizontal; advanced.addBody(installerRow)
        let tester = modal.addFootBtn(L("规则测试器"), id: "watch-rule-tester") { [weak self] in self?.openTester() }
        modal.moveFooterActionToLeading(tester)
        let done = modal.addFootBtn(L("完成"), style: .primary, accept: true, id: "watch-done")
        done.keyEquivalentModifierMask = .command
        done.toolTip = L("完成") + " (⌘↩)"
        modal.present(kind: "watch", in: parent) { [weak self] _ in
            self?.saveIdleInputs(); self?.saveDnd(); self?.release()
        }
        // The DND field is the only single-line input. Do not let the generic
        // first-field focus scroll past all the monitoring switches on open.
        modal.window?.makeFirstResponder(switchActions.first?.0)
        if let scroll = modal.body.enclosingScrollView {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
    private func refreshEye() { leaf?.onChange?() }
    private func reflow() { (modal?.window as? ModalWindow)?.refit() }
    func textDidChange(_ notification: Notification) {
        if let text = notification.object as? NSTextView, text === hostRules {
            let (_,bad) = WatchRules.parseText(text.string)
            hostRulesError?.isHidden = bad == 0
            if bad != 0 { hostRulesError?.stringValue = String(format:L("第 %d 行规则无效，未保存"),bad); reflow(); return }
            guard let id = leaf?.wsHostId, let object = Vault.shared.get(id) else { return }
            defer { hb_obj_free(object) }
            guard !hb_obj_tombstone(object), hb_obj_type(object).str == "host" else { return }
            let lines = text.string.components(separatedBy:"\n").map { strdup($0) }
            defer { lines.forEach { free($0) } }
            hb_obj_set_strv(object,"watch_rules",lines.map { UnsafePointer($0) },lines.count)
            Vault.shared.put(object); reapplyWatch(hostID:id); reflow(); return
        }
        guard let text = notification.object as? NSTextView, text === rulesText else { return }
        let (_, bad) = WatchRules.parseText(text.string)
        if bad != 0 {
            rulesErr.stringValue = String(format: L("第 %d 行不是合法的 \"名称: 正则\"，或正则无法编译 —— " + "未保存"), bad)
            rulesErr.isHidden = false; reflow(); return
        }
        rulesErr.isHidden = true; reflow()
        WatchSettings.save("watch_rules", strv: text.string.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        reapplyWatch()
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        if let input = notification.object as? NSTextField,
           let (_,key) = idleInputs.first(where: { $0.0 === input }) {
            if saveIdle(input,key:key) { reapplyWatch() }; return
        }
        guard notification.object as? NSTextField === dndInput else { return }
        saveDnd()
    }
    @discardableResult private func saveIdle(_ input:NSTextField,key:String) -> Bool {
        let previous = WatchSettings.int(key,key == "watch_idle_n" ? 10 : 5)
        guard let value = Int64(input.stringValue),(1...86400).contains(value) else {
            input.stringValue = String(previous); NSSound.beep(); return false
        }
        guard value != previous else { return false }
        WatchSettings.save(key,int:value); return true
    }
    private func saveIdleInputs() {
        var changed = false
        for (input,key) in idleInputs { if saveIdle(input,key:key) { changed = true } }
        if changed { reapplyWatch() }
    }
    private func reapplyWatch(hostID:String? = nil) {
        let tabs = (NSApp.delegate as? App)?.mainWindows.flatMap(\.tabs) ?? []
        let leaves = tabs.flatMap { ($0 as? WsTab)?.ws.leavesList ?? [$0] } + [leaf].compactMap { $0 }
        var seen:Set<UUID> = []
        for target in leaves where seen.insert(target.id).inserted && (hostID == nil || target.wsHostId == hostID) {
            target.applyWatch()
        }
    }
    private func saveDnd() {
        guard let dndInput else { return }
        let text = dndInput.stringValue.trimmingCharacters(in: .whitespaces)
        if text != (WatchSettings.str("watch_dnd") ?? "") { WatchSettings.save("watch_dnd", str: text) }
    }
    private func openTester() {
        guard let leaf, modal?.window?.attachedSheet == nil else { return }
        WatchTester.present(leaf: leaf, signals: leaf.watchSignals, in: modal?.window)
    }
    private func openInstaller() {
        guard let leaf, modal?.window?.attachedSheet == nil else { return }
        WatchInstaller.present(leaf: leaf)
    }
}

/// Real rule engine preview; the monitor remains underneath with its draft.
final class WatchTester: NSObject {
    private static var live: [WatchTester] = []
    private weak var leaf: TermTab?
    private weak var parentWindow: NSWindow?
    private weak var modal: HModal?
    private var signals: UInt32 = 0
    private var textV: NSTextView!
    private var result: NSTextField!

    static func present(leaf: TermTab, signals: UInt32, in parent: NSWindow? = nil) {
        let tester = WatchTester(); tester.leaf = leaf; tester.signals = signals; tester.parentWindow = parent
        live.append(tester); tester.show()
    }
    private func show() {
        guard let parent = parentWindow ?? leaf?.view.window else { Self.live.removeAll { $0 === self }; return }
        let modal = HModal(title: L("规则测试器")); self.modal = modal
        modal.addBody(vWrappedLabel(L("粘贴一段终端输出样例，用当前信号与规则跑一遍引擎。"),
                                   font: .systemFont(ofSize: 13), token: "text2"))
        textV = NSTextView(); textV.setAccessibilityIdentifier("watch-rule-test-text")
        textV.setAccessibilityLabel(L("终端输出样例"))
        modal.addBody(WatchForm.field(L("终端输出样例"), input: WatchTextEditor.surface(editor: textV, height: 140), textarea: true))
        result = vWrappedLabel("", font: .monospacedSystemFont(ofSize: 12, weight: .regular), token: "text2")
        result.isSelectable = true; result.isHidden = true
        result.setAccessibilityIdentifier("watch-rule-test-result"); modal.addBody(result)
        modal.addFootBtn(L("关闭"), accept: false, id: "watch-rule-test-close")
        let run = modal.addFootBtn(L("测试"), style: .primary, id: "watch-rule-test-run") { [weak self] in self?.onRun() }
        run.keyEquivalent = "\r"; run.keyEquivalentModifierMask = .command
        run.toolTip = L("测试") + " (⌘↩)"
        modal.present(kind: "watch-rule-tester", in: parent) { [weak self] _ in
            if let self { Self.live.removeAll { $0 === self } }
        }
        modal.window?.makeFirstResponder(textV)
    }
    private func onRun() {
        guard let leaf, let cfg = WatchCtl.buildCfg(hostId: leaf.wsHostId, signals: signals) else { return }
        defer { WatchCtl.freeCfg(cfg) }
        var hit = hb_watch_hit()
        if hb_watch_test_text(cfg, textV.string, &hit) {
            defer { hb_watch_hit_clear(&hit) }
            let waiting = hit.signal == HB_WATCH_SIG_INPUT
            result.stringValue = String(format: L("命中：%@ (%@) — %@"),
                hit.rule?.str ?? "?", waiting ? L("等待人工处理") : hit.ok ? "ok" : "err", hit.line?.str ?? "")
            result.hbText = waiting ? "amber" : hit.ok ? "green" : "red"
        } else { result.stringValue = L("未命中"); result.hbText = "text2" }
        result.isHidden = false
        (modal?.window as? ModalWindow)?.refit()
    }
}

/// shell 集成安装器（对齐 on_installer/install_local/remote_cmd）：
///   Local → 写 ~/.config/harbor/shell/harbor.<sh> + rc 追加（$HOME 可覆）；
///   SSH  → 确认后 remote_cmd 写进会话。
final class WatchInstaller: NSObject {
    private static var live: [WatchInstaller] = []
    private weak var leaf: TermTab?
    private var popup: NSPopUpButton!
    private var preview: NSTextField!
    private var alert: NSAlert!
    private static let shells = ["bash", "zsh", "fish"]

    static func present(leaf: TermTab) {
        let i = WatchInstaller()
        i.leaf = leaf
        live.append(i)
        i.show()
    }
    /// rc 追加行（对齐 local_rc_line）。
    static func rcLine(_ shell: String) -> String {
        if shell == "fish" {
            return "test -r ~/.config/harbor/shell/harbor.fish; and " +
                   "source ~/.config/harbor/shell/harbor.fish" +
                   "  # Harbor shell integration"
        }
        return "[ -r ~/.config/harbor/shell/harbor.\(shell) ] && " +
               ". ~/.config/harbor/shell/harbor.\(shell)" +
               "  # Harbor shell integration"
    }
    /// rc 文件路径（$HOME 可覆 —— 测试指到 ZDOTDIR/HOME）。
    static func rcPath(_ shell: String) -> String {
        let home = ProcessInfo.processInfo.environment["HOME"]
                   ?? NSHomeDirectory()
        switch shell {
        case "fish":
            return "\(home)/.config/fish/conf.d/harbor.fish"
        case "zsh": return "\(home)/.zshrc"
        default:    return "\(home)/.bashrc"
        }
    }
    /// 远端安装命令（对齐 remote_cmd）。
    static func remoteCmd(_ shell: String) -> String {
        let script = hb_shell_integration_script(shell)
            .map { String(cString: $0) } ?? ""
        let sp = "~/.config/harbor/shell/harbor.\(shell)"
        var cmd = "mkdir -p ~/.config/harbor/shell && " +
                  "cat > \(sp) <<'HARBOR_SI_EOF'\n" +
                  script + "HARBOR_SI_EOF\n"
        if shell == "fish" {
            cmd += "mkdir -p ~/.config/fish/conf.d && printf '%s\\n' " +
                   "'\(rcLine("fish"))' " +
                   "> ~/.config/fish/conf.d/harbor.fish"
        } else {
            cmd += "grep -q 'Harbor shell integration' ~/.\(shell)rc " +
                   "2>/dev/null || " +
                   "echo '\(rcLine(shell))' >> ~/.\(shell)rc"
        }
        return cmd
    }
    /// 本地安装（对齐 install_local；尊重 $HOME → 测试可用临时 HOME）。
    @discardableResult
    static func installLocal(_ shell: String) -> (Bool, String?) {
        guard let script = hb_shell_integration_script(shell)
            .map({ String(cString: $0) }) else {
            return (false, L("不支持的 shell"))
        }
        let home = ProcessInfo.processInfo.environment["HOME"]
                   ?? NSHomeDirectory()
        let dir = "\(home)/.config/harbor/shell"
        do {
            try FileManager.default.createDirectory(
                atPath: dir, withIntermediateDirectories: true)
        } catch {
            return (false, L("无法创建 ") + dir)
        }
        let sp = "\(dir)/harbor.\(shell)"
        do {
            try script.write(toFile: sp, atomically: true,
                             encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o644], ofItemAtPath: sp)
        } catch {
            return (false, L("无法写入 ") + sp)
        }
        let rp = rcPath(shell)
        let rl = rcLine(shell)
        if shell == "fish" {
            let pd = (rp as NSString).deletingLastPathComponent
            try? FileManager.default.createDirectory(
                atPath: pd, withIntermediateDirectories: true)
            do {
                try (rl + "\n").write(toFile: rp, atomically: true,
                                      encoding: .utf8)
            } catch { return (false, L("无法写入 ") + rp) }
        } else {
            let old = (try? String(contentsOfFile: rp,
                                   encoding: .utf8)) ?? ""
            if !old.contains("Harbor shell integration") {
                do {
                    try (old + rl + "\n").write(
                        toFile: rp, atomically: true, encoding: .utf8)
                } catch { return (false, L("无法写入 ") + rp) }
            }
        }
        return (true, nil)
    }

    private func show() {
        let a = NSAlert()
        alert = a
        a.messageText = L("安装 shell 集成")
        a.informativeText = leaf?.isSSHLeaf == true
            ? L("OSC 133 标记让监控拿到精确的命令边界与退出码。" +
                "将在远端 shell rc 中注入集成脚本（需确认远端在提示符下）。")
            : L("OSC 133 标记让监控拿到精确的命令边界与退出码。" +
                "脚本写入 ~/.config/harbor/shell 并在 rc 中追加一行加载。")
        a.addButton(withTitle: L("安装"))
        a.addButton(withTitle: L("关闭"))
        let acc = NSView()
        acc.translatesAutoresizingMaskIntoConstraints = false
        popup = NSPopUpButton()
        popup.addItems(withTitles: WatchInstaller.shells)
        // 默认 shell：Local 取 $SHELL（macOS 默认 zsh）；SSH 固定 bash
        var sel = "bash"
        if leaf?.isSSHLeaf != true,
           let sh = ProcessInfo.processInfo.environment["SHELL"]?
            .split(separator: "/").last.map(String.init),
           WatchInstaller.shells.contains(sh) { sel = sh }
        popup.selectItem(withTitle: sel)
        popup.target = self
        popup.action = #selector(shellChanged)
        popup.setAccessibilityIdentifier("watch-inst-shell")
        preview = NSTextField(wrappingLabelWithString: "")
        preview.font = .monospacedSystemFont(ofSize: 10,
                                             weight: .regular)
        preview.hbText = "termDim"
        preview.isSelectable = true
        preview.setAccessibilityIdentifier("watch-inst-preview")
        acc.addSubview(popup); acc.addSubview(preview)
        popup.translatesAutoresizingMaskIntoConstraints = false
        preview.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            acc.widthAnchor.constraint(equalToConstant: 430),
            popup.leadingAnchor.constraint(equalTo: acc.leadingAnchor),
            popup.topAnchor.constraint(equalTo: acc.topAnchor),
            preview.leadingAnchor.constraint(equalTo: acc.leadingAnchor),
            preview.trailingAnchor.constraint(
                equalTo: acc.trailingAnchor),
            preview.topAnchor.constraint(equalTo: popup.bottomAnchor,
                                         constant: 8),
            preview.bottomAnchor.constraint(equalTo: acc.bottomAnchor),
        ])
        a.accessoryView = acc
        refreshPreview()
        // SSH 且无活会话 → 禁安装
        if leaf?.isSSHLeaf == true,
           !(leaf?.session?.alive ?? false) {
            a.buttons.first?.isEnabled = false
        }
        DialogRegistry.shared.present(alert: a, kind: "watch-install",
                                      in: leaf?.view.window
                                          as? MainWindow)
        { [weak self] ok in
            defer {
                if let s = self {
                    WatchInstaller.live.removeAll { $0 === s }
                }
            }
            guard ok, let self, let leaf = self.leaf else { return }
            self.install(leaf)
        }
    }
    private var shell: String {
        popup?.titleOfSelectedItem ?? "zsh"
    }
    @objc private func shellChanged() { refreshPreview() }
    private func refreshPreview() {
        if leaf?.isSSHLeaf == true {
            preview.stringValue =
                L("远端将执行：\n") + WatchInstaller.remoteCmd(shell)
        } else {
            preview.stringValue = String(format:
                L("将写入 %@ 并向 %@ 追加：\n%@"),
                "~/.config/harbor/shell/harbor.\(shell)",
                WatchInstaller.rcPath(shell),
                WatchInstaller.rcLine(shell))
        }
    }
    private func install(_ leaf: TermTab) {
        if leaf.isSSHLeaf {
            // SSH：先显式确认再把命令写进会话（对齐 on_inst_run）
            let cmd = WatchInstaller.remoteCmd(shell)
            let a = NSAlert()
            a.messageText = L("安装 shell 集成")
            a.informativeText = L("将在远端执行以下命令，" +
                                  "请确认远端处于 shell 提示符：\n\n") +
                              cmd
            a.addButton(withTitle: L("执行"))
            a.addButton(withTitle: L("取消"))
            DialogRegistry.shared.present(alert: a, kind: "inst-confirm",
                in: leaf.view.window as? MainWindow) { ok in
                guard ok, let s = leaf.session, s.alive else { return }
                let nl = cmd + "\n"
                nl.withCString { hb_session_write(s.sess, $0, nl.utf8.count) }
            }
        } else {
            let (ok, err) = WatchInstaller.installLocal(shell)
            if !ok {
                let a = NSAlert()
                a.messageText = L("安装失败")
                a.informativeText = err ?? ""
                DialogRegistry.shared.present(alert: a, kind: "inst-err",
                    in: leaf.view.window as? MainWindow) { _ in }
            }
        }
    }
}
