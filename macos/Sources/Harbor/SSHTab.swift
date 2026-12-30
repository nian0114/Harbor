import AppKit
import CHarbor
import HarborKit

/// SSH 标签页：连接进度 → 终端；断线 → 状态条+自动重连；结束 → 重连条。
/// All valid SSH targets share the inline handshake flow and stable stepper.
/// Real session events drive trust, authentication, retries and the VT handoff.
final class SSHTab: TermTab, ConnDelegate {
    override func didMove(to window:MainWindow) { conn.window = window }
    override var sessionListState: SessionListState {
        if conn.reconnectPending { return .reconnecting }
        if failed { return .failed }
        return super.sessionListState
    }
    override var sessionListIcon: String { conn.hostOS.isEmpty ? "generic" : conn.hostOS }
    lazy var fileDrop = SSHFileDropController(leaf:self)
    let conn: ConnCtl
    private let connectionTitle:String
    private(set) var onboarding: SSHOnboardingPage?
    private var stageView: NSView?
    private var stageLines = ""
    private var stagePage: SSHConnectionPage?
    private var logCard: NSView?
    private var hideBtn: NSButton?
    private var stageFoot: [NSButton] = []
    private var statusBar: NSView?
    private var ended = false
    private var failed = false
    private var connectedOnce = false
    private var flowHost: HostRec?
    private let startupSnippet = StartupSnippet()
    var suppressStartupSnippet = false
    private var unattendedRestore:SessionLayout.Pane?
    private var standardRestoreNoticeShown=false
    private let offlineBuffer = OfflineInputBuffer()
    private var recovering = false
    private var recoveryConnected = false
    private var bufferedTarget = ""
    private var recoveryBanner: SSHRecoveryBanner?
    private var terminalTop: NSLayoutConstraint?
    private var hostColorIdx = 0
    private var iconTile: NSView?
    private var iconImg: NSImageView?
    private var errDet: NSTextField?
    private var errDetH: NSLayoutConstraint?
    private var expBtn: NSButton?

