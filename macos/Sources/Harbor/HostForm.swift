import AppKit
import CHarbor
import HarborKit

/// A borderless host form must still receive typing and Escape while attached.
final class HostEditorWindow: ModalWindow {}

/// 新建/编辑主机表单（对齐 prototype .modal + PRD FR-01/FR-07 全部字段）：
/// 540px 圆角白底弹窗，顶部标题 + × 关闭；标签在上方、两栏 field-row；
/// 底部 E2EE hintbox + 取消 / 保存按钮条。
final class HostForm: NSView, NSTextFieldDelegate {
    var onSave: ((HostRec, String?) -> Void)?   // (rec, password?)
    var onCancel: (() -> Void)?
    var onContentResize: (() -> Void)?
    private var orig: HostRec?
    private let modalTitle: String

    private let aliasF = NSTextField()
    private let protoP = NSPopUpButton()          // local is editable only for existing Local records
    private let addrF = NSTextField()
    private let portF = NSTextField()
    private let userF = NSTextField()
    private let groupP = NSPopUpButton()
    private var groupNames: [String] = [""]
    private let tagsF = NSTextField()
    private let authP = NSPopUpButton()
    private var authMode = "ask"
    private var selectedKeyID = "", keyChoiceInitialized = false
    private var keySourceIsFile = false
    private let keySourceP = NSPopUpButton()
    private let certificateFileF = NSTextField()
    private var authValues:[String] { isDesktop ? ["ask","password","auto"] : ["ask","key","cert","password","auto","agent","none"] }
    private func authSelector() -> NSView {
        if !authValues.contains(authMode) { authMode = "ask" }
        authP.removeAllItems()
        let titles:[String:String] = ["ask":L("每次连接时输入（不保存）"),"key":L("SSH 密钥认证"),"cert":L("SSH 用户证书认证"),"password":L("保存密码（加密同步）"),"auto":L("自动（Agent / 本机密钥 / 密码）"),"agent":"SSH Agent","none":L("无认证")]
        authP.addItems(withTitles:authValues.map { titles[$0]! })
        authP.selectItem(at:authValues.firstIndex(of:authMode) ?? 0)
        authP.target = self; authP.action = #selector(authChanged); authP.setAccessibilityIdentifier("hf-auth")
        return styleSelect(authP)
    }
    private let pwF = NSSecureTextField()
    private let credentialPicker = NSPopUpButton()
    private var selectedCredentialID = ""
    private let keyP = NSPopUpButton()
    private let idFileF = NSTextField()
    private var jumpIds: [String] = []
    private let jumpList = NSStackView()
    private let jumpAddP = NSPopUpButton()
    private let snippetP = NSPopUpButton()
    private let keepF = NSTextField()
    private let sessionModeP = NSPopUpButton()
    private var sessionMode = "ssh"
    private let colorP = NSPopUpButton()
    private var saveBtn: HBtn!
    private var cancelBtn: HBtn!
    private var titleL: NSTextField!
    // 桌面（rdp/vnc）字段：桌面认证 + SSH 隧道
    private let dpwF = NSSecureTextField()
    private let remoteEditor = RemoteSettingsEditor()
    private let dpwClearB = HBtn(L("清除已保存密码"), style: .gray, sm: true)
    private var dpwCleared = false
    private let domF = NSTextField()
    private let tunnelSw = VSwitch()
    private let viaP = NSPopUpButton()
    private var viaIds: [String?] = []
    private let fwdBtn = HBtn(L("生成配套转发规则"), style: .gray, sm: true)
    private let tunnelHint = VWrappingLabel(wrappingLabelWithString: "")
    private var keyIds: [String] = []
    private var hostChoices: [(id: String, name: String)] = []
    private var routeHosts: [HostRec] = []
    /// 字段 → 错误标签
    private var errFor: [String: NSTextField] = [:]
    /// 当前展示的错误集合；无错误的字段错误行整体折叠不占位
    private var errShown: Set<String> = []
    private let content = FlippedView()
    private let footer = NSView()
    private let bodyScroll = NSScrollView()
    private let syncHint = vHintBox(L("保存后凭据将经 E2EE 同步到你的所有设备（FR-11）。"))
    private var chromeBuilt = false

    init(frame: NSRect, title: String = L("新建主机")) {
        self.modalTitle = title
        super.init(frame: frame)
        portF.stringValue = "22"
        build()
        remoteEditor.onChange = { [weak self] _ in self?.validate() }
        remoteEditor.onResize = { [weak self] in self?.rebuild() }
        validate()
        NotificationCenter.default.addObserver(self, selector: #selector(dependencyChanged(_:)),
            name: .hbVaultChanged, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func cancelOperation(_ sender: Any?) { cancel() }
    var initialField: NSTextField { isLocal ? aliasF : addrF }
    func preferredHeight(width: CGFloat) -> CGFloat {
        if abs(bounds.width-width) > 0.01 { setFrameSize(NSSize(width: width, height: bounds.height)) }
        layoutChrome()
        return content.frame.height + footer.frame.height + ModalLayout.headerHeight + 1 + 2*ModalLayout.borderWidth
    }
    func restorePasswordForRetry(_ password: String?) {
        guard let password else { return }
        if isDesktop { dpwF.stringValue = password }
        else { pwF.stringValue = password }
    }

    /// 内容布局游标
    private var y: CGFloat = 0
    private var buildingNetwork = false
    private var networkExpanded = false
    private var pad: CGFloat { buildingNetwork ? 34 : 22 }
    private var contentW: CGFloat { content.bounds.width }

    // MARK: - 原型 .field / .field-row / .hintbox 构建器

    /// 原型 .field-box：圆角 8、tableHead 底、line 描边、聚焦蓝框。
    private func styleInput(_ tf: NSTextField, placeholder: String = "",
                            h: CGFloat = 36) -> NSView {
        formField(tf, placeholder: placeholder, height: h)
    }

    private func styleSelect(_ pop: NSPopUpButton, h: CGFloat? = nil) -> NSView {
        formField(pop, height: h)
    }

    private func makeLabel(_ t: String) -> NSTextField {
        makeFormLabel(t)
    }

    private func placeInput(_ input: NSView, height: CGFloat, actions: [(HBtn, CGFloat)]) -> CGFloat {
        let sizes = actions.map { button, minimumWidth -> NSSize in
            let size = button.paddedContentSize
            return NSSize(width: max(minimumWidth, size.width), height: size.height)
        }
        let layout = FormActionLayout.layout(width: contentW-pad*2, inputHeight: height, actions: sizes)
        input.frame = layout.input.offsetBy(dx: pad, dy: y)
        content.addSubview(input)
        for ((button, _), rect) in zip(actions, layout.actions) {
            button.frame = rect.offsetBy(dx: pad, dy: y)
            content.addSubview(button)
        }
        return layout.height
    }

    private func heading(_ text: String) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11.5, weight: .semibold); label.hbText = "text3"
        let width = min(label.intrinsicContentSize.width, contentW-pad*2-24)
        layoutSingleLineField(label, in: NSRect(x: pad, y: y+2, width: width, height: 16))
        content.addSubview(label)
        let line = NSView(frame: NSRect(x: pad+width+8, y: y+10,
            width: max(0, contentW-pad*2-width-8), height: 1))
        line.wantsLayer = true; line.layer?.hbBg = "line-soft"; content.addSubview(line)
        y += 29
    }

    /// 单列字段（标签在上方，可选错误行紧随其下）。
    private func field(_ t: String, _ v: NSView, h: CGFloat? = nil,
                       errKey: String? = nil) {
        let w = contentW - pad * 2
        if !t.isEmpty {
            let l = makeLabel(t)
            let labelHeight = layoutFormLabel(l, x: pad, y: y, width: w)
            content.addSubview(l)
            y += labelHeight + 5
        }
        let fieldHeight = h ?? v.fittingSize.height
        v.frame = NSRect(x: pad, y: y, width: w, height: fieldHeight)
        content.addSubview(v)
        y += fieldHeight
        if let k = errKey {
            let e = NSTextField(labelWithString: "")
            e.textColor = Theme.red.color
            e.font = .systemFont(ofSize: 10.5)
            let show = errShown.contains(k)
            e.isHidden = !show
            e.frame = NSRect(x: pad, y: y + 2, width: w, height: 14)
            content.addSubview(e)
            errFor[k] = e
            if show { y += 16 }
        }
        y += ModalLayout.bodySpacing
    }

