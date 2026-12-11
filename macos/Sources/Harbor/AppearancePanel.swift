import AppKit
import CHarbor
import HarborKit

/// The inline marker's CSS padding starts inside its one-point border.
private final class AppearanceBetaBadge: NSView {
    private let label = vLabel("BETA")
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer = true; layer?.cornerRadius = 4
        layer?.borderWidth = 1; layer?.hbBorder = "line"
        label.font = .systemFont(ofSize:9.5); label.hbText = "text3"; label.alignment = .center
        addSubview(label)
    }
    required init?(coder:NSCoder) { nil }
    override var intrinsicContentSize:NSSize {
        let font = label.font!
        let lineHeight = font.ascender.rounded()+(-font.descender).rounded()
        return NSSize(width:label.attributedStringValue.size().width+12,height:lineHeight+4)
    }
    override func layout() {
        super.layout()
        layoutSingleLineField(label,in:bounds.insetBy(dx:6,dy:2))
        // Give the native cell its own drawing padding without adding that
        // padding to the visual border box or truncating the final letters.
        let textWidth = label.attributedStringValue.size().width
        let cellWidth = label.cell?.cellSize.width ?? textWidth
        let cellPadding = max(0,cellWidth-textWidth)
        let width = max(ceil(cellWidth),ceil(max(0,bounds.width-12)+cellPadding))
        label.frame.origin.x = (bounds.width-width)/2
        label.frame.size.width = width
    }
}

