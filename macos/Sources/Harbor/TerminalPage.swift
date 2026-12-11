import AppKit
import CHarbor
import HarborKit

// ---------- Tab ----------
class TermTab: NSObject {
    private(set) var id = UUID()
    func adoptEmptyTabIdentity(_ id: UUID) {
        precondition(allSessions.isEmpty)
        self.id = id
    }
    var notificationTargetIDs: [UUID] { [id] }
    /// 工作区叶 id（对齐 Linux WsNode.page）——会话页在 Workspace 里的身份。
    private(set) var wsLeafId = UUID()
    func adoptPaneIdentity(_ id: UUID) { precondition(wsLeaf == nil); wsLeafId = id }
    /// 所属工作区；nil = pinned 页或尚未入区。
    weak var wsLeaf: Workspace?
    /// pinned 页（Vault/SFTP）：不可关、strip 画图标不画 ×。
    var closable = true
    var iconName: String? { didSet { if oldValue != iconName { notifyMetadataChanged() } } }
    private var generatedTitle: String
    private(set) var customTitle: String?
    var generatedTitleForSnapshot: String { generatedTitle }
    func restoreTitle(generated: String,custom: String?) {
        generatedTitle = generated; customTitle = custom; notifyMetadataChanged()
    }
    var title: String {
        get { customTitle ?? generatedTitle }
        set {
            guard generatedTitle != newValue else { return }
            let previous = title
            generatedTitle = newValue
            if previous != title { notifyMetadataChanged() }
        }
    }
    @discardableResult
    func rename(_ draft: String) -> Bool {
        let value = String(draft.prefix(40)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value != title else { return false }
        customTitle = value; notifyMetadataChanged(); return true
    }
    var statusDot: Theme.RGBA = Theme.dotPend { didSet { if oldValue != statusDot { notifyMetadataChanged() } } }
    /// FR-12：本叶 session 正被共享 → tab 蓝点（对齐 tab dot "share"）。
    var shareOn = false { didSet { if oldValue != shareOn { notifyMetadataChanged() } } }
    var view: NSView
    private(set) var sessionRevision: UInt64 = 0
    var session: Session? {
        didSet {
            guard oldValue !== session else { return }
            sessionRevision &+= 1
            withMetadataUpdates {
                refreshShare(); refreshRecordingIndicator()
                notifyMetadataChanged()
            }
        }
    }
    var term: TerminalView?
    var stateDefaultAction: NSButton? { restoreButton }
    private var restoreGate: NSView?
    private var restoreButton: HBtn?
    private var restoreMessage:String?
    private(set) var restorationSource: SessionLayout.Pane?
    var restorationPending: Bool { restoreGate != nil }
    var initialWorkingDirectory: String?
    var requiresExplicitRestoredStart:Bool { false }
    func deferSessionStart(source: SessionLayout.Pane? = nil,message:String? = nil) {
        restoreMessage=message
        restorationSource = source; initialWorkingDirectory = source?.cwd
        let gate = NSView(); gate.wantsLayer = true; gate.layer?.hbBg = "content"
        gate.setAccessibilityIdentifier("session-restore-gate")
        var detail=message ?? (requiresExplicitRestoredStart ? L("已恢复 · Agent 待启动") : L("已恢复 · 待连接"))
        if source?.kind == .ssh,source?.persistent == nil {
            detail += "\n"+L("重新连接将创建新的 Shell；若之前使用 tmux，请手动执行 tmux attach。")
        }
        let label = vWrappedLabel(detail,font:.systemFont(ofSize:13),token:"text2")
        label.setAccessibilityIdentifier("session-restore-detail")
        label.alignment = .center
        let button = HBtn(requiresExplicitRestoredStart ? L("启动成员") : L("连接"),style:.primary)
        button.setAccessibilityIdentifier("session-restore-connect")
        button.onTap = { [weak self] in self?.activateRestoredSession(explicit:true) }
        let stack = NSStackView(views:[label,button]); stack.orientation = .vertical; stack.spacing = 12; stack.alignment = .centerX
        stack.translatesAutoresizingMaskIntoConstraints = false; gate.addSubview(stack)
        gate.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(gate)
        NSLayoutConstraint.activate([
            gate.leadingAnchor.constraint(equalTo:view.leadingAnchor),gate.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            gate.topAnchor.constraint(equalTo:view.topAnchor),gate.bottomAnchor.constraint(equalTo:view.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo:gate.centerXAnchor),stack.centerYAnchor.constraint(equalTo:gate.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo:gate.widthAnchor,multiplier:0.92)])
        restoreGate?.removeFromSuperview(); restoreGate = gate; restoreButton = button
        statusDot = Theme.dotPend
        notifyMetadataChanged()
    }
    @discardableResult func activateRestoredSession(explicit:Bool = false) -> Bool {
        guard restorationPending,view.window != nil,!requiresExplicitRestoredStart || explicit else { return false }
        restoreGate?.removeFromSuperview(); restoreGate = nil; restoreButton = nil
        restoreMessage=nil
        startSession(); notifyMetadataChanged(); return true
    }
    private(set) var markdownPreview: TerminalMarkdownPreview?
    var markdown: TerminalMarkdownPreview {
        if let markdownPreview { return markdownPreview }
        let preview = TerminalMarkdownPreview(leaf:self); markdownPreview = preview; return preview
    }
    func wireMarkdown() {
        term?.onCommandSubmit = { [weak self] command in self?.markdown.submitted(command) }
        term?.onMarkdownPath = { [weak self] path in self?.markdown.openPath(path) }
    }
    func markdownEvent(_ event:hb_sess_event) {
        if event.type == HB_SESS_EV_COMMAND || event.type == HB_SESS_EV_OSC133 { markdown.receive(event) }
        else { markdownPreview?.receive(event) }
    }
    var onChange: (() -> Void)?
    private var metadataUpdateDepth = 0
    private var metadataChanged = false
    func notifyMetadataChanged() {
        SessionLayoutEvents.changed()
        if metadataUpdateDepth > 0 { metadataChanged = true }
        else { onChange?() }
    }
    func withMetadataUpdates(_ body: () -> Void) {
        metadataUpdateDepth += 1
        defer {
            metadataUpdateDepth -= 1
            if metadataUpdateDepth == 0, metadataChanged {
                metadataChanged = false
                onChange?()
            }
        }
        body()
    }
    /// Window-owned prompts follow the existing session when its tab moves.
    func didMove(to window:MainWindow) {}
    var onExit: ((Int32) -> Void)?
    private var exitBar: NSView?
    private(set) var terminalExitCode: Int32?
    private(set) var terminalExitReason = ""
    @discardableResult
    func recordExit(code: Int32, reason: String = "") -> Bool {
        guard terminalExitCode == nil else { return false }
        terminalExitCode = code
        terminalExitReason = reason
        notifyMetadataChanged()
        onExit?(code)
        return true
    }
    func resetExit() { terminalExitCode = nil; terminalExitReason = "" }
    var terminalExitSummary: String? {
        guard let code = terminalExitCode else { return nil }
        let summary = String(format: L("退出码: %d"), code)
        return terminalExitReason.isEmpty ? summary : summary + " · " + terminalExitReason
    }
    private var recordingIndicator:HBtn?
    var recordingOn:Bool { guard let pointer=session?.sess else { return false };return hb_session_recording(pointer) }
    func refreshRecordingIndicator() {
        guard !(self is WsTab) else { return }
        if recordingOn {
            if recordingIndicator == nil {
                let button=HBtn(L("● 录制中 · 停止"),style:.danger,sm:true);button.setAccessibilityIdentifier("terminal-recording-indicator")
                button.onTap={ [weak self] in guard let pointer=self?.session?.sess else { return };hb_session_record_stop(pointer) }
                button.constrainToContent();view.addSubview(button)
                NSLayoutConstraint.activate([button.topAnchor.constraint(equalTo:view.topAnchor,constant:6),button.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-8)])
                recordingIndicator=button
            }
        } else { recordingIndicator?.removeFromSuperview();recordingIndicator=nil }
        notifyMetadataChanged()
    }
    private var shareObs: [NSObjectProtocol] = []