    private typealias Column = (label: String, view: NSView, weight: CGFloat, errKey: String?)
    private func fieldRow(_ left: Column, _ right: Column, h: CGFloat? = nil) {
        fieldColumns([left, right], height: h)
    }
    private func fieldColumns(_ columns: [Column], height: CGFloat? = nil) {
        let gap: CGFloat = 11, total = contentW-pad*2-gap*CGFloat(columns.count-1)
        let weights = columns.reduce(CGFloat(0)) { $0+$1.weight }
        let widths = columns.map { total*$0.weight/weights }
        let labels = columns.map { makeLabel($0.label) }
        let labelHeights = zip(labels, widths).map { label, width -> CGFloat in
            label.preferredMaxLayoutWidth = max(1, width)
            return ceil(label.intrinsicContentSize.height)
        }
        let inputHeights = columns.map { height ?? $0.view.fittingSize.height }
        let rowHeight = zip(labelHeights, inputHeights).map { $0+5+$1 }.max() ?? 36
        var x = pad
        for (index, item) in columns.enumerated() {
            let width = widths[index], label = labels[index]
            let h = inputHeights[index]
            _ = layoutFormLabel(label, x: x, y: y+rowHeight-h-5-labelHeights[index], width: width)
            content.addSubview(label)
            item.view.frame = NSRect(x: x, y: y+rowHeight-h, width: width, height: h)
            content.addSubview(item.view); x += width+gap
        }
        y += rowHeight
        var hasError = false; x = pad
        for (index, item) in columns.enumerated() {
            if let key = item.errKey {
                let label = NSTextField(labelWithString: "")
                label.hbText = "red"; label.font = .systemFont(ofSize: 10.5)
                label.isHidden = !errShown.contains(key)
                label.frame = NSRect(x: x, y: y+2, width: widths[index], height: 14)
                content.addSubview(label); errFor[key] = label
                hasError = hasError || !label.isHidden
            }
            x += widths[index]+gap
        }
        if hasError { y += 16 }
        y += ModalLayout.bodySpacing
    }