// ---------- 外观与终端 设置页 ----------
final class AppearancePanel: NSView, NSTextFieldDelegate {
    override var isFlipped: Bool { true }
    private let v = Vault.shared
    private let terminal = TerminalView(preview: true)
    private let previewWrap = NSView()
    private let previewBar = NSView()
    private let previewStatus = NSView()
    private let previewStatusLine = NSView()
    private let previewTitleL = NSTextField(labelWithString: "ssh nian@10.88.2.11")
    private let previewWatchBtn = TBtn(L("监控 开"), icon: "eye")
    private let previewBarLine = NSView()
    private let previewStatusL = NSTextField(labelWithString: "● " + L("已连接"))
    private let previewTermL = NSTextField(labelWithString: "xterm-256color")
    private let previewScrollL = NSTextField(labelWithString: L("回滚 10,000 行"))
    private let settings = AppearanceSettingsView()
    private let fontSize = appearanceSlider(value: 13, min: 10, max: 20)
    private let lineHeight = appearanceSlider(value: 1.5, min: 1.2, max: 2)
    private let sizeLabel = vLabel("")
    private let heightLabel = vLabel("")
    private let tabMode = NSPopUpButton()
    private let autoSw = VSwitch(frame: .zero)
    private let osc52Sw = VSwitch(frame: .zero)
    private let ligaturesSw = VSwitch(frame:.zero)
    private let closeSSHSw = VSwitch(frame:.zero)
    private let opacitySlider=appearanceSlider(value:1,min:0.4,max:1)
    private let opacityLabel=vLabel("")
    private var themes: [NSButton] = []
    private var appThemes:[AppearanceAppThemeButton] = []
    private var uiThemeControl:NSPopUpButton?
    private var fontControl:NSPopUpButton?
    private var appThemeObserver:NSObjectProtocol?
    var onChange: (() -> Void)?
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.hbBg = "content"
        buildLayout()
        appThemeObserver=NotificationCenter.default.addObserver(forName:.init("hb.app.theme"),object:nil,queue:.main) { [weak self] _ in self?.refreshPreview() }
    }

    private func buildLayout() {
        let scroll = NSScrollView(frame: bounds)
        scroll.setAccessibilityIdentifier("appearance-scroll")
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        addSubview(scroll)
        let content = VFlippedStack()
        content.orientation = .vertical
        content.alignment = .centerX
        content.spacing = 14
        content.edgeInsets = NSEdgeInsets(top: 14, left: 18, bottom: 20, right: 18)
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = content
        content.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true

        let appPanel = VPanel()
        appPanel.append(vPanelTitle(L("软件外观主题"),icon:"palette"))
        appPanel.append(vPanelSubtitle(L("作用于整个应用界面，与终端配色独立，经 E2EE 同步。")))
        appThemes = AppTheme.all.map { skin in
            let button=AppearanceAppThemeButton(skin:skin);button.target=self;button.action=#selector(selectAppTheme(_:));return button
        }
        appPanel.append(AppearanceAppThemeGrid(buttons:appThemes))
        appPanel.translatesAutoresizingMaskIntoConstraints=false; content.addArrangedSubview(appPanel)
        appPanel.widthAnchor.constraint(equalTo:content.widthAnchor,constant:-36).isActive=true

        let choices = VPanel()
        choices.append(vPanelTitle(L("终端主题"), icon: "palette"))
        let csub = vPanelSubtitle(L("实时应用到所有会话与分屏，经 E2EE 同步到其它设备。"))
        choices.append(csub)
        themes = TermTheme.all.enumerated().map { index, theme in
            let button = AppearanceThemeButton(theme: theme)
            button.tag = index
            button.target = self
            button.action = #selector(selectTheme)
            return button
        }
        for pair in stride(from: 0, to: themes.count, by: 2) {
            let row = AppearanceThemeRow(buttons: Array(themes[pair..<min(pair + 2, themes.count)]))
            choices.append(row)
        }
        let tabLabel = makeFormLabel(L("标签栏显示"))
        tabMode.addItems(withTitles: [L("始终精简"), L("按需精简"), L("保持展开")])
        tabMode.setAccessibilityIdentifier("appearance-tab-mode")
        tabMode.target = self; tabMode.action = #selector(changeTabMode)
        tabMode.translatesAutoresizingMaskIntoConstraints = false
        tabMode.selectItem(at: TabDisplayMode.allCases.firstIndex(of: TabDisplayMode(setting: v.setting("tab_mode"))) ?? 1)
        let tabField = formLabeledGroup(caption: tabLabel, input: formField(tabMode))
        let tabHint = vWrappedLabel(L("Vault / SFTP 在多标签时始终缩为图标，其余标签按此策略显示。"),
            font: .systemFont(ofSize: 14), token: "text")
        tabHint.attributedStringValue = vSystemText(tabHint.stringValue, font: .systemFont(ofSize: 14),
            fallbackFont: NSFont(name: "PingFangSC-Regular", size: 14) ?? .systemFont(ofSize: 14))
        tabHint.usesGrayscaleText = true
        tabHint.setAccessibilityIdentifier("appearance-tab-mode-hint")
        tabMode.setAccessibilityHelp(tabHint.stringValue)
        let tabGroup = VFlippedStack()
        tabGroup.orientation = .vertical; tabGroup.alignment = .leading; tabGroup.spacing = 6
        for view in [tabField, tabHint] {
            view.translatesAutoresizingMaskIntoConstraints = false
            tabGroup.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: tabGroup.widthAnchor).isActive = true
        }
        choices.append(tabGroup)
        fontSize.numberOfTickMarks = 11
        fontSize.allowsTickMarkValuesOnly = true
        lineHeight.numberOfTickMarks = 9
        lineHeight.allowsTickMarkValuesOnly = true
        fontSize.setAccessibilityIdentifier("appearance-font-size")
        lineHeight.setAccessibilityIdentifier("appearance-line-height")
        sizeLabel.font = .monospacedSystemFont(ofSize: 12.5, weight: .bold)
        sizeLabel.hbText = "blue"
        heightLabel.font = .monospacedSystemFont(ofSize: 12.5, weight: .bold)
        heightLabel.hbText = "blue"
        for (title, value, slider) in [(L("字号"), sizeLabel, fontSize),
                                       (L("行距"), heightLabel, lineHeight)] {
            let tl = vLabel(title, head: true)
            tl.font = .systemFont(ofSize: 12.5, weight: .semibold)
            tl.hbText = "text2"
            let row = NSStackView(views: [tl, NSView(), value])
            row.spacing = 8
            if let previous = choices.arrangedSubviews.last { choices.setCustomSpacing(14, after: previous) }
            choices.append(row)
            choices.setCustomSpacing(8, after: row)
            slider.isContinuous = true
            slider.target = self
            slider.action = #selector(changeMetric)
            slider.setAccessibilityLabel(title)
            choices.append(slider)
        }
        let autoRow = NSView()
        let autoTxt = NSStackView()
        autoTxt.orientation = .vertical; autoTxt.spacing = 2; autoTxt.alignment = .leading
        autoTxt.translatesAutoresizingMaskIntoConstraints = false
        let autoTitle = CheckRowLabel(L("自动补全"), role: .title)
        let beta = AppearanceBetaBadge()
        let titleRow = NSStackView(views: [autoTitle, beta]); titleRow.spacing = 6
        titleRow.alignment = .centerY
        let autoSub = CheckRowLabel(L("历史与 PATH 命令建议；Tab / → 接受，Esc 隐藏。远端 PATH 在连接时加载"), role: .detail)
        autoTxt.setClippingResistancePriority(.defaultLow, for: .horizontal)
        autoTxt.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        autoTxt.setContentHuggingPriority(.defaultLow, for: .horizontal)
        autoTxt.addArrangedSubview(titleRow); autoTxt.addArrangedSubview(autoSub)
        autoSub.widthAnchor.constraint(equalTo: autoTxt.widthAnchor).isActive = true
        autoSw.isOn = v.settingsBool("autocomplete", false)
        autoSw.setAccessibilityIdentifier("appearance-autocomplete")
        autoSw.target = self; autoSw.action = #selector(toggleAuto)
        autoSw.translatesAutoresizingMaskIntoConstraints = false
        autoSw.widthAnchor.constraint(equalToConstant: 38).isActive = true
        autoSw.heightAnchor.constraint(equalToConstant: 22).isActive = true
        autoRow.addSubview(autoTxt); autoRow.addSubview(autoSw)
        NSLayoutConstraint.activate([
            autoTxt.leadingAnchor.constraint(equalTo: autoRow.leadingAnchor),
            autoTxt.topAnchor.constraint(equalTo: autoRow.topAnchor),
            autoTxt.bottomAnchor.constraint(equalTo: autoRow.bottomAnchor),
            autoTxt.trailingAnchor.constraint(equalTo: autoSw.leadingAnchor, constant: -10),
            autoSw.trailingAnchor.constraint(equalTo: autoRow.trailingAnchor),
            autoSw.centerYAnchor.constraint(equalTo: autoRow.centerYAnchor),
        ])
        choices.setCustomSpacing(16, after: lineHeight)
        choices.append(autoRow)
        choices.setCustomSpacing(16, after: autoRow)

        osc52Sw.isOn = v.settingsBool("osc52",false)
        osc52Sw.target = self;osc52Sw.action = #selector(toggleOSC52)
        osc52Sw.setAccessibilityIdentifier("appearance-osc52")
        let clipboardRow=terminalToggle(L("允许终端复制到剪贴板"),
            subtitle:L("OSC 52：允许已连接的本地或 SSH 会话写入剪贴板，不允许读取。默认关闭。"),toggle:osc52Sw)
        choices.append(clipboardRow);choices.setCustomSpacing(16,after:clipboardRow)

        ligaturesSw.isOn=v.settingsBool("ligatures",false)
        ligaturesSw.target=self;ligaturesSw.action=#selector(toggleLigatures)
        ligaturesSw.setAccessibilityIdentifier("appearance-ligatures")
        let ligatureRow=terminalToggle(L("字体连字"),subtitle:L("使用支持连字的等宽字体；字符列、光标和选择范围保持不变。"),toggle:ligaturesSw)
        choices.append(ligatureRow);choices.setCustomSpacing(16,after:ligatureRow)
        closeSSHSw.isOn=v.settingsBool("ssh_close_on_exit",true)
        closeSSHSw.target=self;closeSSHSw.action=#selector(toggleSSHClose)
        closeSSHSw.setAccessibilityIdentifier("appearance-ssh-close-on-exit")
        let closeSSHRow=terminalToggle(L("SSH 正常退出后关闭标签页"),
            subtitle:L("logout、exit 或 Ctrl-D 结束会话后自动关闭；分屏仅关闭对应窗格。关闭此选项可保留结束页面。"),toggle:closeSSHSw)
        choices.append(closeSSHRow);choices.setCustomSpacing(16,after:closeSSHRow)
        opacitySlider.isContinuous=true;opacitySlider.target=self;opacitySlider.action=#selector(changeOpacity)
        opacitySlider.setAccessibilityIdentifier("appearance-opacity")
        opacitySlider.setAccessibilityLabel(L("终端背景不透明度"))
        opacityLabel.font = .monospacedSystemFont(ofSize:12.5,weight:.bold);opacityLabel.hbText="blue"
        choices.append(NSStackView(views:[vLabel(L("终端背景不透明度"),head:true),NSView(),opacityLabel]))
        choices.append(opacitySlider)
        choices.append(vWrappedLabel(L("仅调整终端背景，不降低文字、工具栏和应用页面的清晰度。"),font:.systemFont(ofSize:12),token:"text3"))

        let reset = HBtn(L("恢复默认"), sm: true, icon: "refresh")
        reset.constrainToContent()
        reset.setAccessibilityIdentifier("appearance-reset")
        reset.onTap = { [weak self] in
            guard let self else { return }
            guard TerminalPreferences.reset(in: self.v.vault) else {
                OperationFeedback.show(SftpToast(text: L("恢复默认失败，请重试"), kind: .err), from: self)
                return
            }
            (NSApp.delegate as? App)?.applyTheme()
            self.refreshPreview()
            self.onChange?()
            OperationFeedback.show(SftpToast(text: L("外观已恢复默认")), from: self)
        }
        choices.append(NSStackView(views: [reset, NSView()]))

        let preview = VPanel()
        preview.append(vPanelTitle(L("实时预览"), icon: "terminal"))
        let psub = vPanelSubtitle(L("拖动左侧滑杆 / 切换主题，立即生效。"))
        preview.append(psub)

        previewWrap.wantsLayer = true
        previewWrap.layer?.cornerRadius = 11
        previewWrap.layer?.borderWidth = 1
        previewWrap.layer?.hbBorder = "line"
        previewWrap.layer?.masksToBounds = true
        previewBar.wantsLayer = true
        let uico = NSImageView(image: hbIcon("ubuntu", size: 16, tint: Theme.ubuntu.color))
        previewTitleL.font = .systemFont(ofSize: 12.5)
        previewWatchBtn.mode = .on
        previewWatchBtn.setAccessibilityIdentifier("appearance-preview-watch")
        previewBarLine.wantsLayer = true
        previewBarLine.translatesAutoresizingMaskIntoConstraints = false
        previewBar.addSubview(previewBarLine)
        NSLayoutConstraint.activate([
            previewBarLine.leadingAnchor.constraint(equalTo: previewBar.leadingAnchor),
            previewBarLine.trailingAnchor.constraint(equalTo: previewBar.trailingAnchor),
            previewBarLine.bottomAnchor.constraint(equalTo: previewBar.bottomAnchor),
            previewBarLine.heightAnchor.constraint(equalToConstant: 1),
        ])
        let barRow = NSStackView(views: [uico, previewTitleL, NSView(), previewWatchBtn])
        barRow.spacing = 8; barRow.alignment = .centerY
        barRow.setClippingResistancePriority(.defaultLow, for: .horizontal)
        previewTitleL.lineBreakMode = .byTruncatingTail
        previewTitleL.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        barRow.translatesAutoresizingMaskIntoConstraints = false
        previewBar.addSubview(barRow)
        NSLayoutConstraint.activate([
            barRow.leadingAnchor.constraint(equalTo: previewBar.leadingAnchor, constant: 14),
            barRow.trailingAnchor.constraint(equalTo: previewBar.trailingAnchor, constant: -14),
            barRow.topAnchor.constraint(equalTo: previewBar.topAnchor, constant: 8),
            barRow.bottomAnchor.constraint(equalTo: previewBar.bottomAnchor, constant: -9),
        ])

        previewStatus.wantsLayer = true
        previewStatusLine.wantsLayer = true
        previewStatusLine.translatesAutoresizingMaskIntoConstraints = false
        previewStatus.addSubview(previewStatusLine)
        previewStatusL.font = .systemFont(ofSize: 11.5)
        previewTermL.font = .systemFont(ofSize: 11.5)
        previewScrollL.font = .systemFont(ofSize: 11.5)
        let stRow = NSStackView(views: [previewStatusL, previewTermL, NSView(), previewScrollL])
        stRow.spacing = 14; stRow.alignment = .centerY
        stRow.setClippingResistancePriority(.defaultLow, for: .horizontal)
        previewScrollL.lineBreakMode = .byTruncatingTail
        previewScrollL.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stRow.translatesAutoresizingMaskIntoConstraints = false
        previewStatus.addSubview(stRow)
        NSLayoutConstraint.activate([
            previewStatusLine.leadingAnchor.constraint(equalTo: previewStatus.leadingAnchor),
            previewStatusLine.trailingAnchor.constraint(equalTo: previewStatus.trailingAnchor),
            previewStatusLine.topAnchor.constraint(equalTo: previewStatus.topAnchor),
            previewStatusLine.heightAnchor.constraint(equalToConstant: 1),
            stRow.leadingAnchor.constraint(equalTo: previewStatus.leadingAnchor, constant: 14),
            stRow.trailingAnchor.constraint(equalTo: previewStatus.trailingAnchor, constant: -14),
            stRow.topAnchor.constraint(equalTo: previewStatus.topAnchor, constant: 6),
            stRow.bottomAnchor.constraint(equalTo: previewStatus.bottomAnchor, constant: -5),
        ])

        previewWrap.setAccessibilityIdentifier("appearance-preview")
        previewWrap.heightAnchor.constraint(equalToConstant: 300).isActive = true
        previewBar.heightAnchor.constraint(equalToConstant: previewWatchBtn.intrinsicContentSize.height + 17).isActive = true
        previewStatus.heightAnchor.constraint(equalToConstant: Workspace.statusBarHeight).isActive = true
        terminal.setAccessibilityLabel(L("实时预览"))
        terminal.onSizeChange = { [weak self] _, _ in self?.refreshPreviewGrid() }
        terminal.onThemeChange = { [weak self] in self?.refreshPreviewGrid() }
        let pstack = VFlippedStack(views: [previewBar, terminal, previewStatus])
        pstack.orientation = .vertical; pstack.spacing = 0; pstack.distribution = .fill
        pstack.translatesAutoresizingMaskIntoConstraints = false
        previewWrap.addSubview(pstack)
        NSLayoutConstraint.activate([
            pstack.leadingAnchor.constraint(equalTo: previewWrap.leadingAnchor),
            pstack.trailingAnchor.constraint(equalTo: previewWrap.trailingAnchor),
            pstack.topAnchor.constraint(equalTo: previewWrap.topAnchor),
            pstack.bottomAnchor.constraint(equalTo: previewWrap.bottomAnchor),
            previewBar.widthAnchor.constraint(equalTo: pstack.widthAnchor),
            terminal.widthAnchor.constraint(equalTo: pstack.widthAnchor),
            previewStatus.widthAnchor.constraint(equalTo: pstack.widthAnchor),
        ])
        preview.append(previewWrap)
        preview.append(vHintBox(L("应用皮肤与终端配色会端到端加密同步；字体、字号和行距仅保存在本机。")))
        // CSS .set-grid uses align-items:start. Keep each panel around its
        // content instead of stretching the short preview to the theme list.
        choices.setHuggingPriority(.defaultHigh, for: .vertical)
        preview.setHuggingPriority(.defaultHigh, for: .vertical)
        let panels = VPanelColumns(left: choices, right: preview)
        let more = VPanel()
        more.append(vPanelTitle(L("外观与终端"), icon: "palette"))
        buildSettings()
        more.append(settings)
        for section in [panels, more] {
            section.translatesAutoresizingMaskIntoConstraints = false
            content.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -36).isActive = true
        }
        refreshPreview()
    }

    private func refreshPreviewGrid() {
        guard terminal.rows() > 0, terminal.cols() > 0 else { return }
        if let previous = terminal.extVt { terminal.extVt = nil; hb_vt_free(previous) }
        guard let vt = hb_vt_new(Int32(terminal.rows()), Int32(terminal.cols()), 100) else { return }
        // These are application-owned semantic samples. SGR2 remains ANSI
        // faint in real shells, rather than an alias for the theme's dim role.
        let dim = terminal.theme.dim
        let dimSGR = "\u{1b}[38;2;\(Int((dim.r*255).rounded()));\(Int((dim.g*255).rounded()));\(Int((dim.b*255).rounded()))m"
        let sample = dimSGR + "Welcome to Ubuntu 24.04.4 LTS (GNU/Linux 7.0.0 x86_64)\u{1b}[0m\r\n"
            + "\u{1b}[32mnian@10.88.2.11:~$ \u{1b}[97mai-task\u{1b}[0m\r\n"
            + "projects/  deploy/  src/server.c  docker-compose.yml\r\n"
            + dimSGR + "⠸ Applying edits to src/server.c · 128 tests passed\u{1b}[0m\r\n"
            + "\u{1b}[32m✔ Task completed — 3 files changed, tests green. (6.1s)\u{1b}[0m\r\n"
            + "Unicode: \u{4e2d}\u{6587} / \u{65e5}\u{672c}\u{8a9e} / \u{d55c}\u{ad6d}\u{c5b4} / e\u{301} 🙂\r\n"
            + "\u{1b}[32mnian@10.88.2.11:~$ \u{1b}[0m\u{1b}[1 q"
        sample.withCString { hb_vt_feed(vt, $0, sample.utf8.count) }
        terminal.extVt = vt
        terminal.poke()
    }

    deinit {
        if let appThemeObserver { NotificationCenter.default.removeObserver(appThemeObserver) }
        if let vt = terminal.extVt {
            terminal.extVt = nil
            hb_vt_free(vt)
        }
    }

    @objc private func selectAppTheme(_ sender:AppearanceAppThemeButton) {
        let mode:Theme.Mode = sender.skin.isDark ? .dark : .light
        guard TerminalPreferences.setAppTheme(sender.skin.id,mode:mode,in:v.vault) else {
            OperationFeedback.show(SftpToast(text:L("保存外观失败，请重试"),kind:.err),from:self);refreshPreview();return
        }
        (NSApp.delegate as? App)?.applyTheme();refreshPreview();onChange?()
    }
    private func refreshPreview() {
        let mode=Theme.Mode(rawValue:v.setting("ui_theme") ?? "light") ?? .light
        let skin=AppTheme.for(v.setting("app_theme"))
        let selected=mode == .system ? (Theme.resolvedAppTheme ?? skin) : skin.variant(dark:mode == .dark)
        for button in appThemes { button.state=button.skin.id == selected.id ? .on : .off }
        uiThemeControl?.selectItem(at:[Theme.Mode.light,.dark,.system].firstIndex(of:mode) ?? 0)
        tabMode.selectItem(at: TabDisplayMode.allCases.firstIndex(of: TabDisplayMode(setting: v.setting("tab_mode"))) ?? 1)
        let theme = TermTheme.for(v.setting("theme"))
        let preferences = TerminalPreferences(setting: v.setting)
        fontControl?.selectItem(at:fontControl?.itemArray.firstIndex { $0.representedObject as? String == preferences.fontName } ?? 0)
        terminal.fontName = preferences.fontName
        terminal.fontSize = preferences.fontSize
        terminal.lineHeight = preferences.lineHeight
        terminal.cursorStyle = 1
        terminal.theme = theme
        terminal.ligatures=v.settingsBool("ligatures",false)
        terminal.backgroundOpacity=preferences.opacity
        previewBar.layer?.backgroundColor = theme.bar.color.cgColor
        previewStatus.layer?.backgroundColor = theme.bar.color.cgColor
        previewStatusLine.layer?.backgroundColor = theme.line.color.cgColor
        previewTitleL.textColor = theme.title.color
        previewTermL.textColor = theme.muted.color
        previewScrollL.textColor = theme.muted.color
        previewStatusL.textColor = theme.cursor.color
        previewBarLine.layer?.backgroundColor = theme.line.color.cgColor
        previewWatchBtn.applyTheme(theme)
        autoSw.isOn = v.settingsBool("autocomplete", false)
        fontSize.doubleValue = Double(terminal.fontSize)
        osc52Sw.isOn = v.settingsBool("osc52",false)
        ligaturesSw.isOn=v.settingsBool("ligatures",false)
        opacitySlider.doubleValue=Double(preferences.opacity)
        opacityLabel.stringValue=String(format:"%.0f%%",Double(preferences.opacity)*100)
        lineHeight.doubleValue = Double(terminal.lineHeight)
        sizeLabel.stringValue = String(format: "%g px", Double(terminal.fontSize))
        heightLabel.stringValue = String(format: "%.1f", Double(terminal.lineHeight))
        heightLabel.toolTip = String(format: "%g", Double(terminal.lineHeight))
        for (button, choice) in zip(themes, TermTheme.all) {
            (button as? AppearanceThemeButton)?.previewFontName = preferences.fontName
            button.state = theme.id == choice.id ? .on : .off
            button.needsDisplay = true
        }
    }

    private func terminalToggle(_ title:String,subtitle:String,toggle:VSwitch) -> NSView {
        let labels=VFlippedStack()
        labels.orientation = .vertical;labels.alignment = .leading;labels.spacing=2
        labels.translatesAutoresizingMaskIntoConstraints=false
        let caption=CheckRowLabel(title,role:.title),detail=CheckRowLabel(subtitle,role:.detail)
        labels.addArrangedSubview(caption);labels.addArrangedSubview(detail)
        detail.widthAnchor.constraint(equalTo:labels.widthAnchor).isActive=true
        labels.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        toggle.translatesAutoresizingMaskIntoConstraints=false
        NSLayoutConstraint.activate([toggle.widthAnchor.constraint(equalToConstant:38),toggle.heightAnchor.constraint(equalToConstant:22)])
        // Match the autocomplete row: text fills the available width and the
        // switch stays on the panel's trailing edge, independent of wrapping.
        let row=NSView()
        row.addSubview(labels);row.addSubview(toggle)
        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo:row.leadingAnchor),
            labels.topAnchor.constraint(equalTo:row.topAnchor),
            labels.bottomAnchor.constraint(equalTo:row.bottomAnchor),
            labels.trailingAnchor.constraint(equalTo:toggle.leadingAnchor,constant:-10),
            toggle.trailingAnchor.constraint(equalTo:row.trailingAnchor),
            toggle.centerYAnchor.constraint(equalTo:row.centerYAnchor),
        ])
        toggle.setAccessibilityLabel(title)
        return row
    }
    @objc private func toggleOSC52() {
        v.setSettingsBool("osc52",osc52Sw.isOn);onChange?()
    }
    @objc private func toggleLigatures() {
        v.setSettingsBool("ligatures",ligaturesSw.isOn);refreshPreview();onChange?()
    }
    @objc private func toggleSSHClose() {
        v.setSettingsBool("ssh_close_on_exit",closeSSHSw.isOn)
    }
    @objc private func changeOpacity() {
        v.setSetting("terminal_opacity",String(format:"%.2f",opacitySlider.doubleValue));refreshPreview();onChange?()
    }
    @objc private func toggleAuto() {
        v.setSettingsBool("autocomplete", autoSw.isOn)
        onChange?()
    }

    @objc private func changeTabMode() {
        guard TabDisplayMode.allCases.indices.contains(tabMode.indexOfSelectedItem) else { return }
        v.setSetting("tab_mode", TabDisplayMode.allCases[tabMode.indexOfSelectedItem].rawValue)
        onChange?()
    }
    @objc private func selectTheme(_ button: NSButton) {
        v.setSetting("theme", TermTheme.all[button.tag].id)
        refreshPreview()
        onChange?()
    }

    @objc private func changeMetric(_ slider: NSSlider) {
        if slider === fontSize {
            v.setSetting("font_size", String(slider.integerValue))
        } else {
            v.setSetting("line_height", String(format: "%.1f", slider.doubleValue))
        }
        refreshPreview()
        onChange?()
    }

    private func buildSettings() {
        func group(_ title: String, _ control: NSControl) -> NSStackView {
            control.setAccessibilityLabel(title)
            let column = VFlippedStack()
            column.orientation = .vertical; column.alignment = .leading; column.spacing = 5
            column.setAccessibilityIdentifier(control.accessibilityIdentifier()+"-field")
            let caption = makeFormLabel(title)
            column.addArrangedSubview(caption)
            caption.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            let surface = formField(control)
            column.addArrangedSubview(surface); surface.translatesAutoresizingMaskIntoConstraints = false
            surface.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            return column
        }
        func action(_ title: String, id: String, run: @escaping () -> Void) -> HBtn {
            let button = HBtn(title)
            button.setAccessibilityIdentifier(id); button.onTap = run
            button.constrainToContent(minimumWidth: 72)
            return button
        }
        func toggle(_ title: String, key: String, on: Bool, action: Selector) -> VSwitch {
            let label = vWrappedLabel(title, font: .systemFont(ofSize: 13), token: "text")
            let control = VSwitch(frame: .zero); control.setOn(on)
            control.setAccessibilityIdentifier("appearance-"+key); control.setAccessibilityLabel(title)
            control.target = self; control.action = action
            let row = NSStackView(views: [label, control]); row.spacing = 10; row.alignment = .centerY
            label.translatesAutoresizingMaskIntoConstraints = false
            label.widthAnchor.constraint(equalTo: row.widthAnchor, constant: -48).isActive = true
            control.translatesAutoresizingMaskIntoConstraints = false
            control.widthAnchor.constraint(equalToConstant: 38).isActive = true
            control.heightAnchor.constraint(equalToConstant: 22).isActive = true
            settings.append(row); return control
        }
        let uiTheme = NSPopUpButton(); uiTheme.tag = 3; uiThemeControl=uiTheme
        uiTheme.setAccessibilityIdentifier("appearance-ui-theme")
        uiTheme.addItems(withTitles: [L("浅色"), L("深色"), L("跟随系统")])
        uiTheme.selectItem(at: ["light", "dark", "system"].firstIndex(of: v.setting("ui_theme") ?? "light") ?? 0)
        uiTheme.target = self; uiTheme.action = #selector(changed)
        let lang = NSPopUpButton(); lang.tag = 4
        lang.setAccessibilityIdentifier("appearance-language")
        lang.addItems(withTitles: [L("跟随系统"), "简体中文", "English"])
        lang.selectItem(at: Lang.Choice.allCases.firstIndex(of: Lang.Choice.parse(v.setting("language"))) ?? 0)
        lang.target = self; lang.action = #selector(changed)
        let language = group(L("语言"), lang)
        let restartLabel = vWrappedLabel(L("重启 Harbor 后生效"), font: .systemFont(ofSize: 11.5), token: "amber")
        let restart = action(L("重启"), id: "appearance-language-restart") { [weak self] in self?.restartApp() }
        let restartRow = NSStackView(views: [restartLabel, NSView(), restart]); restartRow.spacing = 10; restartRow.alignment = .centerY
        restartLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        langRestartRow = restartRow; restartRow.setAccessibilityIdentifier("appearance-language-restart-row")
        language.addArrangedSubview(restartRow); restartRow.translatesAutoresizingMaskIntoConstraints = false
        restartRow.widthAnchor.constraint(equalTo: language.widthAnchor).isActive = true
        updateLangRestartVisibility()
        settings.append(VPanelColumns(left: group(L("界面主题"), uiTheme), right: language))

        let fonts = NSPopUpButton(); fontControl=fonts; fonts.setAccessibilityIdentifier("appearance-font-family")
        fonts.addItem(withTitle:L("系统默认（等宽）"))
        fonts.lastItem?.representedObject = TerminalPreferences.systemFont
        fonts.addItems(withTitles: ["SF Mono", "JetBrains Mono", "Menlo", "Monaco", "Fira Code", "Courier New"])
        for item in fonts.itemArray.dropFirst() { item.representedObject = item.title }
        let font = TerminalPreferences(setting: v.setting).fontName
        if !fonts.itemArray.contains(where: { $0.representedObject as? String == font }) {
            fonts.addItem(withTitle:font);fonts.lastItem?.representedObject = font
        }
        fonts.selectItem(at:fonts.itemArray.firstIndex { $0.representedObject as? String == font } ?? 0)
        fonts.target = self; fonts.action = #selector(changed)
        let scrollback = NSTextField(); scrollback.tag = 6; scrollback.delegate = self
        scrollback.target = self; scrollback.action = #selector(changed)
        scrollback.cell?.sendsActionOnEndEditing = false
        scrollback.setAccessibilityIdentifier("appearance-scrollback")
        scrollback.stringValue = v.setting("scrollback") ?? "10000"
        let scrollbackGroup = group(L("回滚行数"), scrollback)
        let scrollError = vWrappedLabel("", font: .systemFont(ofSize: 11.5), token: "red")
        scrollError.setAccessibilityIdentifier("appearance-scrollback-error"); scrollError.isHidden = true
        scrollbackGroup.addArrangedSubview(scrollError); numericErrors[6] = scrollError
        settings.append(VPanelColumns(left: group(L("终端字体"), fonts), right: scrollbackGroup))
        let cursor = NSPopUpButton(); cursor.tag = 2
        cursor.setAccessibilityIdentifier("appearance-cursor-style")
        cursor.addItems(withTitles: [L("块"), L("下划线"), L("竖线")])
        cursor.selectItem(at: Int(v.setting("cursor_style") ?? "0") ?? 0)
        cursor.target = self; cursor.action = #selector(changed)
        let concurrency = NSTextField(); concurrency.tag = 5; concurrency.delegate = self
        concurrency.target = self; concurrency.action = #selector(changed)
        concurrency.cell?.sendsActionOnEndEditing = false
        concurrency.setAccessibilityIdentifier("appearance-sftp-concurrency")
        concurrency.stringValue = v.setting("sftp_concurrency") ?? String(v.settingsInt("sftp_concurrency",3))
        let concurrencyGroup = group(L("SFTP 并发传输数"), concurrency)
        let concurrencyError = vWrappedLabel("", font: .systemFont(ofSize: 11.5), token: "red")
        concurrencyError.setAccessibilityIdentifier("appearance-sftp-concurrency-error"); concurrencyError.isHidden = true
        concurrencyGroup.addArrangedSubview(concurrencyError); numericErrors[5] = concurrencyError
        settings.append(VPanelColumns(left: group(L("光标样式"), cursor), right: concurrencyGroup))
        _ = toggle(L("⌥ 键作为 Meta"), key: "option-meta", on: v.setting("option_meta") == "1", action: #selector(changed))

        settings.append(vSectionTitle(L("文件拖拽行为")))
        let drop = NSPopUpButton()
        drop.setAccessibilityIdentifier("appearance-ssh-drop-mode")
        drop.addItems(withTitles:[L("双区选择（默认）"),L("始终直接上传（按住 ⌥ 改插文件名）"),L("始终插入文件名（按住 ⌥ 改上传）")])
        let dropConfiguration = FileDropConfiguration(setting:v.setting)
        drop.selectItem(at:FileDropConfiguration.Mode.allCases.firstIndex(of:dropConfiguration.mode) ?? 0)
        drop.target = self; drop.action = #selector(dropModeChanged)
        settings.append(group(L("SSH 文件拖入"),drop))
        _ = toggle(L("上传完成后自动插入远端路径"),key:"ssh-drop-insert-paths",on:dropConfiguration.automaticPaths,action:#selector(dropPathsChanged))
        settings.append(vSectionTitle(L("系统集成")))
        settings.append(vSectionTitle(L("启动与退出")))
        let exit = NSPopUpButton()
        exit.setAccessibilityIdentifier("appearance-session-exit-policy")
        exit.addItems(withTitles:[L("每次退出时询问"),L("始终自动恢复上次窗口"),L("始终打开干净工作台")])
        exit.selectItem(at:["ask","restore","clean"].firstIndex(of:v.setting("session_exit_policy") ?? "ask") ?? 0)
        exit.target = self; exit.action = #selector(exitPolicyChanged)
        settings.append(group(L("会话恢复策略"),exit))
        login = toggle(L("登录时启动 Harbor"), key: "start-at-login", on: v.settingsBool("start_at_login", false), action: #selector(loginChanged))
        loginNote = vWrappedLabel("", font: .systemFont(ofSize: 11.5), token: "amber")
        loginNote.setAccessibilityIdentifier("appearance-login-note"); loginNote.isHidden = true; settings.append(loginNote)
        _ = toggle(L("保持连接（防止休眠断言）"), key: "keep-connected", on: v.settingsBool("keep_connected", false), action: #selector(keepChanged))

        let resetAll = action(L("全部恢复默认"), id: "appearance-shortcuts-reset") { [weak self] in self?.resetAllShortcuts() }
        let header = NSStackView(views: [vSectionTitle(L("快捷键")), NSView(), resetAll])
        header.spacing = 10; header.alignment = .centerY; settings.append(header)
        scHint = vWrappedLabel("", font: .systemFont(ofSize: 11.5), token: "amber")
        scHint.setAccessibilityIdentifier("appearance-shortcut-hint"); scHint.isHidden = true; settings.append(scHint)
        ShortcutKit.shared.onToast = { [weak self] text in
            self?.scHint.stringValue = text; self?.scHint.isHidden = text.isEmpty
        }
        for index in ShortcutTable.rows.indices where ShortcutTable.editable(index) {
            let label = vWrappedLabel(ShortcutKit.shared.rows[index].label, font: .systemFont(ofSize: 13), token: "text")
            let capture = ShortcutCapButton(idx: index)
            let reset = action(L("恢复默认"), id: "shortcut-reset-\(index)") { [weak self] in
                ShortcutKit.shared.apply(index, accel: nil); self?.refreshShortcuts()
                self?.scHint.stringValue = ""; self?.scHint.isHidden = true
            }
            let row = NSStackView(views: [label, capture, reset]); row.spacing = 10; row.alignment = .centerY
            capture.translatesAutoresizingMaskIntoConstraints = false
            let width = capture.intrinsicContentSize.width
            capture.widthAnchor.constraint(equalToConstant: width).isActive = true
            capture.heightAnchor.constraint(equalToConstant: 32).isActive = true
            let resetWidth = max(72, reset.intrinsicContentSize.width+28)
            label.translatesAutoresizingMaskIntoConstraints = false
            label.widthAnchor.constraint(equalTo: row.widthAnchor, constant: -width-resetWidth-20).isActive = true
            settings.append(row)
        }
        settings.append(vSectionTitle(L("数据备份")))
        let export = action(L("导出加密备份…"), id: "bk-export") { [weak self] in self?.exportBackup() }
        let importButton = action(L("导入加密备份…"), id: "bk-import") { [weak self] in self?.importBackup() }
        let backupRow = NSStackView(views: [export, importButton, NSView()]); backupRow.spacing = 10
        settings.append(backupRow)
    }
    required init?(coder: NSCoder) { nil }
    private var numericErrors: [Int: NSTextField] = [:]
    private var login: VSwitch!
    private var loginNote: NSTextField!
    private var scHint: NSTextField!
    private var langRestartRow: NSView!
    private func updateLangRestartVisibility() {
        let selected = Lang.Choice.parse(v.setting("language"))
        langRestartRow?.isHidden = (selected == Lang.appliedChoice)
    }
    @objc private func resetAllShortcuts() {
        ShortcutKit.shared.resetAll()
        refreshShortcutButtons()
        scHint.stringValue = ""; scHint.isHidden = true
    }
    private func refreshShortcutButtons() { refreshShortcuts() }
    func refreshShortcuts() {
        func refresh(_ view: NSView) {
            (view as? ShortcutCapButton)?.refreshTitle()
            view.subviews.forEach(refresh)
        }
        refresh(settings)
    }
    @objc private func dropModeChanged(_ popup:NSPopUpButton) {
        guard FileDropConfiguration.Mode.allCases.indices.contains(popup.indexOfSelectedItem) else { return }
        v.setSetting("ssh_drop_mode",FileDropConfiguration.Mode.allCases[popup.indexOfSelectedItem].rawValue)
    }
    @objc private func dropPathsChanged(_ toggle:VSwitch) { v.setSetting("ssh_drop_insert_paths",toggle.isOn ? "1" : "0") }
    @objc private func exitPolicyChanged(_ popup:NSPopUpButton) {
        guard (0..<3).contains(popup.indexOfSelectedItem) else { return }
        v.setSetting("session_exit_policy",["ask","restore","clean"][popup.indexOfSelectedItem])
    }
    @objc private func loginChanged(_ b: VSwitch) {
        v.setSettingsBool("start_at_login", b.isOn)
        if let err = (NSApp.delegate as? App)?.applyLoginItem() {
            // 注册被系统拒绝（如签名不被接受）→ 回退开关 + 说明
            v.setSettingsBool("start_at_login", false)
            b.setOn(false)
            loginNote.stringValue = String(
                format: L("无法注册登录项：%@"), err)
        } else if b.isOn,
                  (NSApp.delegate as? App)?.devLoginStatus == "2" {
            loginNote.stringValue = L(
                "需在「系统设置 › 通用 › 登录项」里批准一次 Harbor。")
        } else {
            loginNote.stringValue = ""
        }
        loginNote.isHidden = loginNote.stringValue.isEmpty
    }
    @objc private func keepChanged(_ b: VSwitch) {
        v.setSettingsBool("keep_connected", b.isOn)
        SleepPolicy.shared.refreshAssertion()
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, [5, 6].contains(field.tag) else { return }
        // Return already invokes the field action. Re-validating its restored
        // value here would immediately hide the invalid-input error.
        guard notification.userInfo?["NSTextMovement"] as? Int != NSTextMovement.return.rawValue else { return }
        changed(field)
    }
    @objc private func changed(_ s: NSControl) {
        if let p = s as? NSPopUpButton {
            switch p.tag {
            case 2:
                v.setSetting("cursor_style",
                             String(p.indexOfSelectedItem))
            case 3:
                let th = ["light","dark","system"][max(0,
                    p.indexOfSelectedItem)]
                let mode=Theme.Mode(rawValue:th) ?? .light
                let skin=AppTheme.for(v.setting("app_theme"))
                let id=mode == .system ? skin.id : skin.variant(dark:mode == .dark).id
                guard TerminalPreferences.setAppTheme(id,mode:mode,in:v.vault) else { return }
                (NSApp.delegate as? App)?.applyTheme(); refreshPreview()
            case 4:
                let choices = Lang.Choice.allCases
                let idx = max(0, min(choices.count - 1, p.indexOfSelectedItem))
                let choice = choices[idx]
                let prev = Lang.Choice.parse(v.setting("language"))
                if choice != prev || v.setting("language") != choice.rawValue {
                    v.setSetting("language", choice.rawValue)
                    // 镜像到 dataDir（及非隔离下的 UserDefaults）：下次启动在
                    // 主窗口创建前装表（启动期不能碰 Vault）。
                    Lang.persistSetting(choice.rawValue)
                    updateLangRestartVisibility()
                    if choice != Lang.appliedChoice {
                        offerRestart()
                    }
                }
            default:
                if let t = p.selectedItem?.representedObject as? String ?? p.titleOfSelectedItem {
                    v.setSetting("font_family", t)
                }
            }
        } else if let b = s as? VSwitch {
            v.setSetting("option_meta", b.isOn ? "1" : "0")
        } else if let t = s as? NSTextField {
            if t.tag == 5 {
                if let n = Int(t.stringValue), (1...8).contains(n) {
                    v.setSettingsInt("sftp_concurrency", Int64(n))
                    numericErrors[5]?.isHidden = true
                } else {
                    t.stringValue = v.setting("sftp_concurrency") ?? String(v.settingsInt("sftp_concurrency",3))
                    numericErrors[5]?.stringValue = L("请输入 1–8 之间的整数")
                    numericErrors[5]?.isHidden = false
                }
            } else {
                if let n = Int(t.stringValue), n >= 0 {
                    v.setSetting("scrollback", t.stringValue)
                    numericErrors[6]?.isHidden = true
                } else {
                    t.stringValue = v.setting("scrollback") ?? "10000"
                    numericErrors[6]?.stringValue = L("回滚行数必须为非负整数")
                    numericErrors[6]?.isHidden = false
                }
            }
        }
        refreshPreview()
        onChange?()
    }

    /// 语言变更：重启后生效（翻译表在启动时装配，同 linux 的
    /// LANGUAGE 环境装配时机），同 linux 提供一键重启。
    private func offerRestart() {
        let a = NSAlert()
        a.messageText = L("重启 Harbor 后生效")
        a.addButton(withTitle: L("重启"))
        a.addButton(withTitle: L("取消"))
        DialogRegistry.shared.present(alert: a, kind: "restart",
                                      in: window) { [weak self] ok in
            guard ok else { return }
            self?.restartApp()
        }
    }

    @objc private func restartApp() {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        var env: [String: String] = [:]
        var inheritedKeys=["HARBOR_DATA_DIR", "HARBOR_DEK_FILE"]
        #if DEBUG
        inheritedKeys.append("HARBOR_DEV_ACTIONS")
        #endif
        for key in inheritedKeys {
            if let val = ProcessInfo.processInfo.environment[key] {
                env[key] = val
            }
        }
        if !env.isEmpty { cfg.environment = env }
        NSWorkspace.shared.openApplication(
            at: Bundle.main.bundleURL,
            configuration: cfg) { _, err in
            guard err == nil else { return }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

private final class AppearanceSettingsView: NSStackView {
    override var isFlipped: Bool { true }
    init() {
        super.init(frame: .zero)
        orientation = .vertical; alignment = .leading; spacing = 14
        setAccessibilityIdentifier("appearance-settings")
    }
    required init?(coder: NSCoder) { nil }
    func append(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }
}

// ---------- 快捷键捕获按钮 ----------
/// 点击进入捕获态：按新组合提交；Esc 取消；Backspace/Delete 禁用
/// （同 linux hb-shortcuts.c 语义）。修饰键顺序 ⌃⌥⇧⌘。
final class ShortcutCapButton: NSView {
    private static weak var capturing: ShortcutCapButton?
    let idx: Int
    private let button = HBtn("")
    var title: String {
        get { button.titleText }
        set { button.titleText = newValue }
    }
    override var intrinsicContentSize: NSSize {
        let prompt = (L("按下新的快捷键…") as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width
        return NSSize(width: max(164, ceil(prompt)+28), height: 32)
    }
    private var monitor: Any?
    private var windowObservers: [NSObjectProtocol] = []
    init(idx: Int) {
        self.idx = idx
        super.init(frame: .zero)
        setAccessibilityIdentifier("shortcut-control-\(idx)")
        button.setAccessibilityIdentifier("shortcut-capture-\(idx)")
        button.toolTip = L("按下新的快捷键…（Esc 取消，Backspace 禁用）")
        button.onTap = { [weak self] in self?.beginCapture() }
        button.translatesAutoresizingMaskIntoConstraints = false; addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor), button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor), button.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        refreshTitle()
    }
    required init?(coder: NSCoder) { fatalError() }
    func refreshTitle() {
        guard monitor == nil else { return }
        let r = ShortcutKit.shared.rows[idx]
        title = ShortcutTable.label(key: r.key, mods: r.mods)
    }
    static let keyNames: [UInt16: String] = [
        48: "tab", 49: "space", 36: "return", 51: "delete",
        117: "forwarddelete", 123: "left", 124: "right",
        125: "down", 126: "up", 115: "home", 119: "end",
        116: "pageup", 121: "pagedown",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5",
        97: "f6", 98: "f7", 100: "f8", 101: "f9", 109: "f10",
        103: "f11", 111: "f12", 105: "f13", 107: "f14",
        113: "f15", 106: "f16", 64: "f17", 79: "f18", 80: "f19",
        90: "f20",
    ]
    @objc private func beginCapture() {
        Self.capturing?.endCapture()
        guard let window, !isHiddenOrHasHiddenAncestor else { return }
        Self.capturing = self
        title = L("按下新的快捷键…"); button.style = .primary
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window,
                queue: .main) { [weak self] _ in self?.endCapture() })
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) {
            [weak self] e in
            guard let self else { return e }
            guard !self.isHiddenOrHasHiddenAncestor, self.window != nil else {
                self.endCapture(); return e
            }
            guard e.window === self.window || (e.window == nil && NSApp.keyWindow === self.window) else { return e }
            guard e.type == .keyDown else { self.endCapture(); return e }
            let mods = e.modifierFlags.intersection(
                [.command, .shift, .option, .control])
            var m: UInt = 0
            if mods.contains(.command) { m |= SC_M_CMD }
            if mods.contains(.shift)   { m |= SC_M_SHIFT }
            if mods.contains(.option)  { m |= SC_M_OPT }
            if mods.contains(.control) { m |= SC_M_CTRL }
            if e.keyCode == 53 {           // Esc → 取消
                self.endCapture(); return nil
            }
            if e.keyCode == 51 || e.keyCode == 117 {   // ⌫/⌦ → 禁用
                ShortcutKit.shared.commit(self.idx, accel: "")
                self.endCapture(); return nil
            }
            let key = Self.keyNames[e.keyCode]
                ?? e.charactersIgnoringModifiers?.lowercased()
                ?? ""
            guard ShortcutTable.keyName(key) != nil else { return nil }
            var parts = ""
            if m & SC_M_CTRL  != 0 { parts += "ctrl+" }
            if m & SC_M_OPT   != 0 { parts += "opt+" }
            if m & SC_M_SHIFT != 0 { parts += "shift+" }
            if m & SC_M_CMD   != 0 { parts += "cmd+" }
            ShortcutKit.shared.commit(self.idx, accel: parts + key)
            self.endCapture()
            return nil
        }
    }
    private func endCapture() {
        guard monitor != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
        windowObservers = []
        if Self.capturing === self { Self.capturing = nil }
        button.style = .gray
        // 冲突解绑可能影响其它行 → 全量刷新标题
        refreshTitle()
        var ancestor = superview
        while let view = ancestor {
            if let panel = view as? AppearancePanel { panel.refreshShortcuts(); break }
            ancestor = view.superview
        }
    }
    override func viewDidHide() { super.viewDidHide(); endCapture() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { endCapture() }
    }
    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }
}

// ---------- 加密备份（FR-15，docs/api/backup-format.md）----------
/// 导出：文件面板 → 口令+确认 → worker 里 hb_backup_export + 写盘。
/// 口令走 [CChar] 缓冲，用完 memzero；字段同时清空。
/// 导入：读文件 → 口令 → worker preview（不写库）→ 展示对象数确认 →
/// 主线程 import（最后一步写库）。口令错/损坏 = HB_ERR_INVAL，库不变。
extension AppearancePanel {
    @objc func exportBackup() {
        let sp = NSSavePanel()
        sp.nameFieldStringValue = "harbor.harbor-backup"
        guard sp.runModal() == .OK, let url = sp.url else { return }
        beginBackupExport(to: url)
    }
    func beginBackupExport(to url: URL) {
        askBackupPassword(confirm: true) { [weak self] pw in
            guard let self, var pw else { return }
            DispatchQueue.global().async {
                var out: UnsafeMutablePointer<UInt8>?
                var len = 0
                var msg = L("导出失败")
                defer { for i in pw.indices { pw[i] = 0 } }
                let path = url.path
                var err = HB_ERR_INVALID
                if let v = self.v.vault {
                    err = pw.withUnsafeMutableBufferPointer { bp in
                        hb_backup_export(v, bp.baseAddress, &out, &len)
                    }
                }
                if err == HB_OK, let o = out {
                    let d = Data(bytes: o, count: len)
                    for i in 0..<len { o[i] = 0 }
                    free(o)
                    do {
                        try d.write(to: URL(fileURLWithPath: path))
                        msg = L("加密备份已导出")
                    } catch { msg = L("导出失败") }
                }
                DispatchQueue.main.async { self.bkAlert(msg) }
            }
        }
    }

    @objc func importBackup() {
        let op = NSOpenPanel()
        guard op.runModal() == .OK else { return }
        guard let url = op.url else { return }
        beginBackupImport(from: url)
    }
    func beginBackupImport(from url: URL) {
        guard let data = try? Data(contentsOf: url) else {
            bkAlert(L("无法读取备份文件")); return
        }
        askBackupPassword(confirm: false) { [weak self] pw in
            guard let self, var pw else { return }
            DispatchQueue.global().async {
                var st = hb_backup_stat()
                var perr = HB_ERR_INVALID
                data.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    pw.withUnsafeMutableBufferPointer { bp in
                        perr = hb_backup_preview(
                            base.assumingMemoryBound(
                                to: UInt8.self),
                            raw.count, bp.baseAddress, &st)
                    }
                }
                DispatchQueue.main.async {
                    guard perr == HB_OK else {
                        for i in pw.indices { pw[i] = 0 }
                        self.bkAlert(L("口令错误或文件已损坏"))
                        return
                    }
                    // 移交所有权：置空本帧副本，box 独持存储才能真擦除
                    let box = PWBox(pw); pw = []
                    self.confirmImport(data: data,
                                       pw: box, total: st.total)
                }
            }
        }
    }

    /// Own the password until confirmation finishes, including cancellation.
    final class PWBox {
        var buf: [CChar]
        init(_ buffer: [CChar]) { buf = buffer }
        func clear() { for i in buf.indices { buf[i] = 0 } }
        deinit { clear() }
    }
    func confirmImport(data: Data, pw box: PWBox, total: Int) {
        let modal = HModal(title: L("导入加密备份"))
        modal.addBody(vWrappedLabel(String(format:
            L("备份文件校验通过，包含 %d 个对象。" + "同 id 对象与密钥将被覆盖，此操作不可撤销。"), total),
            font: .systemFont(ofSize: 13), token: "text"))
        let cancel = modal.addFootBtn(L("取消"), accept: false, id: "bk-import-cancel")
        cancel.keyEquivalent = "\r"
        var submitted = false
        modal.addFootBtn(L("导入"), style: .primary, id: "bk-import-submit") { [weak self, weak modal] in
            guard !submitted, let modal, modal.window?.sheetParent != nil else { return }
            submitted = true
            modal.dismiss(true, afterDismiss: { [weak self] in
                defer { box.clear() }
                guard let self else { return }
                var stat = hb_backup_stat(), error = HB_ERR_INVALID
                data.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    box.buf.withUnsafeMutableBufferPointer { password in
                        if let vault = self.v.vault {
                            error = hb_backup_import(vault, base.assumingMemoryBound(to: UInt8.self),
                                raw.count, password.baseAddress, &stat)
                        }
                    }
                }
                self.bkAlert(error == HB_OK
                    ? String(format: L("已导入：新增 %d，覆盖 %d"), stat.created, stat.overwritten)
                    : L("口令错误或文件已损坏"))
            })
        }
        modal.present(kind: "bk-import", in: window) { accepted in
            if !accepted { box.clear() }
        }
    }

    /// Passwords leave the form only after its sheet has detached.
    func askBackupPassword(confirm: Bool, cb: @escaping ([CChar]?) -> Void) {
        let modal = HModal(title: confirm ? L("导出加密备份") : L("导入加密备份"))
        modal.addBody(vWrappedLabel(confirm ? L("设置备份密码") : L("输入该备份的导出密码："),
            font: .systemFont(ofSize: 13), token: "text2"))
        func field(_ title: String, id: String) -> NSSecureTextField {
            let input = NSSecureTextField()
            input.setAccessibilityIdentifier(id); input.setAccessibilityLabel(title)
            let column = VFlippedStack()
            column.orientation = .vertical; column.alignment = .leading; column.spacing = 5
            let caption = makeFormLabel(title)
            column.addArrangedSubview(caption)
            caption.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            let surface = formField(input, placeholder: title)
            column.addArrangedSubview(surface); surface.translatesAutoresizingMaskIntoConstraints = false
            surface.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            modal.addBody(column); return input
        }
        let first = field(L("备份密码"), id: "bk-pw")
        let second = confirm ? field(L("确认备份密码"), id: "bk-pw2") : nil
        let error = vWrappedLabel("", font: .systemFont(ofSize: 11.5), token: "red")
        error.setAccessibilityIdentifier("bk-pw-error"); error.isHidden = true; modal.addBody(error)
        modal.addFootBtn(L("取消"), accept: false, id: "bk-pw-cancel")
        var submitted = false
        let submit = modal.addFootBtn(L("确定"), style: .primary, id: "bk-pw-submit") { [weak modal] in
            guard !submitted, let modal, modal.window?.sheetParent != nil else { return }
            let message: String
            if first.stringValue.isEmpty { message = L("请输入备份密码") }
            else if let second, second.stringValue != first.stringValue { message = L("两次输入的密码不一致") }
            else { message = "" }
            error.stringValue = message; error.isHidden = message.isEmpty
            (modal.window as? ModalWindow)?.refit()
            guard message.isEmpty else { return }
            submitted = true
            let password = Array(first.stringValue.utf8CString)
            modal.dismiss(true, afterDismiss: { cb(password) })
        }
        submit.keyEquivalent = "\r"; submit.keyEquivalentModifierMask = []
        modal.present(kind: "bk-pw", in: window) { accepted in
            first.stringValue = ""; second?.stringValue = ""
            if !accepted { cb(nil) }
        }
    }

    private func bkAlert(_ text: String) {
        let modal = HModal(title: L("数据备份"))
        modal.addBody(vWrappedLabel(text, font: .systemFont(ofSize: 13), token: "text"))
        modal.addFootBtn(L("关闭"), style: .primary, accept: false, id: "bk-close")
        modal.present(kind: "bk-toast", in: window) { _ in }
    }
}