    // ---- FR-12 owner wire（对齐 hb_share_owner_wire） ----
    /// 共享对话框标题/主机：Local=页标题+localhost；SSHTab 覆盖。
    var shareTitle: String { title }
    var shareHost: String { "localhost" }
    /// 本叶 session 是否正被共享（含 starting）。
    var shareId: String? {
        session.flatMap { ShareService.shared.shareForSession($0) }
    }
    private func wireShare() {
        guard shareObs.isEmpty else { return }
        let nc = NotificationCenter.default
        shareObs.append(nc.addObserver(forName:Session.recordingChanged,object:nil,queue:.main) { [weak self] notification in
            guard let self,let changed=notification.object as? Session,self.session === changed,!(self is WsTab) else { return }
            self.refreshRecordingIndicator()
            let code=notification.userInfo?["code"] as? Int ?? 0,path=notification.userInfo?["path"] as? String ?? ""
            let title=code < 0 ? L("录制未完成，请查看文件及错误信息") : code == 2 ? L("已取消录制，未创建文件") : code == 1 ? L("正在录制终端输出") : L("录制已保存")
            OperationFeedback.info(title+"\n"+path+(code < 0 ? "\n"+(notification.userInfo?["error"] as? String ?? "") : ""),in:self.view,kind:code < 0 ? .err : code == 2 ? .info : .ok)
        })
        shareObs.append(nc.addObserver(
            forName: ShareService.nChanged, object: nil,
            queue: .main) { [weak self] _ in self?.refreshShare() })
        shareObs.append(nc.addObserver(
            forName: ShareService.nOwnerEvent, object: nil,
            queue: .main) { [weak self] n in self?.onShareEv(n) })
    }
    func refreshShare() {
        guard session != nil else { setShareOn(false); return }
        wireShare()
        let sid = shareId
        setShareOn(session.map { ShareService.shared.sessionShared($0) } ?? false)
        // bind_tab：视图卡片点击 → 切到本叶所在 tab
        if let sid, let t = wsLeaf?.tab {
            ShareService.shared.bindTab(sid, t)
        }
    }
    private func setShareOn(_ on: Bool) {
        if shareOn != on { shareOn = on }
        wsLeaf?.syncShareState()
    }
    /// 对齐 hb-share-owner.c on_owner_event → 应用内通知。
    private func onShareEv(_ n: Notification) {
        guard let sid = n.object as? String, sid == shareId,
              let ev = n.userInfo?["ev"] as? ShareService.ShareEv
        else { return }
        let who = ev.device.isEmpty
            ? (ev.name.isEmpty ? "guest" : ev.name) : ev.device
        switch ev.type {
        case HB_SH_EV_JOINED, HB_SH_EV_PAKE_OK:
            let collab = ShareService.shared.mode(sid)
                == HB_SHARE_COLLAB
            NotifyCenter.shared.post(
                kind: "share", title: String(format: L("%@ 加入共享"), who),
                body: collab ? L("正在协作") : L("正在观看"),
                targetID: nil)
        case HB_SH_EV_LEFT:
            NotifyCenter.shared.post(
                kind: "share", title: String(format: L("%@ 离开"), who),
                body: "", targetID: nil)
        default: break
        }
    }