    private func build() {
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        layer?.hbBg = "card"
        layer?.borderWidth = ModalLayout.borderWidth
        layer?.hbBorder = "overlayBorder"

        reloadHostChoices()

        // ── .modal-head：标题 + × 关闭 ──
        let edge = ModalLayout.borderWidth
        let innerWidth = max(0, frame.width - 2 * edge)
        let head = NSView(frame: NSRect(x: edge, y: frame.height - edge - ModalLayout.headerHeight - 1,
                                        width: innerWidth, height: ModalLayout.headerHeight + 1))
        head.autoresizingMask = [.width, .minYMargin]
        titleL = makeModalTitleLabel(modalTitle)
        layoutSingleLineField(titleL,in:NSRect(x:pad,y:ModalLayout.headerBottom + 1,
            width:innerWidth-pad*2-37,height:ModalLayout.closeSize.height))
        titleL.autoresizingMask = [.width]
        head.addSubview(titleL)
        let closeBtn = ModalCloseButton(target: self, action: #selector(cancel))
        closeBtn.frame.origin = NSPoint(x: innerWidth - pad - ModalLayout.closeSize.width, y: ModalLayout.headerBottom + 1)
        closeBtn.autoresizingMask = [.minXMargin]
        head.addSubview(closeBtn)
        addSubview(head)
        let headerLine = NSView(frame: NSRect(x: 0, y: 0, width: innerWidth, height: 1))
        headerLine.wantsLayer = true; headerLine.layer?.hbBg = "line-soft"
        headerLine.autoresizingMask = [.width]; head.addSubview(headerLine)

        // ── .modal-foot：右对齐 取消 + 保存 ──
        let foot = footer
        foot.frame = NSRect(x: edge, y: edge, width: innerWidth, height: 0)
        foot.autoresizingMask = [.width]
        foot.wantsLayer = true
        foot.layer?.hbBg = "card"
        addSubview(foot)
        let footerLine = NSView()
        footerLine.wantsLayer = true; footerLine.layer?.hbBg = "line-soft"
        footerLine.translatesAutoresizingMaskIntoConstraints = false; foot.addSubview(footerLine)
        NSLayoutConstraint.activate([
            footerLine.leadingAnchor.constraint(equalTo: foot.leadingAnchor),
            footerLine.trailingAnchor.constraint(equalTo: foot.trailingAnchor),
            footerLine.topAnchor.constraint(equalTo: foot.topAnchor),
            footerLine.heightAnchor.constraint(equalToConstant: 1),
        ])

        saveBtn = ModalFooterButton(L("保存"), style: .primary)
        saveBtn.target = self; saveBtn.action = #selector(save)
        saveBtn.autoresizingMask = [.minXMargin]
        saveBtn.keyEquivalent = "\r"
        saveBtn.setAccessibilityIdentifier("hf-save")
        foot.addSubview(saveBtn)

        cancelBtn = ModalFooterButton(L("取消"), style: .gray)
        cancelBtn.target = self; cancelBtn.action = #selector(cancel)
        cancelBtn.autoresizingMask = [.minXMargin]
        cancelBtn.setAccessibilityIdentifier("hf-cancel")
        foot.addSubview(cancelBtn)
        for button in [saveBtn, cancelBtn] {
            (button as? ModalFooterButton)?.onMetricsChange = { [weak self] in self?.layoutChrome() }
        }

        // ── .modal-body：滚动区 ──
        syncHint.setAccessibilityIdentifier("hf-sync-hint")
        syncHint.translatesAutoresizingMaskIntoConstraints = false
        foot.addSubview(syncHint)
        NSLayoutConstraint.activate([
            syncHint.leadingAnchor.constraint(equalTo: foot.leadingAnchor, constant: pad),
            syncHint.trailingAnchor.constraint(equalTo: foot.trailingAnchor, constant: -pad),
            syncHint.topAnchor.constraint(equalTo: foot.topAnchor, constant: 13),
        ])
        syncHint.subviews.first?.setAccessibilityIdentifier("hf-sync-text")

        let scroll = bodyScroll
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.setAccessibilityIdentifier("modal-body-scroll")
        addSubview(scroll)

        content.frame = NSRect(x: 0, y: 0, width: innerWidth, height: 10)
        scroll.documentView = content
        chromeBuilt = true
        layoutChrome()
        rebuild()
    }

    private var isDesktop: Bool {
        ["rdp", "vnc"].contains(selProto)
    }
    private var protocols: [String] {
        ["ssh", "rdp", "vnc"] + (orig?.proto == "local" ? ["local"] : [])
    }
    private var isLocal: Bool { selProto == "local" }
    private var selProto: String {
        protocols[safe: protoP.indexOfSelectedItem] ?? "ssh"
    }

    /// 布局所有字段（内容宽度固定为表单宽）。
    private func rebuild() {
        let bookmark = window.map { FocusBookmark(window: $0) }
        defer { if let window { _ = bookmark?.restore(in: window, within: self) } }
        let errorText = errFor.mapValues(\.stringValue)
        content.subviews.forEach { $0.removeFromSuperview() }
        errFor.removeAll()
        y = ModalLayout.bodyInsets.top

        let previousProtocol = protoP.indexOfSelectedItem
        protoP.removeAllItems()
        protoP.addItems(withTitles: protocols.map { $0 == "local" ? L("本地") : $0.uppercased() })
        protoP.selectItem(at: max(0, previousProtocol))
        protoP.target = self; protoP.action = #selector(protoChanged)
        protoP.setAccessibilityIdentifier("hf-proto")
        aliasF.setAccessibilityIdentifier("hf-alias")
        if !isLocal {
            addrF.setAccessibilityIdentifier("hf-address"); portF.setAccessibilityIdentifier("hf-port")
            fieldColumns([
                (L("地址"), styleInput(addrF, placeholder: isDesktop ? "127.0.0.1" : "10.0.0.5"), 2.1, "addr"),
                (L("端口"), styleInput(portF), 0.8, "port"),
                (L("协议"), styleSelect(protoP), 1.1, nil),
            ])
            userF.setAccessibilityIdentifier("hf-user")
            fieldRow((L("用户名（可选）"), styleInput(userF, placeholder: L("留空则连接时输入")), 1, "user"),
                     (L("别名（可选）"), styleInput(aliasF, placeholder: "my-server"), 1, nil))
            userF.toolTip = L("留空则连接时输入")
            heading(L("身份认证"))
            if isDesktop { buildDesktopAuth() } else { buildSshAuth() }
        } else {
            fieldRow((L("协议"), styleSelect(protoP), 1, nil),
                     (L("别名（可选）"), styleInput(aliasF, placeholder: "my-server"), 1, nil))
            field("", vWrappedLabel(L("使用本机默认登录 shell，无需远程地址、端口或 SSH 认证。"),
                font: .systemFont(ofSize: 12), token: "text3"), h: 36)
        }
        reloadGroups(); groupP.setAccessibilityIdentifier("hf-group")
        field(L("分组"), styleSelect(groupP))
        if isDesktop {
            heading(L("远程桌面默认显示与转发"))
            remoteEditor.setVNC(selProto == "vnc", notifyResize: false)
            field("", remoteEditor, h: remoteEditor.prepareLayout(width: contentW-pad*2))
        }
        if !isLocal && !isDesktop { buildSessionMode() }
        if isLocal { buildColorAndTags() } else { buildNetworkSection() }

        content.frame = NSRect(x: 0, y: 0,
                               width: content.bounds.width, height: y + ModalLayout.bodyInsets.bottom)
        rebuildJumpRows()
        for f in [addrF, portF, keepF, aliasF, userF, tagsF, idFileF]
            where f.delegate == nil {
            f.delegate = self
        }
        authChanged()
        // Geometry-only rebuilds must retain current validation feedback.
        // validate() replaces these values when the input actually changes.
        for (key, text) in errorText { errFor[key]?.stringValue = text }
        onContentResize?()
    }

    private func buildSshNetwork() {
        // 跳板机 (ProxyJump)
        let w = contentW - pad * 2
        let jl = makeLabel(L("跳板机 (ProxyJump)"))
        y += layoutFormLabel(jl, x: pad, y: y, width: w) + 5
        content.addSubview(jl)

        let jh = max(CGFloat(jumpIds.count), 1) * 26 + 4
        jumpList.orientation = .vertical; jumpList.spacing = 4
        jumpList.frame = NSRect(x: pad, y: y, width: w, height: jh)
        content.addSubview(jumpList)
        y += jh + 4

        jumpAddP.removeAllItems()
        jumpAddP.addItem(withTitle: L("+ 添加跳板…"))
        for hc in hostChoices where hc.id != orig?.id {
            jumpAddP.addItem(withTitle: hc.name.isEmpty ? hc.id : hc.name)
        }
        jumpAddP.target = self; jumpAddP.action = #selector(addJump)
        jumpAddP.setAccessibilityIdentifier("hf-jump-add")
        let jumpSel = styleSelect(jumpAddP, h: 34)
        jumpSel.frame = NSRect(x: pad, y: y, width: w, height: 34)
        content.addSubview(jumpSel); y += 36

        let je = NSTextField(labelWithString: "")
        je.textColor = Theme.red.color; je.font = .systemFont(ofSize: 10.5)
        let jshow = errShown.contains("jump")
        je.isHidden = !jshow
        je.frame = NSRect(x: pad, y: y, width: w, height: 14)
        content.addSubview(je); errFor["jump"] = je
        y += jshow ? 22 : 10

    }

    private func buildSshAuth() {
        let w = contentW-pad*2
        let selector = authSelector()
        if authMode == "password" {
            pwF.setAccessibilityIdentifier("hf-password")
            fieldRow((L("认证方式"), selector, 1, nil),
                     (L("密码（可选）"), styleInput(pwF, placeholder: L("留空则连接时输入")), 1, nil))
            buildCredentialPicker()
        }
        if authMode != "password" { field(L("认证方式"), selector) }
        if authMode == "agent" {
            authHelp(L("只使用 SSH_AUTH_SOCK 指向的 Agent 中已加载的身份，不会自动读取密钥库或本机私钥文件。")); return
        }
        if authMode == "none" { authHelp(L("不提供密码或密钥；只有服务器明确允许无认证时才能连接。")); return }
        guard ["key","cert","auto"].contains(authMode) else { return }
        if authMode == "auto" {
            authHelp(L("依次尝试 Agent、指定的本机私钥、默认 ~/.ssh/id_*，最后尝试已保存密码或询问密码；不会自动尝试密钥库中的所有密钥。"))
            buildIdentityFile()
            if !certificateFileF.stringValue.isEmpty { buildCertificateFile() }
            return
        }
        keySourceP.removeAllItems(); keySourceP.addItems(withTitles:[L("密钥库"),L("本机私钥文件")])
        keySourceP.selectItem(at:keySourceIsFile ? 1 : 0)
        keySourceP.setAccessibilityIdentifier("hf-key-source")
        keySourceP.target=self; keySourceP.action=#selector(keySourceChanged)
        field(L("密钥来源"),styleSelect(keySourceP))
        if authMode == "cert" {
            authHelp(L("需要 CA 签发的 SSH 用户证书和与之匹配的私钥。仅把普通公钥加入 authorized_keys 时，请使用 SSH 密钥认证。"))
        }
        if keySourceIsFile {
            buildIdentityFile()
            if authMode == "cert" { buildCertificateFile() }
            return
        }
        reloadKeys()
        keyP.setAccessibilityIdentifier("hf-key")
        keyP.target = self; keyP.action = #selector(keySelected)
        let keyBox = styleSelect(keyP)
        field(authMode == "cert" ? L("选择带用户证书的密钥") : L("选择 SSH 密钥"),keyBox,errKey:"key")
        if authMode == "cert" {
            authHelp(L("先在密钥库导入匹配的私钥，再通过“证书”导入 CA 签发的用户证书。生成普通密钥不会自动获得用户证书。")); return
        }
        let gen = HBtn(L("生成"), style: .gray, sm: true)
        gen.target = self; gen.action = #selector(genKeyInline)
        gen.setAccessibilityIdentifier("hf-keygen")
        let imp = HBtn(L("导入"), style: .gray, sm: true)
        imp.target = self; imp.action = #selector(importKeyInline)
        imp.setAccessibilityIdentifier("hf-keyimport")
        gen.frame = NSRect(x: pad, y: y, width: max(60, gen.paddedContentSize.width), height: gen.paddedContentSize.height)
        imp.frame = NSRect(x: gen.frame.maxX+9, y: y, width: max(60, imp.paddedContentSize.width), height: imp.paddedContentSize.height)
        content.addSubview(gen); content.addSubview(imp)
        y += max(gen.frame.height, imp.frame.height)+ModalLayout.bodySpacing
        authHelp(L("生成或导入的私钥会保存到密钥库，不会自动安装到服务器。请将对应公钥加入目标账号的 authorized_keys。"))
    }
    private func authHelp(_ text:String) {
        let label=vWrappedLabel(text,font:.systemFont(ofSize:11.5),token:"text3")
        label.setAccessibilityIdentifier("hf-auth-help")
        let width=contentW-pad*2
        label.preferredMaxLayoutWidth=width
        field("",label,h:ceil(label.intrinsicContentSize.height))
    }
    private func buildIdentityFile() {
        let w = contentW-pad*2
        idFileF.setAccessibilityIdentifier("hf-idfile")
        let idLabel = makeLabel(L("本机私钥文件"))
        y += layoutFormLabel(idLabel, x: pad, y: y, width: w) + 5
        content.addSubview(idLabel)
        let idBox = styleInput(idFileF, placeholder: "~/.ssh/id_ed25519")
        let fb = HBtn(L("选择…"), style: .gray, sm: true)
        fb.target = self; fb.action = #selector(chooseFile)
        fb.setAccessibilityIdentifier("hf-idfile-choose")
        y += placeInput(idBox, height: 36, actions: [(fb, 74)])
        if authMode != "auto" {
            let error=NSTextField(labelWithString:"")
            error.hbText="red";error.font = .systemFont(ofSize:10.5)
            error.isHidden = !errShown.contains("key")
            error.frame=NSRect(x:pad,y:y+2,width:w,height:14)
            content.addSubview(error);errFor["key"]=error
            if !error.isHidden { y += 16 }
        }
        y += 12
    }
    private func buildCertificateFile() {
        certificateFileF.setAccessibilityIdentifier("hf-certfile")
        certificateFileF.delegate=self
        field(L("SSH 用户证书文件"),styleInput(certificateFileF,placeholder:"~/.ssh/id_ed25519-cert.pub"),errKey:"cert")
    }
    @objc private func keySourceChanged() {
        keySourceIsFile = keySourceP.indexOfSelectedItem == 1
        rebuild();validate()
    }

    private func buildNetworkSection() {
        let top = y, start = content.subviews.count
        let panel = FlippedView()
        panel.wantsLayer = true; panel.layer?.cornerRadius = 10
        panel.layer?.borderWidth = 1; panel.layer?.hbBorder = "line"; panel.layer?.hbBg = "subtle"
        panel.setAccessibilityIdentifier("hf-network")
        let route = isDesktop ? (tunnelSw.isOn ? viaP.titleOfSelectedItem : nil)
            : jumpIds.first.map { id in hostChoices.first { $0.id == id }?.name ?? id }
        let toggle = ModalDisclosureButton(L("高级网络 · 跳板机 / 隧道"), style: .ghost, sm: true, icon: "fwd")
        toggle.expanded = networkExpanded; toggle.detail = route ?? L("直连")
        toggle.setAccessibilityIdentifier("hf-network-toggle")
        toggle.setAccessibilityValue(networkExpanded ? 1 : 0)
        toggle.toolTip = route ?? L("直连")
        toggle.onTap = { [weak self] in
            guard let self else { return }; self.networkExpanded.toggle(); self.rebuild()
        }
        let bodyStart = top+39
        y = bodyStart+12; buildingNetwork = true
        if isDesktop { buildDesktopNetwork(); buildAdvancedDesktop() }
        else { buildSshNetwork(); buildAdvanced() }
        buildingNetwork = false
        let children = Array(content.subviews.dropFirst(start))
        let body = FlippedView(frame: NSRect(x: 1, y: 39, width: contentW-46, height: y-bodyStart+12))
        body.wantsLayer = true; body.layer?.hbBg = "card"
        for child in children {
            child.removeFromSuperview(); child.frame.origin.x -= 23; child.frame.origin.y -= bodyStart
            body.addSubview(child)
        }
        let line = NSView(frame: NSRect(x: 0, y: 0, width: body.bounds.width, height: 1))
        line.wantsLayer = true; line.layer?.hbBg = "line-soft"; line.autoresizingMask = [.width]; body.addSubview(line)
        body.setAccessibilityIdentifier("hf-network-body")
        body.isHidden = !networkExpanded; panel.addSubview(body)
        panel.frame = NSRect(x: 22, y: top, width: contentW-44, height: networkExpanded ? 39+body.frame.height : 39)
        toggle.frame = NSRect(x: 1, y: 1, width: panel.bounds.width-2, height: 37); panel.addSubview(toggle)
        content.addSubview(panel); y = panel.frame.maxY+ModalLayout.bodySpacing
    }

    private func buildAdvanced() {
        heading(L("高级"))
        reloadSnippets()
        snippetP.setAccessibilityIdentifier("hf-snippet")
        keepF.setAccessibilityIdentifier("hf-keepalive")
        fieldRow(
            (L("启动片段"), styleSelect(snippetP), 1, nil),
            (L("保活(秒)"), styleInput(keepF, placeholder: L("30（0=关闭）")), 1, "keep")
        )
        buildColorAndTags()
    }
    private func buildSessionMode() {
        sessionModeP.removeAllItems()
        sessionModeP.addItems(withTitles:[L("标准 SSH（零部署）"),L("Harbor 持久会话（over SSH · 开源组件）")])
        sessionModeP.selectItem(at:sessionMode == "persistent" ? 1 : 0)
        sessionModeP.target=self;sessionModeP.action=#selector(sessionModeChanged)
        sessionModeP.setAccessibilityIdentifier("hf-session-mode")
        field(L("SSH 会话模式"),styleSelect(sessionModeP))
        if sessionMode == "persistent" {
            let hint=vHintBox(L("启用后，Harbor 会通过现有 SSH 校验并安装开源组件到 ~/.harbor/bin/harbor-session，无需 root，不监听网络端口，也不主动外联。断线或关闭标签仅脱离，远端进程继续运行；终端输出及窗口尺寸保存在远端私有目录（默认上限 512 MiB），输入不录制。缓存满时暂停输出，可终止会话并清理。组件版本 0.1.0，安装前校验 SHA256，源码随应用提供。标准 SSH 已支持终端、SFTP、转发与在线监控；此模式额外支持远端进程恢复和离线完成通知。"))
            hint.frame = NSRect(x: pad, y: y, width: contentW - pad * 2, height: 0)
            // VWrappingLabel learns its wrapping width during layout.
            hint.layoutSubtreeIfNeeded()
            hint.frame.size.height = ceil(hint.fittingSize.height)
            content.addSubview(hint)
            y += hint.frame.height + 12
            let source=HBtn(L("组件源码与校验信息…"),style:.ghost,sm:true)
            source.onTap={ [weak self] in PersistentSessionPanel.showComponent(in:self?.window) }
            source.frame=NSRect(x:pad,y:y,width:220,height:28);content.addSubview(source);y += 40
        }
    }
    @objc private func sessionModeChanged() {
        sessionMode=sessionModeP.indexOfSelectedItem == 1 ? "persistent" : "ssh";rebuild()
    }

    private func buildAdvancedDesktop() {
        heading(L("高级"))
        buildColorAndTags()
    }

    private func buildColorAndTags() {
        let previous = colorP.indexOfSelectedItem
        colorP.removeAllItems()
        colorP.addItems(withTitles: [L("无"), L("红"), L("橙"), L("琥珀"),
                                     L("绿"), L("蓝"), L("粉"), L("紫")])
        colorP.selectItem(at: max(0, previous))
        colorP.setAccessibilityIdentifier("hf-color")
        tagsF.setAccessibilityIdentifier("hf-tags")
        fieldRow(
            (L("颜色标签"), styleSelect(colorP), 1, nil),
            (L("标签"), styleInput(tagsF, placeholder: L("逗号分隔")), 1, nil)
        )
    }

    /// rdp/vnc 专属：原型 .check-row 隧道开关 + 经由 SSH 主机 + 桌面认证。
    private func buildDesktopNetwork() {
        let w = contentW - pad * 2
        // The prototype's <b> is 700; use the shared tactile switch and wrap both
        // text lines to the actual remaining width with a 10pt switch gap.
        let row = VFlippedStack()
        row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 10
        row.frame = NSRect(x: pad, y: y, width: w, height: 24)
        row.setAccessibilityIdentifier("hf-tunnel-row")
        let labels = VFlippedStack()
        labels.orientation = .vertical; labels.alignment = .leading; labels.spacing = 2
        let title = CheckRowLabel(L("通过 SSH 隧道连接（回环穿透）"), role: .boldTitle)
        title.setAccessibilityIdentifier("hf-tunnel-title")
        let sub = CheckRowLabel(L("目标只监听 127.0.0.1 时，借下方 SSH 主机自动建立本地转发"), role: .detail)
        sub.setAccessibilityIdentifier("hf-tunnel-subtitle")
        labels.addArrangedSubview(title); labels.addArrangedSubview(sub)
        row.addArrangedSubview(labels)
        tunnelSw.target = self; tunnelSw.action = #selector(tunnelChanged)
        tunnelSw.setAccessibilityIdentifier("hf-tunnel")
        row.addArrangedSubview(tunnelSw)
        NSLayoutConstraint.activate([
            labels.widthAnchor.constraint(equalTo: row.widthAnchor, constant: -48),
            title.widthAnchor.constraint(equalTo: labels.widthAnchor),
            sub.widthAnchor.constraint(equalTo: labels.widthAnchor),
            tunnelSw.widthAnchor.constraint(equalToConstant: 38),
            tunnelSw.heightAnchor.constraint(equalToConstant: 22),
        ])
        content.addSubview(row)
        for _ in 0..<4 { row.layoutSubtreeIfNeeded() }
        row.frame.size.height = max(24, ceil(row.fittingSize.height))
        y += row.frame.height + ModalLayout.bodySpacing

        reloadVia()
        viaP.setAccessibilityIdentifier("hf-via")
        viaP.target = self; viaP.action = #selector(tunnelChanged)
        let viaLabel = makeLabel(L("经由 SSH 主机"))
        y += layoutFormLabel(viaLabel, x: pad, y: y, width: w) + 5
        content.addSubview(viaLabel)
        let viaBox = styleSelect(viaP)
        let viaHeight = viaBox.fittingSize.height
        fwdBtn.target = self; fwdBtn.action = #selector(genFwd)
        fwdBtn.toolTip = L("创建本机端口 → 此主机端口的本地转发，经所选 SSH 主机")
        fwdBtn.setAccessibilityIdentifier("hf-genfwd")
        y += placeInput(viaBox, height: viaHeight, actions: [(fwdBtn, 126)]) + ModalLayout.bodySpacing

        tunnelHint.textColor = Theme.green.color
        tunnelHint.font = .systemFont(ofSize: 11)
        tunnelHint.setAccessibilityIdentifier("hf-genfwd-hint")
        tunnelHint.frame = NSRect(x: pad, y: y, width: w, height: 16)
        tunnelHint.layoutSubtreeIfNeeded()
        tunnelHint.frame.size.height = max(16, ceil(tunnelHint.intrinsicContentSize.height))
        content.addSubview(tunnelHint)
        errFor["via"] = tunnelHint
        y += tunnelHint.frame.height + 6

        fwdBtnRefresh()
    }

    private func buildDesktopAuth() {
        let selector = authSelector()
        if authMode != "ask" {
            dpwF.isEnabled = authMode != "ask"
            dpwF.setAccessibilityIdentifier("hf-dpassword")
            dpwClearB.target = self; dpwClearB.action = #selector(dpwClear)
            dpwClearB.setAccessibilityIdentifier("hf-dpw-clear")
            dpwClearB.isHidden = !hadDsecret || dpwCleared || !selectedCredentialID.isEmpty
            fieldRow((L("认证方式"), selector, 1, nil),
                     (L("密码（可选）"), styleInput(dpwF, placeholder: L("留空则连接时输入")), 1, nil))
            buildCredentialPicker()
            if !dpwClearB.isHidden {
                dpwClearB.frame = NSRect(x: pad, y: y, width: dpwClearB.paddedContentSize.width, height: dpwClearB.paddedContentSize.height)
                content.addSubview(dpwClearB); y += dpwClearB.frame.height+ModalLayout.bodySpacing
            }
        } else { field(L("认证方式"), selector) }

        if selProto == "rdp" {
            domF.setAccessibilityIdentifier("hf-domain")
            field(L("域（RDP）"), styleInput(domF, placeholder: L("留空 = 本机域")))
        }
        fwdBtnRefresh()
    }

    private var hadDsecret = false
    @objc private func dpwClear() {
        dpwCleared = true
        dpwClearB.isHidden = true
        dpwF.stringValue = ""
        dpwF.toolTip = L("保存后将清除已保存密码")
        rebuild()
    }
    @objc private func protoChanged() {
        if isDesktop {
            networkExpanded = true
            if addrF.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                addrF.stringValue = "127.0.0.1"
            }
        }
        let p = Int(portF.stringValue)
        if portF.stringValue.isEmpty || [0, 22, 3389, 5901].contains(p ?? -1) {
            portF.stringValue = selProto == "rdp" ? "3389" : selProto == "vnc" ? "5901" : selProto == "local" ? "0" : "22"
        }
        rebuild(); validate()
    }
    @objc private func tunnelChanged() { fwdBtnRefresh(); validate() }
    private func fwdBtnRefresh() {
        viaP.isEnabled = tunnelSw.isOn
        fwdBtn.isEnabled = tunnelSw.isOn
            && desktopRouteIssue() == nil
    }
    private func reloadVia() {
        let sel = viaP.indexOfSelectedItem > 0
            ? viaIds[safe: viaP.indexOfSelectedItem] ?? nil : nil
        viaP.removeAllItems()
        viaP.addItem(withTitle: L("（无）"))
        viaIds = [nil]
        for hc in hostChoices where hc.id != orig?.id {
            viaP.addItem(withTitle: hc.name.isEmpty ? hc.id : hc.name)
            viaIds.append(hc.id)
        }
        if let sel, let i = viaIds.firstIndex(where: { $0 == sel }) {
            viaP.selectItem(at: i)
        }
    }
    /// 「生成配套转发规则」：10000+dest_port 起向上找空闲端口建 local 规则。
    @objc private func genFwd() {
        reloadHostChoices()
        guard isDesktop, tunnelSw.isOn, desktopRouteIssue() == nil else {
            validate(); return
        }
        let vi = viaP.indexOfSelectedItem
        guard vi > 0, vi < viaIds.count, let vid = viaIds[vi]
        else { showTunnelResult(L("请先选择经由 SSH 主机")); return }
        let dport = Int(portF.stringValue)
            ?? (selProto == "rdp" ? 3389 : 5901)
        var p = dport + 10000
        if p > 65535 { p = 10000 }
        let fwds = Vault.shared.list("forward")
        defer { fwds.forEach { hb_obj_free($0) } }
        var bport = 0
        while p <= 65535 {
            let clash = fwds.contains { o in
                hb_obj_get_str(o, "kind").str != "remote"
                    && Int(hb_obj_get_int(o, "bind_port", 0)) == p
            }
            if !clash && hb_pf_probe_bind("127.0.0.1", Int32(p), nil)
                    == HB_OK { bport = p; break }
            p += 1
        }
        guard bport > 0 else {
            showTunnelResult(L("找不到空闲监听端口")); return
        }
        guard let o = Vault.shared.newObj("forward") else { return }
        hb_obj_set_str(o, "kind", "local")
        hb_obj_set_str(o, "bind_addr", "127.0.0.1")
        hb_obj_set_int(o, "bind_port", Int64(bport))
        hb_obj_set_str(o, "dest_addr", "127.0.0.1")
        hb_obj_set_int(o, "dest_port", Int64(dport))
        hb_obj_set_str(o, "via", vid)
        hb_obj_set_bool(o, "autostart", false)
        hb_obj_set_bool(o, "enabled", false)
        hb_obj_set_int(o, "order", Int64(Date().timeIntervalSince1970))
        Vault.shared.put(o); hb_obj_free(o)
        var vname = vid
        if let vh = Vault.shared.get(vid) {
            let nm = hb_obj_get_str(vh, "name").str
            if !nm.isEmpty { vname = nm }
            hb_obj_free(vh)
        }
        showTunnelResult(String(format:
            L("已创建转发规则 127.0.0.1:%d → 127.0.0.1:%d（经 %@）"),
            bport, dport, vname))
    }
    private func showTunnelResult(_ text: String) {
        let bookmark = window.map { FocusBookmark(window: $0) }
        tunnelHint.stringValue = text
        rebuild()
        if let window { _ = bookmark?.restore(in: window, within: self) }
    }
    /// The sync disclosure stays next to Save even when advanced fields scroll.
    /// Measure its real width so translated or narrow text gets its full height.
    private func layoutChrome() {
        let edge = ModalLayout.borderWidth
        let innerWidth = max(0, bounds.width - 2 * edge)
        footer.frame.size.width = innerWidth
        for _ in 0..<4 { footer.layoutSubtreeIfNeeded() }
        let saveSize = saveBtn.intrinsicContentSize, cancelSize = cancelBtn.intrinsicContentSize
        let actionHeight = max(saveSize.height, cancelSize.height)
        saveBtn.frame = NSRect(x: innerWidth-22-saveSize.width, y: 16, width: saveSize.width, height: actionHeight)
        cancelBtn.frame = NSRect(x: saveBtn.frame.minX-9-cancelSize.width, y: 16, width: cancelSize.width, height: actionHeight)
        let footerHeight = actionHeight + 42 + ceil(syncHint.fittingSize.height)
        footer.frame = NSRect(x: edge, y: edge, width: innerWidth, height: footerHeight)
        bodyScroll.frame = NSRect(x: edge, y: edge + footerHeight, width: innerWidth,
            height: max(0, bounds.height - 2 * edge - ModalLayout.headerHeight - 1 - footerHeight))
        bodyScroll.tile()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        let bookmark = window.map { FocusBookmark(window: $0) }
        super.setFrameSize(newSize)
        guard chromeBuilt, changed else { return }
        layoutChrome()
        content.frame.size.width = bodyScroll.contentView.bounds.width
        rebuild()
        if let window { _ = bookmark?.restore(in: window, within: self) }
    }