    init(hostId: String?, quickTarget: String?, window: NSWindow?,
         title: String) {
        connectionTitle = title
        conn = ConnCtl(mode: .shell, hostId: hostId,
                       quickTarget: quickTarget, window: window)
        super.init(title: title, view: NSView())
        conn.delegate = self
        let term = TerminalView()
        term.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(term)
        let top = term.topAnchor.constraint(equalTo: view.topAnchor)
        terminalTop = top
        NSLayoutConstraint.activate([
            term.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            term.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            top,
            term.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        term.isHidden = true
        self.term = term; wireMarkdown()
        term.onFilesHover = { [weak self] urls,point,option in self?.fileDrop.hover(urls,point:point,option:option) ?? false }
        term.onFilesDrop = { [weak self] urls,point,option in self?.fileDrop.drop(urls,point:point,option:option) ?? false }
        term.onFilesExit = { [weak self] in self?.fileDrop.exit() }
        let initialHost:HostRec? = {
            if let hostId {
                let store = HostStore(); store.reload()
                return store.hosts.first { $0.id == hostId }
            }
            return quickTarget.flatMap(SSHQuickTarget.init)?.host
        }()
        if let initialHost { installFlow(initialHost) } else { buildStageView() }
    }
    private func installFlow(_ host: HostRec) {
        flowHost = host
        onboarding?.invalidate(); onboarding?.removeFromSuperview()
        let page = SSHOnboardingPage(host:host)
        onboarding = page; page.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo:view.leadingAnchor), page.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            page.topAnchor.constraint(equalTo:view.topAnchor), page.bottomAnchor.constraint(equalTo:view.bottomAnchor),
        ])
        stageView?.isHidden = true
        page.onConnect = { [weak self] host,password in self?.startQuick(host,password:password) }
        page.onClose = { [weak self] in self?.closeSelf() }
        page.onAdvancedSaved = { [weak self] host,password in
            guard let self else { return }
            if host.proto != "ssh", let window = self.view.window as? MainWindow {
                let owner = window.tabs.first { ($0 as? WsTab)?.ws.leavesList.contains(where: { $0 === self }) == true }
                window.openSSH(hostId:host.id,quickTarget:nil,title:host.label)
                if let owner { window.closeTab(id:owner.id) } else { self.closeSelf() }
                return
            }
            self.closeSelf()
        }
        page.onReset = { [weak self] in self?.conn.resetTemporaryTrust() }
        conn.inlineHostKey = { [weak page] challenge,reply in
            guard let page else { reply(.reject); return }; page.askHostKey(challenge,reply:reply)
        }
        conn.inlineSecret = { [weak page] challenge,reply in
            guard let page else { reply(nil); return }; page.askSecret(challenge,reply:reply)
        }
        page.animateEntrance()
    }

    override func deferSessionStart(source: SessionLayout.Pane? = nil, message: String? = nil) {
        onboarding?.isHidden = true
        stageView?.isHidden = true
        super.deferSessionStart(source:source,message:message)
    }

    func connect() {
        if let onboarding {
            onboarding.isHidden = false
            onboarding.restoring = restorationSource != nil
            onboarding.animateEntrance(); onboarding.focusInitial()
            if onboarding.phase == .connecting { onboarding.beginConnection(unattended:conn.unattended) }
            return
        }
        if let page = stagePage {
            page.isHidden = false
            ViewEntrance.show(page.header,duration:0.26,offset:8)
            ViewEntrance.show(page.progress,duration:0.26,offset:8,delay:0.06)
            ViewEntrance.show(page.actions,duration:0.26,offset:8,delay:0.12)
        }
        resetExit()
        statusDot = Theme.dotPend
        guard let term else { return }
        let grid = term.sessionGrid()
        conn.start(rows: Int32(grid.rows), cols: Int32(grid.cols))
    }
    @discardableResult func restoreWithoutInteraction() -> Bool {
        guard restorationPending,let source=restorationSource,view.window != nil,
              HostCredentialPolicy.canRestoreWithoutInteraction(hostID:conn.hostId) else { return false }
        unattendedRestore=source; conn.unattended=true
        if !activateRestoredSession() { unattendedRestore=nil; conn.unattended=false; return false }
        return true
    }
    private func startQuick(_ host: HostRec, password: String?) {
        session?.onEvent = nil
        conn.join(); session = nil; term?.session = nil
        flowHost = onboarding?.host ?? host
        conn.prepareQuickConnection(host,password:password)
        ended = false; failed = false; resetExit(); statusDot = Theme.dotPend
        guard let term else { return }
        let grid = term.sessionGrid()
        conn.start(rows:Int32(grid.rows),cols:Int32(grid.cols))
    }

    // ---------- 连接进度视图 ----------
    private func buildStageView() {
        let v = SSHConnectionPage()
        stagePage = v
        v.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            v.topAnchor.constraint(equalTo: view.topAnchor),
            v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let header = v.header
        // 头部：OS 图标瓦片 + 名称 + 地址（对齐 Linux hb-connect-view）
        let tile = osTile(conn.hostOS)
        let icon = NSView()
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 12
        icon.layer?.backgroundColor = tile.bg.color.cgColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconTile = icon
        let img = NSImageView(image: hbIcon(tile.icon, size: 18,
                                            tint: .white))
        img.translatesAutoresizingMaskIntoConstraints = false
        icon.addSubview(img)
        iconImg = img
        NSLayoutConstraint.activate([
            img.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
            img.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
        ])
        let nameL = InheritingTextField(labelWithString: title)
        nameL.font = .boldSystemFont(ofSize: 15)
        nameL.setAccessibilityIdentifier("conn-stage-name")
        nameL.lineBreakMode = .byTruncatingTail
        nameL.hbText = "inherit"
        nameL.translatesAutoresizingMaskIntoConstraints = false
        // 副标题 "SSH host:port"（对齐 Linux 头部）
        let sub = NSTextField(labelWithString: "SSH \(conn.targetDesc)")
        sub.setAccessibilityIdentifier("conn-stage-address")
        sub.font = .systemFont(ofSize: 12)
        sub.hbText = "text3"
        sub.lineBreakMode = .byTruncatingTail
        sub.translatesAutoresizingMaskIntoConstraints = false
        let hideB = HBtn(L("显示日志"), style: .gray, sm: true)
        hideB.target = self; hideB.action = #selector(toggleLog)
        hideB.translatesAutoresizingMaskIntoConstraints = false
        hideB.setAccessibilityIdentifier("conn-hidelog")
        hideB.constrainToContent(minimumWidth: 86)
        header.addSubview(icon); header.addSubview(nameL); header.addSubview(sub)
        header.addSubview(hideB)
        logCard = v.logCard
        hideBtn = hideB
        // 99ea8d6: Close is the only connection-page action.
        let close = HBtn(L("关闭"), style: .gray)
        close.target = self; close.action = #selector(closeSelf)
        close.setAccessibilityIdentifier("conn-stage-close")
        close.constrainToContent(minimumWidth: 76)
        stageFoot = [close]
        stageFoot.forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            v.actions.addSubview($0)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            icon.topAnchor.constraint(equalTo: header.topAnchor),
            icon.widthAnchor.constraint(equalToConstant: 42),
            icon.heightAnchor.constraint(equalToConstant: 42),
            nameL.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            nameL.topAnchor.constraint(equalTo: header.topAnchor, constant: 3),
            nameL.trailingAnchor.constraint(lessThanOrEqualTo: hideB.leadingAnchor, constant: -8),
            sub.leadingAnchor.constraint(equalTo: nameL.leadingAnchor),
            sub.topAnchor.constraint(equalTo: nameL.bottomAnchor, constant: 3),
            sub.trailingAnchor.constraint(lessThanOrEqualTo: hideB.leadingAnchor, constant: -8),
            hideB.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            hideB.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            close.topAnchor.constraint(equalTo: v.actions.topAnchor),
            close.leadingAnchor.constraint(equalTo: v.actions.leadingAnchor),

        ])
        v.setLogsHidden(true)
        stageView = v
        ViewEntrance.show(header,duration:0.26,offset:8)
        ViewEntrance.show(v.progress,duration:0.26,offset:8,delay:0.06)
        ViewEntrance.show(v.actions,duration:0.26,offset:8,delay:0.12)
    }
    @objc private func toggleLog() {
        let hide = !(logCard?.isHidden ?? false)
        stagePage?.setLogsHidden(hide)
        if !hide, let logCard {
            ViewEntrance.show(logCard,duration:0.32,offset:8,
                              timingFunction:CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1))
        }
        if let b = hideBtn as? HBtn {
            b.titleText = hide ? L("显示日志") : L("隐藏日志")
        }
    }
    private func flipErrDetails() {
        guard let det = errDet else { return }
        det.isHidden.toggle()
        errDetH?.isActive = det.isHidden
        stagePage?.needsLayout = true
    }
    @objc private func toggleErrDetails(_ b: NSButton) {
        flipErrDetails()
    }
    // 点击整行（标签）：同步三角钮的开合状态再翻页
    @objc private func toggleErrDetailsRow(_ g: NSClickGestureRecognizer) {
        if let b = expBtn { b.state = b.state == .on ? .off : .on }
        flipErrDetails()
    }
    @objc private func closeSelf() {
        // 关闭当前 tab（经窗口）
        if let w = view.window as? MainWindow {
            if let owner = w.tabs.first(where: { $0 === self || ($0 as? WsTab)?.ws.leavesList.contains(where: { $0 === self }) == true }) {
                w.closeTab(id:owner.id)
            }
        }
    }

    // ---------- ConnDelegate ----------
    func conn(_ c: ConnCtl, stage idx: Int, line: String, mark: Character) {
        if let onboarding { onboarding.append(line,stage:idx,error:mark == "e"); return }
        stageLines += line + "\n"
        stagePage?.append(line, error: mark == "e")
        if mark == "e" { stagePage?.progress.stop() }
        else { stagePage?.progress.advance(to: idx) }
    }
    func connSession(_ c: ConnCtl, _ s: Session) {
        connectedOnce = false
        session = s
        s.onEvent = { [weak self, weak s, weak term = self.term] ev in
            guard let self, let s, self.session === s else { return }
            var e = ev
            if self.conn.handleEvent(&e) { return }
            self.markdownEvent(ev)
            switch ev.type {
            case HB_SESS_EV_OUTPUT: term?.poke()
            case HB_SESS_EV_TITLE:
                let t = ev.text.str
                if !t.isEmpty { self.title = t }
            case HB_SESS_EV_BELL: term?.bell()
            case HB_SESS_EV_WATCH:
                if let h = ev.watch { self.handleWatchHit(h.pointee) }
            case HB_SESS_EV_COMMAND:
                if let t = ev.text { self.historyAdd(String(cString: t)) }
            case HB_SESS_EV_EXIT:
                self.statusDot = Theme.dotErr
                self.showEnded(code: ev.code)
            default: break
            }
        }
        term?.session = s
        applyWatch()
        applyHistoryEnabled()
        s.drain()
    }
    func connConnected(_ c: ConnCtl) {
        unattendedRestore=nil; c.unattended=false
        connectedOnce = true
        ended = false; failed = false
        resetExit()
        statusDot = Theme.dotOk
        if let onboarding, onboarding.phase != .connected {
            let savedID = onboarding.connected { [weak self, weak onboarding] in
                guard let self, let onboarding, self.onboarding === onboarding else { return }
                self.revealConnectedTerminal()
            }
            if let savedID { conn.hostId = savedID }
            flowHost = onboarding.host
            if onboarding.savedConnection { conn.useSavedHostAfterConnect(onboarding.host.id) }
            return
        }
        revealConnectedTerminal()
    }
    private func revealConnectedTerminal() {
        onboarding?.invalidate(); onboarding?.removeFromSuperview(); onboarding = nil
        conn.inlineHostKey = nil; conn.inlineSecret = nil
        stageView?.removeFromSuperview(); stageView = nil; stagePage = nil
        statusBar?.removeFromSuperview(); statusBar = nil
        term?.isHidden = false
        terminalTop?.constant = 0
        if recovering {
            recoveryConnected = true
            if !offlineBuffer.entries.isEmpty, bufferedTarget != conn.inputTargetIdentity {
                offlineBuffer.clear()
                OperationFeedback.info(L("连接目标已变化，旧的缓冲输入已丢弃。"), in: view)
            }
            if offlineBuffer.entries.isEmpty { term?.offlineInput = nil }
            showRecoveryBanner(connected: true)
        }
        if !suppressStartupSnippet,conn.allowStartupSnippet,let window = (view.window ?? conn.window) as? MainWindow {
            startupSnippet.send(hostID: conn.hostId, session: session, in: Vault.shared.vault) { [weak self] id in
                guard let self else { return }
                window.sendSnippet(id: id, to: self)
            }
        }
        onChange?()
        if let term { ViewEntrance.cancel(in:term);term.layer?.opacity = 1 }
        term?.poke()
        if !view.isHiddenOrHasHiddenAncestor,
           (wsLeaf?.tab as? WsTab)?.collaboration?.view.isHidden != false,
           wsLeaf == nil || (wsLeaf?.focusedLeaf === self && wsLeaf?.isFindOpen != true) {
            if view.window?.attachedSheet == nil { view.window?.makeFirstResponder(term) }
            if !standardRestoreNoticeShown,restorationSource?.kind == .ssh,restorationSource?.persistent == nil,!conn.persistentEnabled {
                standardRestoreNoticeShown=true
                OperationFeedback.info(L("已建立新的 SSH Shell。若之前使用 tmux，请手动执行 tmux attach；Harbor 不会自动附着。"),in:view)
            }
        }
    }
    func connFailed(_ c: ConnCtl, code: Int, title t: String,
                    details: String?) {
        if let source=unattendedRestore {
            unattendedRestore=nil; c.unattended=false; failed=false; statusDot=Theme.dotPend
            if let host=flowHost { installFlow(host) }
            let auth=[0,Int(HB_SSH_ERR_AUTH.rawValue),Int(HB_SSH_ERR_CANCELLED.rawValue),Int(HB_SSH_ERR_HOSTKEY_CHANGED.rawValue),Int(HB_SSH_ERR_HOSTKEY_REJECTED.rawValue)].contains(code)
            deferSessionStart(source:source,message:(auth ? L("已恢复 · 待认证") : L("已恢复 · 待连接"))+"\n"+t); return
        }
        failed = true
        statusDot = Theme.dotErr
        if let onboarding { onboarding.failed(t,details:details); return }
        statusBar?.removeFromSuperview(); statusBar = nil
        // Keep the real progress/log and Close reachable alongside the failure details.
        hideBtn?.isHidden = false
        // 人类可读提示行（对齐 Linux；libssh2 原文只在 ▸技术详情 里）
        var hintText: String?
        switch UInt32(bitPattern: Int32(code)) {
        case HB_SSH_ERR_AUTH.rawValue:
            hintText = L("服务器拒绝了凭据。检查用户名、密码或密钥后重试。")
        case HB_SSH_ERR_HOSTKEY_CHANGED.rawValue:
            hintText = L("为安全起见已阻断连接 —— 主机密钥与本地记录不符。")
        case HB_SSH_ERR_REFUSED.rawValue:
            hintText = L("目标端口拒绝连接。确认服务已启动、端口正确。")
        case HB_SSH_ERR_UNREACHABLE.rawValue, HB_SSH_ERR_RESOLVE.rawValue:
            hintText = L("无法到达主机。检查地址和网络连接。")
        case HB_SSH_ERR_TIMEOUT.rawValue:
            hintText = L("连接等待超时。检查网络或稍后重试。")
        default: break
        }
        guard let page = stagePage else {
            showReconnectFailure(title:t, hint:hintText, details:details ?? stageLines)
            return
        }
        let card = NSView()
        card.wantsLayer = true
        card.layer?.cornerRadius = 8
        card.layer?.hbBg = "pillErrBg"
        card.translatesAutoresizingMaskIntoConstraints = false
        card.frame.size.width = 430
        page.progress.stop()
        page.showError(card)
        let tl = NSTextField(labelWithString: t)
        tl.hbText = "pillErrFg"
        tl.font = .boldSystemFont(ofSize: 13)
        tl.translatesAutoresizingMaskIntoConstraints = false
        tl.setAccessibilityIdentifier("conn-error-title")
        card.addSubview(tl)
        var anchor: NSView = tl
        if let ht = hintText {
            let hl = NSTextField(wrappingLabelWithString: ht)
            hl.font = .systemFont(ofSize: 11)
            hl.hbText = "pillErrFg"
            hl.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(hl)
            NSLayoutConstraint.activate([
                hl.topAnchor.constraint(equalTo: tl.bottomAnchor,
                                        constant: 6),
                hl.leadingAnchor.constraint(equalTo: tl.leadingAnchor),
                hl.trailingAnchor.constraint(equalTo: card.trailingAnchor,
                                             constant: -16),
            ])
            anchor = hl
        }
        // ▸ 技术详情：三角 disclosure 钮 + 标签（对齐 Linux expander），
        // libssh2 原文只在展开后显示；标题不进按钮，避免渲染出杂散字形。
        let expB = NSButton(title: "", target: self,
                            action: #selector(toggleErrDetails))
        expB.bezelStyle = .disclosure
        expB.setButtonType(.pushOnPushOff)
        expB.translatesAutoresizingMaskIntoConstraints = false
        expB.setAccessibilityIdentifier("conn-error-exp")
        expBtn = expB
        let expL = NSTextField(labelWithString: L("技术详情"))
        expL.font = .systemFont(ofSize: 11)
        expL.hbText = "pillErrFg"
        expL.translatesAutoresizingMaskIntoConstraints = false
        let expRow = NSView()
        expRow.translatesAutoresizingMaskIntoConstraints = false
        expRow.addSubview(expB); expRow.addSubview(expL)
        expRow.addGestureRecognizer(NSClickGestureRecognizer(
            target: self, action: #selector(toggleErrDetailsRow(_:))))
        NSLayoutConstraint.activate([
            expB.leadingAnchor.constraint(equalTo: expRow.leadingAnchor),
            expB.topAnchor.constraint(equalTo: expRow.topAnchor),
            expB.bottomAnchor.constraint(equalTo: expRow.bottomAnchor),
            expL.leadingAnchor.constraint(equalTo: expB.trailingAnchor),
            expL.centerYAnchor.constraint(equalTo: expRow.centerYAnchor),
            expL.trailingAnchor.constraint(equalTo: expRow.trailingAnchor),
        ])
        card.addSubview(expRow)
        let det = NSTextField(wrappingLabelWithString: details ?? stageLines)
        det.font = .systemFont(ofSize: 11)
        det.hbText = "pillErrFg"
        det.isHidden = true
        det.translatesAutoresizingMaskIntoConstraints = false
        det.setAccessibilityIdentifier("conn-error-details")
        // 收起时 hidden 仍占布局空间 → 用高度约束压成 0，展开时放开。
        let detH = det.heightAnchor.constraint(equalToConstant: 0)
        detH.isActive = true
        errDet = det; errDetH = detH
        card.addSubview(det)
        NSLayoutConstraint.activate([
            tl.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            tl.leadingAnchor.constraint(equalTo: card.leadingAnchor,
                                        constant: 16),
            expRow.topAnchor.constraint(equalTo: anchor.bottomAnchor,
                                        constant: 6),
            expRow.leadingAnchor.constraint(equalTo: tl.leadingAnchor),
            det.topAnchor.constraint(equalTo: expRow.bottomAnchor,
                                     constant: 4),
            det.leadingAnchor.constraint(equalTo: tl.leadingAnchor),
            det.trailingAnchor.constraint(equalTo: card.trailingAnchor,
                                          constant: -16),
            det.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
        ])
    }
    func showReconnectFailure(title:String, hint:String?, details:String) {
        statusBar?.removeFromSuperview()
        recoveryBanner = nil
        let bar = TabNoticeBar(frame:.zero)
        bar.wantsLayer = true
        bar.layer?.hbBg = "pillErrBg"
        bar.setAccessibilityIdentifier("ssh-reconnect-failure")
        let summary = [title,hint].compactMap { $0 }.joined(separator:" · ")
        let label = NSTextField(labelWithString:summary)
        label.hbText = "pillErrFg"
        label.toolTip = summary
        label.setAccessibilityIdentifier("conn-error-title")
        let retryButton = HBtn(L("重新连接"),style:.primary,sm:true)
        retryButton.onTap = { [weak self,weak bar] in
            guard let self,let bar,self.statusBar === bar else { return }
            self.retry()
        }
        let info = HBtn(L("技术详情"),sm:true)
        info.onTap = { [weak bar] in
            guard let window = bar?.window else { return }
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = [hint,details].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator:"\n\n")
            alert.addButton(withTitle:L("完成"))
            DialogRegistry.shared.present(alert:alert,kind:"ssh-reconnect-details",in:window) { _ in }
        }
        let close = HBtn("",style:.ghost,sm:true,icon:"x")
        close.toolTip = L("关闭")
        close.setAccessibilityLabel(L("关闭"))
        close.setAccessibilityIdentifier("ssh-reconnect-close")
        close.onTap = { [weak self,weak bar] in
            guard let self,let bar,self.statusBar === bar else { return }
            bar.removeFromSuperview()
            self.statusBar = nil
            self.terminalTop?.constant = 0
            if !self.offlineBuffer.entries.isEmpty || self.offlineBuffer.full {
                self.showRecoveryBanner(connected:false)
            }
        }
        bar.installRow(message:label,trailing:[retryButton,info,close])
        bar.pin(to:view)
        terminalTop?.constant = bar.intrinsicContentSize.height
        statusBar = bar
    }
    func connDisconnected(_ c: ConnCtl) {
        statusDot = Theme.dotPend
        if offlineBuffer.entries.isEmpty { bufferedTarget = conn.inputTargetIdentity }
        recovering = true
        recoveryConnected = false
        term?.isHidden = false
        term?.offlineInput = { [weak self] event in
            guard let self else { return }
            self.offlineBuffer.append(event)
            let connected = self.recoveryConnected && self.session?.alive == true
            if let banner = self.recoveryBanner {
                banner.update(connected: connected, buffer: self.offlineBuffer)
            } else {
                self.showRecoveryBanner(connected: connected)
            }
        }
        showRecoveryBanner(connected: false)
    }
    private func showRecoveryBanner(connected: Bool) {
        statusBar?.removeFromSuperview()
        let banner = SSHRecoveryBanner();banner.persistent=conn.persistentEnabled
        recoveryBanner = banner
        banner.onClose = { [weak self, weak banner] in
            guard let self, let banner, self.statusBar === banner else { return }
            banner.removeFromSuperview()
            self.terminalTop?.constant = 0
            self.recoveryBanner = nil
            self.statusBar = nil
            guard !self.offlineBuffer.entries.isEmpty else { return }
            let button = HBtn(String(format:L("已缓冲 %d 项输入"), self.offlineBuffer.entries.count), sm:true)
            button.target = self
            button.action = #selector(self.expandRecovery(_:))
            button.constrainToContent()
            self.view.addSubview(button)
            NSLayoutConstraint.activate([
                button.trailingAnchor.constraint(equalTo:self.view.trailingAnchor,constant:-8),
                button.topAnchor.constraint(equalTo:self.view.topAnchor,constant:4)
            ])
            self.statusBar = button
        }
        banner.onSend = { [weak self] in self?.sendBufferedInput() }
        banner.onDiscard = { [weak self] in
            guard let self else { return }
            self.offlineBuffer.clear()
            if self.recoveryConnected && self.session?.alive == true { self.term?.offlineInput = nil }
            self.recoveryBanner?.update(connected: self.recoveryConnected && self.session?.alive == true, buffer: self.offlineBuffer)
        }
        banner.onRecoveryHelp = { [weak self] in
            guard let self, let window = self.view.window ?? self.conn.window else { return }
            let alert = NSAlert(); alert.messageText = L("SSH 会话模式与恢复")
            alert.informativeText = L("标准 SSH 重连后新建远端 Shell，保留的终端历史不表示原进程恢复。Harbor 持久会话需在主机编辑页显式启用开源远端组件；断线后恢复原进程与输出，关闭标签仅脱离。两种模式都不会自动发送断线期间缓冲的输入。可从标签菜单管理持久会话、接管或终止远端会话。")
            alert.addButton(withTitle: L("完成"))
            DialogRegistry.shared.present(alert: alert, kind: "ssh-recovery-help", in: window) { _ in }
        }
        banner.pin(to:view)
        terminalTop?.constant = banner.intrinsicContentSize.height
        statusBar = banner; banner.update(connected: connected, buffer: offlineBuffer)
    }
    @objc private func expandRecovery(_ sender:NSButton) {
        guard statusBar === sender else { return }
        showRecoveryBanner(connected: recoveryConnected && session?.alive == true)
    }
    private func sendBufferedInput() {
        guard recoveryConnected, let session, session.alive, let window = view.window ?? conn.window else { return }
        let identity = session.inputIdentity, context = session.inputContext(pane: wsLeafId), revision = offlineBuffer.revision
        guard context.allowed else { return }
        let alert = NSAlert(); alert.messageText = L("发送断线期间的输入？")
        alert.informativeText = conn.persistentEnabled ? L("这些输入可能包含命令和回车，将仅发送到此标签已恢复的远端会话。请确认当前程序和输入位置。") : L("这些输入可能包含命令和回车，将仅发送到此标签的新 Shell。请确认当前远端程序和输入位置；不会发送到其他分屏。")
        alert.addButton(withTitle: L("发送")); alert.addButton(withTitle: L("取消"))
        DialogRegistry.shared.present(alert: alert, kind: "ssh-buffer", in: window, requiresExplicitAction: true) { [weak self, weak session] accept in
            guard accept, let self, self.recoveryConnected, let session, self.session === session, session.inputIdentity == identity,
                  session.inputContext(pane: self.wsLeafId) == context else { return }
            if self.offlineBuffer.replay(to: session, revision: revision) { self.term?.offlineInput = nil }
            self.recoveryBanner?.update(connected: self.recoveryConnected && session.alive, buffer: self.offlineBuffer)
        }
    }
    func connExited(_ c: ConnCtl, code: Int, reason: String) {
        if let onboarding {
            guard onboarding.phase == .connected else { return }
            // Short-lived shells may EXIT during the visual completion. Flush
            // the handoff now so output and the reconnect action remain visible.
            revealConnectedTerminal()
        }
        statusDot = Theme.dotErr
        if failed { return }              // 失败卡片已覆盖
        if c.reconnectPending { return }  // 自动重连条已显示
        guard !ended else { return }
        if connectedOnce, code >= 0, Vault.shared.settingsBool("ssh_close_on_exit",true) {
            ended = true
            recordExit(code:Int32(code),reason:reason)
            let revision = sessionRevision
            // Let the current native event drain finish before freeing its
            // session. A reconnect or tab move must not close another owner.
            DispatchQueue.main.async { [weak self] in
                guard let self,self.ended,self.sessionRevision == revision else { return }
                if let workspace=self.wsLeaf,workspace.paneCount>1 {
                    _=workspace.closeLeaf(self.wsLeafId,preserveFocus:true)
                    return
                }
                if let window=(self.view.window ?? self.conn.window) as? MainWindow,
                   let owner=window.tabs.first(where:{ $0 === self || ($0 as? WsTab)?.ws.leavesList.contains(where:{ $0 === self }) == true }) {
                    window.closeTab(id:owner.id)
                } else {
                    self.ended=false
                    self.showEnded(code:Int32(code),reason:reason)
                }
            }
            return
        }
        showEnded(code: Int32(code), reason: reason)
    }
    func connOSInfo(_ c: ConnCtl, id: String, pretty: String) {
        flowHost?.os = id; flowHost?.osPretty = pretty
        onboarding?.updateDetectedSystem(id:id,pretty:pretty)
        // 探测到的系统写回主机对象 → 主机页 OS 图标（与 Linux 一致）；
        // 头部瓦片同步换色（连接视图存活期间）。
        if !id.isEmpty {
            let t = osTile(id)
            iconTile?.layer?.backgroundColor = t.bg.color.cgColor
            iconImg?.image = hbIcon(t.icon, size: 18, tint: .white)
        }
        if !id.isEmpty, let w = view.window as? MainWindow { w.refreshHosts() }
    }

    /// SSH 会话结束：重连条（不是 Local 的 已结束 条）。
    private func showEnded(code: Int32, reason: String = "") {
        guard !ended else { return }
        ended = true
        recordExit(code: code, reason: reason)
        guard wsLeaf == nil else { return }
        showStatus(L("会话已结束") + " (\(code)) · " + L("连接已断开"),
                   button: L("重新连接"), action: #selector(retry))
    }
    private func showStatus(_ text: String, button bt: String? = nil,
                            action: Selector? = nil) {
        statusBar?.removeFromSuperview()
        let b = TabNoticeBar(frame:.zero)
        b.wantsLayer = true
        b.layer?.hbBg = "pillWaitBg"
        let label = NSTextField(labelWithString:text)
        label.toolTip = text
        label.hbText = "text"
        label.setAccessibilityIdentifier("reconnect-status")
        var actions: [NSView] = []
        if let bt, let action {
            let button = HBtn(bt, style:.gray, sm:true)
            button.target = self
            button.action = action
            actions.append(button)
        }
        b.installRow(message:label, trailing:actions)
        b.pin(to:view)
        statusBar = b
    }

    @objc private func editHost() {
        guard let hid = connHostId else { return }
        (view.window as? MainWindow)?.editHostById(hid)
    }
    private var connHostId: String? {
        // hostId 存于 ConnCtl 内部；通过 vault 反查 title 不可靠，
        // 这里直接给 ConnCtl 暴露的 id。
        return conn.hostId
    }
    func openPersistentSession() { PersistentSessionPanel.present(for:self,in:view.window ?? conn.window) }
    func restartPersistentSession() { retry() }
    @objc private func retry() {
        if let onboarding {
            onboarding.startOver(); return
        }
        stageView?.removeFromSuperview(); stageView = nil; stagePage = nil
        statusBar?.removeFromSuperview(); statusBar = nil
        resetExit(); ended = false; failed = false; stageLines = ""
        terminalTop?.constant = 0
        if let flowHost {
            conn.resetTemporaryTrust(); installFlow(flowHost); term?.isHidden = true
            onboarding?.beginConnection()
        } else { buildStageView(); conn.reconnectNow() }
    }

    override var running: Bool { session?.alive ?? false }
    @objc override func restart() { retry() }
    override func kill() {
        fileDrop.invalidate()
        markdownPreview?.invalidate()
        term?.offlineInput = nil; offlineBuffer.clear(); recoveryBanner = nil
        onboarding?.invalidate()
        conn.cancel()
        conn.join()
        super.kill()
    }

    // ---- Workspace 叶钩子 ----
    override var isSSHLeaf: Bool { true }
    override var watchHost: String { hostDisplayName }
    override var wsIconName: String { onboarding != nil ? "server" : osTile(conn.hostOS).icon }
    override var wsHeadIconName:String { "ubuntu" }
    override var wsBarTitle: String {
        conn.shareHost.isEmpty ? title
            : "ssh \(conn.sshUser)@\(conn.shareHost)"
    }
    var hostDisplayName: String {
        let host=onboarding?.host ?? flowHost
        return host?.label ?? (conn.shareHost.isEmpty ? connectionTitle : conn.shareHost)
    }
    override var wsHeadTitle: String {
        let host=onboarding?.host ?? flowHost
        let name=hostDisplayName
        let user=conn.sshUser.isEmpty ? host?.user ?? "" : conn.sshUser
        // root is the prototype's display placeholder, not a login default.
        return "\(name) · ssh, \(user.isEmpty ? "root" : user)"
    }
    override var wsHostId: String? { conn.hostId }
    override var wsDragTitle:String { flowHost?.label ?? connectionTitle }
    override var wsDead: Bool {
        ended || failed || (session != nil && !session!.alive)
    }
    /// 分屏克隆：同 host（或 quick target）新连接（对齐 clone_page）。
    /// 未启动 —— Workspace 布局定稿后经 startSession() 连接。
    override func wsClone() -> TermTab? {
        SSHTab(hostId: conn.hostId, quickTarget: conn.quickTarget,
               window: view.window, title: title)
    }
    override func startSession() { connect() }
}

extension NSView {
    func findPage<T: NSView>(_ t: T.Type) -> T? {
        for s in subviews { if let m = s as? T { return m }
            if let r = s.findPage(t) { return r } }
        return nil
    }
}