    var sessionListState: SessionListState {
        if restorationPending { return .ready }
        if terminalExitCode != nil { return .ended }
        guard let session else { return .connecting }
        switch session.inputContext(pane: wsLeafId).state {
        case .ended: return .ended
        case .connecting: return .connecting
        case .idle: return .idle
        case .busy: return .busy
        case .sensitive: return .sensitive
        case .unknown: return .ready
        }
    }
    var sessionListDetail: String { restorationPending ? restoreMessage ?? (requiresExplicitRestoredStart ? L("已恢复 · Agent 待启动") : L("已恢复 · 待连接")) : sessionListState.label }
    var sessionListIcon: String { "local" }
    var sessionListShared: Bool { shareOn }

    // ---- Workspace 叶钩子（对齐 Linux HbSessionPage 的面） ----
    /// Standalone tab/legacy toolbar icon retains actual platform routing.
    var wsIconName: String { "local" }
    /// Pane headers use protocol glyphs independently of standalone OS tiles.
    var wsHeadIconName:String { "terminal" }
    /// pane-head 标题。
    var wsTitle: String { title }
    /// term-toolbar tt-title（prototype：Local · zsh / ssh user@host）。
    var wsBarTitle: String {
        let sh = (ProcessInfo.processInfo.environment["SHELL"]
            as NSString?)?.lastPathComponent ?? "zsh"
        return "\(L("本地")) · \(sh)"
    }
    /// pane-head 文案（prototype：name · ssh, user）。
    var wsHeadTitle: String {
        let shell=(ProcessInfo.processInfo.environment["SHELL"] as NSString?)?.lastPathComponent ?? "zsh"
        return L("Local")+" · "+shell
    }
    var wsDragTitle: String { wsBarTitle }
    /// 切走 tab 时收起页级浮层（hosts drawer 等）。
    func dismissOverlays() { markdownPreview?.close(restoreFocus:false) }
    func dismissDrawer() -> Bool { false }
    /// snippet scope / watch 主机规则用的 host id；Local → nil。
    var wsHostId: String? { nil }
    var originatingHostID: String?
    var referencedHostIDs: Set<String> { Set([wsHostId, originatingHostID].compactMap { $0 }) }