    func controlTextDidChange(_ n: Notification) { validate() }
    @objc private func dependencyChanged(_ notification: Notification) {
        let type = notification.userInfo?["type"] as? String
        guard type == "host" || type == "group" || type == "key" || type == "cred" || type == "snippet" || type == "team_access" else { return }
        if type == "cred" || type == "team_access" { rebuild();return }
        if type == "snippet" { reloadSnippets() }
        if type == "key" { reloadKeys() }
        if type == "host" { reloadHostChoices() }
        reloadGroups()
        validate()
    }

    private func buildCredentialPicker() {
        credentialPicker.removeAllItems()
        credentialPicker.addItem(withTitle:L("使用此主机单独保存的密码"))
        credentialPicker.lastItem?.representedObject = ""
        for object in Vault.shared.list("cred") {
            defer { hb_obj_free(object) }
            let id = hb_obj_id(object).str
            let name = hb_obj_get_str(object,"name").str
            credentialPicker.addItem(withTitle:name.isEmpty ? id : name)
            credentialPicker.lastItem?.representedObject = id
        }
        if let selected = credentialPicker.itemArray.first(where: { $0.representedObject as? String == selectedCredentialID }) {
            credentialPicker.select(selected)
        } else {
            credentialPicker.addItem(withTitle:L("凭据已删除，请重新选择"))
            credentialPicker.lastItem?.representedObject = selectedCredentialID
            credentialPicker.selectItem(at:credentialPicker.numberOfItems-1)
        }
        credentialPicker.target = self; credentialPicker.action = #selector(credentialChanged)
        credentialPicker.setAccessibilityIdentifier("hf-credential")
        pwF.isEnabled = selectedCredentialID.isEmpty; dpwF.isEnabled = selectedCredentialID.isEmpty
        field(L("密码凭据"),styleSelect(credentialPicker),errKey:"cred")
    }
    @objc private func credentialChanged() {
        selectedCredentialID = credentialPicker.selectedItem?.representedObject as? String ?? ""
        pwF.stringValue = ""; dpwF.stringValue = ""
        rebuild(); validate()
    }

    private func reloadKeys() {
        let objects = Vault.shared.list("key")
        defer { objects.forEach { hb_obj_free($0) } }
        let eligible = objects.filter { authMode != "cert" || CertificateStorage.isUsable($0) }
        if !keyChoiceInitialized,["key","cert"].contains(authMode) {
            selectedKeyID = eligible.first.map { hb_obj_id($0).str } ?? ""
            keyChoiceInitialized = true
        }
        keyP.removeAllItems(); keyIds = [""]
        keyP.addItem(withTitle:eligible.isEmpty ? (authMode == "cert" ? L("暂无有效用户证书，请先在密钥库导入") : L("暂无可用密钥，请先导入或生成")) : L("请选择一个密钥"))
        for object in eligible {
            let name = hb_obj_get_str(object,"name").str, type = KeyStorage.kind(of: object)
            let id = hb_obj_id(object).str
            keyP.addItem(withTitle:(name.isEmpty ? id : name)+" · "+type+(hb_obj_get_bool(object,"confirm",false) ? " · "+L("每次使用需确认") : ""))
            keyIds.append(id)
        }
        keyP.selectItem(at:keyIds.firstIndex(of:selectedKeyID) ?? 0)
        keyP.isEnabled = !eligible.isEmpty
    }
    @objc private func keySelected() {
        selectedKeyID = keyIds[safe:keyP.indexOfSelectedItem] ?? ""; keyChoiceInitialized = true; validate()
    }
    private func reloadGroups() {
        let selected = groupNames[safe: groupP.indexOfSelectedItem] ?? orig?.group ?? ""
        groupNames = [""] + (Vault.shared.vault.flatMap { HostGroups.names(in: $0) } ?? [])
        if !selected.isEmpty, !groupNames.contains(selected) { groupNames.append(selected) }
        groupP.removeAllItems()
        groupP.addItems(withTitles: [L("未分组")] + Array(groupNames.dropFirst()))
        groupP.selectItem(at: groupNames.firstIndex(of: selected) ?? 0)
    }
    private func reloadSnippets() {
        let selectedID = snippetP.selectedItem?.representedObject as? String ?? ""
        snippetP.removeAllItems()
        snippetP.addItem(withTitle: L("（无）"))
        snippetP.lastItem?.representedObject = ""
        for o in Vault.shared.list("snippet") {
            let item = NSMenuItem(title: hb_obj_get_str(o, "title").str, action: nil, keyEquivalent: "")
            item.representedObject = hb_obj_id(o).str
            snippetP.menu?.addItem(item)
            hb_obj_free(o)
        }
        selectSnippet(selectedID)
    }
    private func selectSnippet(_ id: String) {
        if let item = snippetP.itemArray.first(where: { $0.representedObject as? String == id }) {
            snippetP.select(item)
        } else if !id.isEmpty {
            let item = NSMenuItem(title: id, action: nil, keyEquivalent: "")
            item.representedObject = id; item.isEnabled = false
            snippetP.menu?.addItem(item); snippetP.select(item)
        }
    }