    /// 工作区叶覆盖返回全部叶 session；会话页返回自身。
    var allSessions: [Session] { session.map { [$0] } ?? [] }
    /// FR-08 shell history：settings.history_enabled（默认开）。
    func applyHistoryEnabled() {
        let on = Vault.shared.settingsBool("history_enabled", true)
        for s in allSessions { hb_session_set_history(s.sess, on) }
    }
    /// HB_SESS_EV_COMMAND → vault history（密码已被 core OSC133/启发式过滤）。
    func historyAdd(_ text: String) {
        guard let v = Vault.shared.vault, !text.isEmpty else { return }
        if let h = wsHostId {
            h.withCString { _ = hb_vault_history_add(v, $0, text) }
        } else {
            _ = hb_vault_history_add(v, nil, text)
        }
    }
    /// SSH 叶（watch 默认开、SSH 图标）；SSHTab 覆盖为 true。
    var isSSHLeaf: Bool { false }
    /// 会话已死（pane-head 出重连钮）。
    var wsDead: Bool { terminalExitCode != nil || (session.map { !$0.alive } ?? false) }
    /// 全部终端（WsTab 覆盖 → 各 pane）。
    var allTerms: [TerminalView] { term.map { [$0] } ?? [] }
    /// pane-head 重连钮；Local = 重启 shell，SSH = 重连。
    func wsReconnect() { restart() }
    /// 分屏克隆：Local → 新本地终端；SSHTab 覆盖 → 同 host 新连接。
    /// 返回未启动的叶 —— session 由 Workspace 在 pane 布局
    /// 定稿后经 startSession() 按真实 frame 启动。
    func wsClone() -> TermTab? {
        return TermTab.local(rows: 24, cols: 80)
    }
    /// pane/首启布局后按真实 frame 启 session（对齐 linux
    /// realize-then-spawn；SSHTab 覆盖为 connect()）。
    /// term 此时已有真实 bounds → rows()/cols() 有效。
    func startSession() { start() }
    /// 监控设置对话框（对齐 hb_watch_ui_open）。
    func openWatch() { WatchDialog.present(leaf: self) }

    // ---- 终端内查找 ⌘F（单 pane tab；WsTab 覆盖 → Workspace.findHost） ----
    /// 浮在终端顶部的查找条（对齐 linux find bar 覆盖层）。
    private var singleFindBar: FindBar?
    private var singleFindTerm: TerminalView?
    var isFindOpen: Bool { singleFindTerm != nil }

    func openFind() {
        guard let t = term else { return }
        let b: FindBar
        if let old = singleFindBar { b = old }
        else {
            b = FindBar()
            b.onClose = { [weak self] in self?.closeFind() }
            b.translatesAutoresizingMaskIntoConstraints = false
            singleFindBar = b
        }
        if b.superview == nil {
            view.addSubview(b)
            NSLayoutConstraint.activate([
                b.leadingAnchor.constraint(
                    equalTo: view.leadingAnchor),
                b.trailingAnchor.constraint(
                    equalTo: view.trailingAnchor),
                b.topAnchor.constraint(equalTo: view.topAnchor),
                b.heightAnchor.constraint(equalToConstant: FindBar.height),
            ])
        }
        singleFindTerm?.findClear()
        singleFindTerm?.onFindClose = nil
        singleFindTerm = t
        b.bind(t)
        b.open()
        t.onFindClose = { [weak self] in self?.closeFind() }
    }
    func closeFind() {
        singleFindTerm?.findClear()
        singleFindTerm?.onFindClose = nil
        singleFindTerm = nil
        singleFindBar?.removeFromSuperview()
        if let t = term { view.window?.makeFirstResponder(t) }
    }
    /// dev hook：设 find needle
    func devFindSet(_ s: String) {
        if singleFindTerm == nil { openFind() }
        singleFindBar?.devSet(s)
    }
    /// dev hook：上/下一条
    func devFindStep(_ dir: Int) { singleFindBar?.devStep(dir) }
    /// dev hook：find 计数 n/总数（""=未开）
    var findCountText: String {
        singleFindTerm == nil ? "" : (singleFindBar?.countText ?? "")
    }

    // ---- 完成监控状态（对齐 hb-term-page/hb-ssh-page watch_*） ----
    /// 开关：SSH 默认 settings.watch_default_ssh(true)，
    /// Local → watch_default_local(false)。SSH leaf 由 SSHTab 覆盖。
    lazy var watchOn: Bool = WatchCtl.defaultOn(isSSH: isSSHLeaf)
    lazy var watchSignals: UInt32 = WatchCtl.leafSignals()
    /// 角标："ok"✓绿 / "err"×红 / "pending"●琥珀（对齐 watch dot）。
    private(set) var watchBadgeRevision: UInt64 = 0
    var watchBadge: String? { didSet {
        // A repeated hit still supersedes the previous timeout, even though
        // the displayed glyph does not need to be published again.
        watchBadgeRevision &+= 1
        if oldValue != watchBadge { notifyMetadataChanged() }
    } }
    func clearWatchBadge(ifRevision revision: UInt64) {
        guard watchBadgeRevision == revision else { return }
        watchBadge = nil
    }
    /// 挂/摘引擎（session 建立后调用）。
    func applyWatch() {
        WatchCtl.apply(session?.sess, on: watchOn,
                       hostId: wsHostId, signals: watchSignals)
    }
    /// HB_SESS_EV_WATCH → 路由（通知中心 + 角标 + 系统通知接缝）。
    func handleWatchHit(_ hit: hb_watch_hit) {
        WatchRoute.route(leaf: self, hit: hit)
    }
    /// WsTab 覆盖：焦点叶变化 → tab 外观同步。普通叶为空实现。
    func syncFromWorkspace() {}

    init(title: String, view: NSView) { self.generatedTitle = title; self.view = view }