    @objc private func authChanged() {
        let mode = authValues[safe:authP.indexOfSelectedItem] ?? authMode
        guard mode != authMode else { return }
        authMode = mode
        rebuild(); validate()
    }

    // MARK: 跳板
    private func addJumpRow(_ id: String) {
        let row = NSStackView()
        row.orientation = .horizontal; row.spacing = 4
        let name = hostChoices.first { $0.id == id }?.name ?? id
        let l = NSTextField(labelWithString: name)
        l.hbText = "text"
        l.widthAnchor.constraint(greaterThanOrEqualToConstant: 140)
            .isActive = true
        let up = NSButton(title: "↑", target: self,
                          action: #selector(jumpUp(_:)))
        let dn = NSButton(title: "↓", target: self,
                          action: #selector(jumpDown(_:)))
        let del = NSButton(title: "×", target: self,
                           action: #selector(jumpDel(_:)))
        up.setAccessibilityIdentifier("hf-jump-up-" + id)
        dn.setAccessibilityIdentifier("hf-jump-down-" + id)
        del.setAccessibilityIdentifier("hf-jump-remove-" + id)
        up.isEnabled = jumpIds.first != id
        dn.isEnabled = jumpIds.last != id
        [up, dn, del].forEach { $0.bezelStyle = .inline }
        [l, up, dn, del].forEach { row.addArrangedSubview($0) }
        jumpList.addArrangedSubview(row)
    }
    private func emptyJumpRow() {
        let l = NSTextField(labelWithString: L("无跳板 — 从下方添加"))
        l.hbText = "text3"
        l.font = .systemFont(ofSize: 11.5)
        jumpList.addArrangedSubview(l)
    }
    @objc private func addJump() {
        let i = jumpAddP.indexOfSelectedItem
        jumpAddP.selectItem(at: 0)
        guard i > 0 else { return }
        let avail = hostChoices.filter { $0.id != orig?.id }
        guard i - 1 < avail.count else { return }
        let id = avail[i - 1].id
        guard !jumpIds.contains(id) else { return }
        jumpIds.append(id)
        rebuild()
        validate()
    }
    private func rowIndex(_ s: NSButton) -> Int {
        jumpList.arrangedSubviews.firstIndex { $0 === s.superview } ?? -1
    }
    @objc private func jumpUp(_ s: NSButton) {
        let i = rowIndex(s); guard i > 0 else { return }
        jumpIds.swapAt(i, i - 1); rebuildJumpRows()
    }
    @objc private func jumpDown(_ s: NSButton) {
        let i = rowIndex(s); guard i >= 0, i < jumpIds.count - 1 else { return }
        jumpIds.swapAt(i, i + 1); rebuildJumpRows()
    }
    @objc private func jumpDel(_ s: NSButton) {
        let i = rowIndex(s); guard i >= 0 else { return }
        jumpIds.remove(at: i); rebuild(); validate()
    }
    private func rebuildJumpRows() {
        jumpList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if jumpIds.isEmpty { emptyJumpRow() }
        jumpIds.forEach { addJumpRow($0) }
    }
    private func reloadHostChoices() {
        let store = HostStore()
        store.reload()
        routeHosts = store.hosts
        hostChoices = routeHosts.filter { HostRoutes.isSSH($0) }.map {
            return ($0.id, $0.user.isEmpty ? $0.label + " · " + L("连接时输入") : $0.user + "@" + $0.label)
        }
    }
    private func routeError(_ issue: HostRoutes.Issue) -> String {
        switch issue {
        case .cycle: return L("跳板链形成环")
        case .unavailable(let id): return String(format: L("跳板主机不可用：%@"), id)
        }
    }
    private func desktopRouteIssue() -> String? {
        guard let id = viaIds[safe: viaP.indexOfSelectedItem] ?? nil else {
            return L("请选择经由 SSH 主机")
        }
        return HostRoutes.validate([id], targetID: orig?.id, hosts: routeHosts).map(routeError)
    }

    @objc private func chooseFile() {
        let op = NSOpenPanel()
        op.showsHiddenFiles = true
        if op.runModal() == .OK, let u = op.url {
            idFileF.stringValue = u.path
            validate()
        }
    }
    @objc private func genKeyInline() {
        // The shared modal can refuse acceptance after a failed Vault write;
        // NSAlert's completion runs only after it has discarded the form.
        let modal = HModal(title: L("生成密钥"), icon: "key", iconSize: 13)
        let name = NSTextField()
        name.setAccessibilityIdentifier("kgen-name")
        let nameGroup = formLabeledGroup(L("密钥名称"), input: formField(name, placeholder: L("名称")))
        let type = NSPopUpButton()
        type.addItems(withTitles: ["Ed25519", "ECDSA P-256", "RSA 3072", "RSA 4096", "ECDSA P-384", "ECDSA P-521"])
        type.setAccessibilityIdentifier("kgen-type")
        let pp = NSSecureTextField()
        pp.setAccessibilityIdentifier("kgen-pass")
        modal.addBody(formRow(nameGroup, formLabeledGroup(L("算法"), input: formField(type)), leftWeight: 1.3))
        let bio = Biometric.canEvaluate(), confirm = VSwitch(frame: .zero)
        confirm.setOn(bio); confirm.isEnabled = bio
        confirm.setAccessibilityIdentifier("kgen-confirm"); confirm.setAccessibilityLabel(L("签名需 Touch ID"))
        modal.addBody(formToggleRow(L("签名需 Touch ID"), detail: bio ? "macOS Touch ID" : Biometric.unavailableReason(), toggle: confirm))
        modal.addBody(formLabeledGroup(L("Passphrase（可选）"), input: formField(pp, placeholder: L("口令（可空）"))))
        modal.addFootBtn(L("取消"), accept: false)
        modal.addFootBtn(L("生成密钥"), style: .primary, accept: true)
        modal.permitsDismissal = { [weak self, weak modal] accepted in
            guard accepted else { return true }
            guard let self, let modal else { return false }
            let t: hb_key_type
            var bits = 0
            switch type.indexOfSelectedItem {
            case 1: t = HB_KEY_ECDSA_P256
            case 4: t = HB_KEY_ECDSA_P384
            case 5: t = HB_KEY_ECDSA_P521
            case 2: t = HB_KEY_RSA; bits = 3072
            case 3: t = HB_KEY_RSA; bits = 4096
            case 0: t = HB_KEY_ED25519
            default: return false
            }
            guard let kid = KeyOps.generate(type: t, bits: bits,
                name: name.stringValue, pass: pp.stringValue, confirm: bio && confirm.isOn,
                source: self, failureSource: modal) else { return false }
            self.reloadKeys()
            if let i = self.keyIds.firstIndex(of: kid) {
                self.keyP.selectItem(at: i); self.keySelected()
            }
            return true
        }
        modal.present(kind: "kgen", in: window) { _ in
            pp.stringValue = ""
        }
    }
    @objc private func importKeyInline() {
        let op = NSOpenPanel()
        op.showsHiddenFiles = true
        guard op.runModal() == .OK, let u = op.url else { return }
        importKey(path: u.path)
    }
    func importKey(path: String) {
        KeyOps.presentImport(path: path, from: self) { [weak self] kid in
            guard let self else { return }
            self.reloadKeys()
            if let i = self.keyIds.firstIndex(of: kid) {
                self.keyP.selectItem(at: i); self.keySelected()
            }
        }
    }

    private func validate() {
        var errs: [String: String] = [:]
        if !isLocal, addrF.stringValue.trimmingCharacters(in: .whitespaces).isEmpty {
            errs["addr"] = L("地址必填")
        }
        if !isLocal, !portF.stringValue.isEmpty {
            if Int(portF.stringValue) == nil {
                errs["port"] = L("端口须为数字")
            } else if !(1...65535).contains(Int(portF.stringValue)!) {
                errs["port"] = L("端口须为 1–65535")
            }
        }
        let user = userF.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        if !isLocal, ["password","auto"].contains(authMode), !selectedCredentialID.isEmpty {
            if let credential = Vault.shared.get(selectedCredentialID) {
                if hb_obj_tombstone(credential) || hb_obj_type(credential).str != "cred" { errs["cred"] = L("请选择一个可用的密码凭据") }
                hb_obj_free(credential)
            } else { errs["cred"] = L("请选择一个可用的密码凭据") }
        }
        if !isLocal,!user.isEmpty,!HostCredentialPolicy.validUsername(user) { errs["user"] = L("用户名不能包含空格或控制字符") }
        if !isLocal,!isDesktop,["key","cert"].contains(authMode), !keySourceIsFile {
            let key = keyIds[safe:keyP.indexOfSelectedItem] ?? ""
            if key.isEmpty,!selectedKeyID.isEmpty { errs["key"] = L("请选择一个密钥") }
            if !key.isEmpty {
                if let object = Vault.shared.get(key) {
                    if hb_obj_type(object).str != "key" || hb_obj_tombstone(object) { errs["key"] = L("请选择一个密钥") }
                    if authMode == "cert",!CertificateStorage.isUsable(object) { errs["key"]=L("请选择带有效用户证书的密钥") }
                    hb_obj_free(object)
                } else { errs["key"] = L("请选择一个密钥") }
            }
            if key.isEmpty { errs["key"] = L("请选择一个密钥") }
        }
        if !isLocal,!isDesktop,["key","cert"].contains(authMode), keySourceIsFile {
            if idFileF.stringValue.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { errs["key"] = L("请选择本机私钥文件") }
            if authMode == "cert", certificateFileF.stringValue.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                errs["cert"] = L("请选择 SSH 用户证书文件")
            }
        }
        if !isLocal, !isDesktop, !keepF.stringValue.isEmpty,
           (Int(keepF.stringValue) ?? -1) < 0 {
            errs["keep"] = L("保活须 ≥0")
        }
        if !isLocal, !isDesktop,
           let issue = HostRoutes.validate(jumpIds, targetID: orig?.id, hosts: routeHosts) {
            errs["jump"] = routeError(issue)
        }
        if isDesktop, tunnelSw.isOn, let issue = desktopRouteIssue() { errs["via"] = issue }
        if isDesktop, remoteEditor.value == nil { errs["remote"] = L("请检查自定义分辨率") }
        tunnelHint.textColor = errs["via"] == nil ? Theme.green.color : Theme.red.color
        for (k, e) in errFor { e.stringValue = errs[k] ?? "" }
        saveBtn.isEnabled = errs.isEmpty
        let networkWasExpanded = networkExpanded
        if !Set(errs.keys).isDisjoint(with: ["keep", "jump", "via"]) { networkExpanded = true }
        let tunnelHeightChanged = isDesktop && abs(tunnelHint.frame.height-max(16, ceil(tunnelHint.intrinsicContentSize.height))) > 0.5
        if Set(errs.keys) != errShown || tunnelHeightChanged || networkExpanded != networkWasExpanded {
            errShown = Set(errs.keys)
            let bookmark = window.map { FocusBookmark(window: $0) }
            rebuild()
            for (k, e) in errFor { e.stringValue = errs[k] ?? "" }
            if let window { _ = bookmark?.restore(in: window, within: self) }
        }
    }

    func fill(_ h: HostRec) {
        orig = h
        sessionMode = h.sessionMode
        authMode = h.auth.isEmpty ? "auto" : h.auth
        selectedKeyID = h.keyId; keyChoiceInitialized = true
        keySourceIsFile = h.keyId.isEmpty && !h.identityFile.isEmpty
        certificateFileF.stringValue = h.certificateFile
        selectedCredentialID = h.credentialId
        remoteEditor.fill(h.remote,vnc:h.proto == "vnc")
        rebuild()
        protoP.selectItem(at: protocols
            .firstIndex(of: h.proto) ?? 0)
        rebuild()
        hadDsecret = Vault.shared.secret(h.id, "password") != nil
        dpwClearB.isHidden = !hadDsecret || dpwCleared
        domF.stringValue = h.domain
        tunnelSw.setOn(h.tunnel == "ssh")
        if let i = viaIds.firstIndex(where: { $0 == h.via }) {
            viaP.selectItem(at: i)
        }
        fwdBtnRefresh()
        aliasF.stringValue = h.name
        addrF.stringValue = h.address
        portF.stringValue = h.port > 0 ? "\(h.port)" : ""
        userF.stringValue = h.user
        if let index = groupNames.firstIndex(of: h.group) { groupP.selectItem(at: index) }
        tagsF.stringValue = h.tags.joined(separator: ",")
        idFileF.stringValue = h.identityFile
        keepF.stringValue = h.keepalive >= 0 ? "\(h.keepalive)" : ""
        reloadKeys()
        selectSnippet(h.snippetId)
        if let i = ["", "red", "orange", "amber", "green", "blue",
                    "pink", "purple"].firstIndex(of: h.color) {
            colorP.selectItem(at: i)
        }
        jumpIds = HostRoutes.jumps(for: h)
        networkExpanded = !jumpIds.isEmpty || isDesktop || !h.via.isEmpty
        rebuild()
        authChanged(); validate()
    }

    private var rec: HostRec {
        var h = orig ?? HostRec(id: "")
        h.name = aliasF.stringValue
        h.address = addrF.stringValue
        h.port = Int(portF.stringValue) ?? 22
        h.user = userF.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        h.group = groupNames[safe: groupP.indexOfSelectedItem] ?? ""
        h.tags = tagsF.stringValue.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        h.color = ["", "red", "orange", "amber", "green", "blue",
                   "pink", "purple"][max(0, colorP.indexOfSelectedItem)]
        if isLocal {
            // Network-only fields are hidden, so preserve their original
            // values rather than overwriting them with uninitialized widgets.
            var local = orig ?? h
            local.name = h.name; local.group = h.group
            local.tags = h.tags; local.color = h.color
            local.proto = "local"; local.port = 0; local.os = "local"
            return local
        }
        h.auth = authMode
        h.credentialId = ["password","auto"].contains(authMode) ? selectedCredentialID : ""
        h.certificateFile = (authMode == "cert" && keySourceIsFile) || authMode == "auto" ? certificateFileF.stringValue : ""
        h.keyId = ["key","cert"].contains(authMode) && !keySourceIsFile && keyIds.indices.contains(keyP.indexOfSelectedItem)
            ? keyIds[keyP.indexOfSelectedItem] : ""
        h.identityFile = authMode == "auto" || (["key","cert"].contains(authMode) && keySourceIsFile) ? idFileF.stringValue : ""
        h.jumps = jumpIds
        h.snippetId = snippetP.selectedItem?.representedObject as? String ?? ""
        h.keepalive = Int(keepF.stringValue) ?? -1
        h.sessionMode = sessionMode
        h.proto = selProto
        h.os = HostPresentation.os(for: h.proto, previousProtocol: orig?.proto, previousOS: orig?.os ?? "")
        let dport = Int(portF.stringValue)
        h.port = dport ?? (selProto == "rdp" ? 3389
                           : selProto == "vnc" ? 5901 : 22)
        if let orig,orig.proto != h.proto || orig.address != h.address || orig.port != h.port || orig.jumps != h.jumps {
            h.os = HostPresentation.os(for:h.proto,previousProtocol:"",previousOS:"")
            h.osPretty = ""
        }
        if isDesktop {
            if let settings = remoteEditor.value { h.remote = settings }
            h.domain = selProto == "rdp" ? domF.stringValue : ""
            h.tunnel = tunnelSw.isOn ? "ssh" : ""
            h.via = tunnelSw.isOn
                ? (viaIds[safe: viaP.indexOfSelectedItem] ?? nil) ?? "" : ""
            h.auth = authMode; h.keyId = ""; h.identityFile = ""
            h.jumps = []; h.snippetId = ""; h.keepalive = -1; h.sessionMode = "ssh"
        } else {
            h.domain = ""; h.tunnel = ""; h.via = ""
        }
        return h
    }
    @objc private func save() {
        // Dependencies can have been deleted or changed while the sheet was open.
        reloadHostChoices()
        validate()
        guard saveBtn.isEnabled else { NSSound.beep(); return }
        let h = rec
        if isLocal {
            pwF.stringValue = ""; dpwF.stringValue = ""
            onSave?(h, nil)
        } else if isDesktop {
            let pw = authMode == "ask" || dpwF.stringValue.isEmpty ? nil : dpwF.stringValue
            dpwF.stringValue = ""
            if dpwCleared, !h.id.isEmpty {
                guard let vault = Vault.shared.vault,
                      hb_vault_set_secret(vault, h.id, "password", nil) == HB_OK else {
                    OperationFeedback.info(L("清除密码失败，请重试"), in: self, kind: .err)
                    return
                }
            }
            onSave?(h, pw)
        } else {
            let pw = authMode != "password" || pwF.stringValue.isEmpty ? nil : pwF.stringValue
            pwF.stringValue = ""
            onSave?(h, pw)
        }
    }
    @objc private func cancel() {
        pwF.stringValue = ""; dpwF.stringValue = ""
        onCancel?()
    }
}

/// 顶部锚定的 documentView（isFlipped：y 自顶向下增长）。
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private extension Array {
    subscript(safe i: Int) -> Element? {
        indices.contains(i) ? self[i] : nil
    }
}