    static func local(rows: Int32, cols: Int32) -> TermTab {
        let t = TermTab(title: L("本地终端"), view: NSView())
        t.setupLocalTerminal(); t.statusDot = Theme.dotOk
        return t
    }
    func setupLocalTerminal() {
        let term = TerminalView()
        term.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(term)
        self.term = term; wireMarkdown()
        NSLayoutConstraint.activate([
            term.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            term.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            term.topAnchor.constraint(equalTo: view.topAnchor),
            term.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    func start(reuse: OpaquePointer? = nil) {
        guard let term else { return }
        resetExit()
        let sb = Int32(Vault.shared.setting("scrollback") ?? "10000")
            ?? 10000
        let grid = term.sessionGrid()
        let s = Session(rows: Int32(grid.rows), cols: Int32(grid.cols),
                        scrollback: sb, reuse: reuse,directory:initialWorkingDirectory)
        installLocalSession(s)
    }
    func installLocalSession(_ s:Session) {
        guard let term else { s.free_(); return }
        s.onEvent = { [weak self, weak term] ev in
            guard let self else { return }
            self.markdownEvent(ev)
            switch ev.type {
            case HB_SESS_EV_OUTPUT: term?.poke()
            case HB_SESS_EV_TITLE:
                if let c = ev.text {
                    let t = String(cString: c)
                    if !t.isEmpty { self.title = t }
                }
            case HB_SESS_EV_BELL: term?.bell()
            case HB_SESS_EV_WATCH:
                if let h = ev.watch { self.handleWatchHit(h.pointee) }
            case HB_SESS_EV_COMMAND:
                if let t = ev.text { self.historyAdd(String(cString: t)) }
            case HB_SESS_EV_EXIT:
                let code = ev.code
                self.statusDot = Theme.dotErr
                self.showExit(code: Int32(code))
            default: break
            }
        }
        term.session = s
        session = s
        applyWatch()
        applyHistoryEnabled()
        s.drain()
    }

    func showExit(code: Int32, reason: String = "") {
        guard recordExit(code: code, reason: reason), wsLeaf == nil, let term, exitBar == nil else { return }
        let bar = NSView()
        bar.setAccessibilityIdentifier("term-exit-bar")
        bar.wantsLayer = true
        bar.layer?.hbBg = "subtle"
        let lbl = NSTextField(labelWithString:
            L("已结束") + " (\(code))" + (reason.isEmpty ? "" : " · " + reason))
        lbl.font = .systemFont(ofSize: 12)
        lbl.hbText = "text"
        let btn = HBtn(L("重新启动"), style: .primary)
        btn.target = self; btn.action = #selector(restart)
        btn.setAccessibilityIdentifier("term-restart")
        btn.constrainToContent(minimumWidth: 72)
        bar.translatesAutoresizingMaskIntoConstraints = false
        lbl.translatesAutoresizingMaskIntoConstraints = false
        btn.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(lbl); bar.addSubview(btn)
        term.superview?.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: term.superview!.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: term.superview!.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: term.superview!.bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: 48),
            lbl.leadingAnchor.constraint(equalTo: bar.leadingAnchor,
                                         constant: 12),
            lbl.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            lbl.trailingAnchor.constraint(lessThanOrEqualTo: btn.leadingAnchor, constant: -12),
            btn.trailingAnchor.constraint(equalTo: bar.trailingAnchor,
                                          constant: -12),
            btn.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
        exitBar = bar
    }
    @objc func restart() {
        let v = session?.stealVt()
        session?.free_()
        exitBar?.removeFromSuperview(); exitBar = nil
        statusDot = Theme.dotOk
        title = L("本地终端")
        start(reuse: v)
    }
    var running: Bool { session?.alive ?? false }
    /// M8 托盘计数：本 tab 贡献的在线会话数
    /// （linux hb_window_online_count 的 per-tab 分支）。
    var onlineCount: Int { (session?.alive ?? false) ? 1 : 0 }
    /// M8 托盘"全部断开"：hb_session_close（tab 保留、日志收尾）。
    func disconnect() { session?.close() }
    /// M8 休眠唤醒重连白名单：SSH/Local 页 restart() 即重连；
    /// pinned/共享/桌面页各有路径（或不可重连）→ 覆盖为 false。
    var wakeReconnectable: Bool { true }
    /// 终止会话并 join 线程（关 tab / 退出时）。
    func kill() {
        markdownPreview?.invalidate()
        for o in shareObs { NotificationCenter.default.removeObserver(o) }
        shareObs = []
        session?.free_()
    }
}

/// 工作区 tab：tabs[] 里的会话页包装（对齐 Linux tab→workspace 壳）。
/// term/session/title/statusDot 同步自焦点叶；running 为任一叶存活。
final class WsTab: TermTab {
    private(set) var collaboration:CollaborationWorkspace?
    @discardableResult func enableCollaboration(directory:URL? = nil,helperExecutable:URL? = nil) throws -> CollaborationWorkspace {
        if let collaboration { return collaboration }
        let controller=try CollaborationWorkspace(owner:self,directory:directory,helperExecutable:helperExecutable)
        collaboration=controller; controller.view.translatesAutoresizingMaskIntoConstraints=false; view.addSubview(controller.view)
        NSLayoutConstraint.activate([controller.view.leadingAnchor.constraint(equalTo:view.leadingAnchor),controller.view.trailingAnchor.constraint(equalTo:view.trailingAnchor),controller.view.topAnchor.constraint(equalTo:view.topAnchor),controller.view.bottomAnchor.constraint(equalTo:view.bottomAnchor)])
        ws.collaborationChanged(); return controller
    }
    override var stateDefaultAction: NSButton? { if let collaboration,!collaboration.view.isHidden { return collaboration.terminalButton }; return ws.focusedLeaf?.stateDefaultAction }
    override func dismissOverlays() { ws.leavesList.forEach { $0.dismissOverlays() } }
    override func didMove(to window:MainWindow) { ws.leavesList.forEach { $0.didMove(to:window) } }
    override var sessionListState: SessionListState {
        if collaboration != nil,ws.leavesList.allSatisfy({ $0 is WorkspacePickerTab }) { return .ready }
        let states = ws.leavesList.map(\.sessionListState)
        if states.allSatisfy({ $0 == .ended }) { return .ended }
        if states.allSatisfy({ $0 == .failed || $0 == .ended }) { return .failed }
        if states.allSatisfy({ $0 == .connecting }) { return .connecting }
        if states.contains(.busy) { return .busy }
        return !ws.isWorkspace ? ws.focusedLeaf?.sessionListState ?? .connecting : .ready
    }
    override var sessionListDetail: String {
        if !ws.isWorkspace { return ws.focusedLeaf?.sessionListDetail ?? sessionListState.label }
        let mode = ws.broadcast ? L("广播 开") : L("独立输入")
        return String(format: L("%d 分屏 · %@"), ws.paneCount, mode) + " · " + sessionListState.label
    }
    override var sessionListIcon: String { ws.focusedLeaf?.sessionListIcon ?? "local" }
    override var sessionListShared: Bool { ws.leavesList.contains { $0.sessionListShared } }
    override var notificationTargetIDs: [UUID] { [id] + ws.leavesList.map(\.id) }
    override var allSessions: [Session] {
        ws.leavesList.compactMap { $0.session } }
    override var referencedHostIDs: Set<String> {
        Set(ws.leavesList.flatMap { $0.referencedHostIDs })
    }
    let ws: Workspace

    init(leaf: TermTab, metadataVisibility: (() -> Bool)? = nil) {
        ws = Workspace(seed: leaf, metadataVisibility: metadataVisibility)
        super.init(title: leaf.title, view: ws.view)
        ws.tab = self
        syncFromWorkspace()
    }
    init(restoring leaves:[TermTab],model:WsModel,title:String,workspaceMode:Bool = false) {
        precondition(!leaves.isEmpty)
        ws = Workspace(seed:leaves[0],restoredModel:model,additionalSeeds:Array(leaves.dropFirst()),restoreWorkspaceMode:workspaceMode)
        super.init(title:title,view:ws.view); ws.tab = self
        iconName = leaves.count > 1 ? "cols" : nil
        syncFromWorkspace()
    }
    /// Workspace 选择器：多目标一次性铺一行（对齐 hb_window_open_workspace）。
    init(leaves: [TermTab], balanced: Bool = false) {
        ws = Workspace(seed: leaves[0])
        for (i, l) in leaves.enumerated() where i > 0 {
            ws.addPane(l, horizontal: true,
                       frac: 1.0 / Float(leaves.count - i + 1))
        }
        if balanced { ws.balancePanes() }
        if let first = ws.leafById(leaves[0].wsLeafId) { ws.focus(first, grab: false) }
        super.init(title: L("工作区"), view: ws.view)
        ws.tab = self
        iconName = leaves.count > 1 ? "cols" : nil
        syncFromWorkspace()
    }

    override var running: Bool { ws.anyRunning }
    override var allTerms: [TerminalView] { ws.allTerms }
    /// linux hb_workspace_online：每个存活叶 +1。
    override var onlineCount: Int {
        ws.leavesList.reduce(0) { $0 + $1.onlineCount }
    }
    /// linux hb_workspace_disconnect_all：逐叶 close（不 free）。
    override func disconnect() {
        ws.leavesList.forEach { $0.disconnect() }
    }
    /// 唤醒重连按叶处理（SleepPolicy 直接收叶），WsTab 壳不参与。
    override var wakeReconnectable: Bool { false }
    override func kill() { collaboration?.close(); ws.killAll() }

    // ---- ⌘F 转发到 Workspace（焦点 pane 的 find bar） ----
    override func openFind() { ws.openFind() }
    override var isFindOpen: Bool { ws.isFindOpen }
    override func closeFind() { ws.closeFind() }
    override func devFindSet(_ s: String) { ws.devFindSet(s) }
    override func devFindStep(_ dir: Int) { ws.devFindStep(dir) }
    override var findCountText: String { ws.findCountText }

    /// tab 角标：任一叶有 badge → 最严重者优先（err>pending>ok）。
    var badgeGlyph: (String, NSColor)? {
        var best: String?
        for l in ws.leavesList {
            guard let b = l.watchBadge else { continue }
            if b == "err" { best = "err"; break }
            if best != "pending" { best = b }
        }
        switch best {
        case "err":     return ("×", Theme.red.color)
        case "pending": return ("●", Theme.amber.color)
        case "ok":      return ("✓", Theme.green.color)
        default:        return nil
        }
    }

    private struct WorkspaceMetadata: Equatable {
        let focused: UUID?
        let watching: Bool
        let badge: String?
    }
    private var workspaceMetadata: WorkspaceMetadata?
    override func refreshShare() {
        // A workspace's dot represents every pane, not just the focused session.
        shareOn = ws.leavesList.contains { $0.shareOn }
    }
    /// Model identity remains synchronous; observers receive one consistent
    /// summary instead of separate session/title/share assignments.
    override func syncFromWorkspace() {
        withMetadataUpdates {
            let f = ws.focusedLeaf
            term = f?.term
            session = f?.session
            statusDot = f?.statusDot ?? Theme.dotPend
            if ws.isWorkspace {
                title = L("工作区")
                iconName = "cols"
            } else {
                title = f?.title ?? title
                iconName = f?.wsIconName
            }
            refreshShare()
            let current = WorkspaceMetadata(focused: f?.wsLeafId, watching: f?.watchOn ?? false, badge: badgeGlyph?.0)
            if current != workspaceMetadata {
                workspaceMetadata = current
                notifyMetadataChanged()
            }
        }
    }
}
