import AppKit
import CHarbor
import HarborKit

// ---------- 主窗口 ----------
final class MainWindow: NSWindow, NSWindowDelegate {
    var markdownPinned = false
    let strip = TabStrip()
    let dockPreview = WorkspaceDockPreview()
    let paneDragFeedback = WorkspacePaneDragFeedback()
    let tabDragGhost = WorkspaceDragGhost(frame:.zero)
    let workspaceDragCursor = WorkspaceDragCursor()
    var hasWorkspaceDragFeedback:Bool { paneDragFeedback.isActive || tabDragGhost.superview != nil || workspaceDragCursor.isActive || strip.hasWindowTabDrag }
    var dockCancelled = false
    var paneDropCovered = false
    let vaultTab = VaultTab()
    let sftpTab = SFTPTab()
    let content = NSView()
    var tabs: [TermTab] = [] { didSet { SessionLayoutEvents.changed() } }
    private(set) var sessionWindowClosed = false
    var suspendsRestoredActivation = false
    private var recoveryBanner: SessionRecoveryBar?
    var sessionLayoutID = UUID()
    let localClosedSessions = ClosedSessionStack()
    private var selectionRevision: UInt64 = 0
    private weak var lastSnippetTab: TermTab?
    private weak var lastSnippetLeaf: TermTab?
    private var lastSnippetSessionRevision: UInt64?
    var selTab = 0 { didSet { if oldValue != selTab { selectionRevision &+= 1; SessionLayoutEvents.changed() } } }
    private var contentCard: NSView?
    private var windowChrome: WindowChromeBar?
    var permitsRemoteImmersion = false { didSet { refreshRemoteImmersion() } }
    private(set) var isRemoteImmersed = false
    private weak var immersedDesktop: DesktopTab?
    private var tabFocus: [UUID: FocusBookmark] = [:]
    var maxRunloopStall: TimeInterval = 0
    private var stallTimer: Timer?
    private var lastBeat = Date()
    // 通知中心：铃铛 + 未读角标 + 弹层
    private let bell = TitlebarIconButton()
    private let bellBadge = UnreadBadge()
    private var notifPanel: NotifyPanel?
    private var notificationFocus: FocusBookmark?

    init(startServices: Bool = true) {
        super.init(contentRect: NSRect(x: 200, y: 200, width: 1400, height: 870),
                   styleMask: [.titled, .closable, .miniaturizable,
                               .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isRestorable = false   // 自管理 tab；避免系统崩溃恢复弹窗
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        toolbar = NSToolbar(identifier: "main")
        toolbarStyle = .unifiedCompact
        // Content drags belong to text selection, tables and terminal input.
        // WindowChromeBar explicitly owns dragging from titlebar whitespace.
        isMovableByWindowBackground = false
        delegate = self
        acceptsMouseMovedEvents = true
        TactileFeedback.install()
        KeyboardFocusVisibility.install()
        minSize = NSSize(width: 640, height: 420)

        // titlebar row: adaptive strip + notification bell (prototype 52px)
        let side = TitlebarIconButton()
        let bar = WindowChromeBar(strip: strip,sidebar: side,bell: bell)
        windowChrome = bar
        bar.frame.origin.y = 818
        contentView?.addSubview(bar)
        bar.autoresizingMask = [.width,.minYMargin]
        side.bezelStyle = .texturedRounded
        side.image = hbIcon("panel", size: IconMetrics.titlebar, tint: Theme.dyn("titlebarText"))
        side.isBordered = false
        side.target = self; side.action = #selector(toggleSidebar)
        side.setAccessibilityIdentifier("sidebar-toggle")
        side.setAccessibilityLabel(L("终端工具栏"))
        side.toolTip = L("终端工具栏")
        bell.bezelStyle = .texturedRounded
        bell.iconName = "bell"
        bell.highlightsForegroundOnHover = true
        bell.isBordered = false
        bell.target = self
        bell.action = #selector(toggleNotifs)
        bell.setAccessibilityIdentifier("bell")
        bell.setAccessibilityElement(true)
        bell.setAccessibilityRole(.button)
        bell.setAccessibilityLabel(L("通知中心"))
        bell.toolTip = L("通知中心")
        bell.addSubview(bellBadge)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshBellBadge),
                                               name: .init("hb-notif-changed"), object: nil)
        refreshBellBadge()

        // body：Vault/SFTP pinned + 会话 tab 全宽；侧栏属 Vault tab 内部
        content.frame = NSRect(x: 0, y: 0, width: 1400, height: 818)
        content.autoresizingMask = [.width, .height]
        content.wantsLayer = true
        content.layer?.hbBg = "content"
        content.layer?.masksToBounds = true
        contentView?.addSubview(content)

        strip.onSelect = { [weak self] i in self?.select(i) }
        strip.onClose  = { [weak self] i in self?.closeTab(i) }
        strip.onNew    = { [weak self] in self?.newTabPage() }
        strip.onReorder = { [weak self] a, b in
            guard let self else { return }
            let t = self.tabs.remove(at: a)
            self.tabs.insert(t, at: b)
            self.strip.tabs = self.tabs
            self.select(b)
        }
        vaultTab.sidebar.onSelect = { [weak self] i in self?.showSection(i) }
        vaultTab.sidebar.select(0)
        vaultTab.onSSH = { [weak self] id, q, t in self?.openSSH(hostId: id, quickTarget: q, title: t) }

        // prototype：Vault/SFTP pinned 在前；启动停在 Vault（主机）
        tabs = [vaultTab, sftpTab]
        strip.tabs = tabs
        select(0)
        vaultTab.showSection(0)
        applySettings()
        /* FR-06：窗口就绪后恢复 enabled 规则（linux 启动拉起同）。
         * 对话框（key-confirm/密码）以本窗为 parent。 */
        if startServices {
            ForwardMgr.shared.window = self
            ForwardMgr.shared.startAll()
        }
        /* M6：实例化同步服务（lazy init → tryResume 恢复会话） */
        _ = SyncService.shared
        NotificationCenter.default.addObserver(self, selector: #selector(vaultWiped),
                                               name: .hbVaultWiped, object: nil)
        alignTrafficLights()

        // 主 runloop 卡顿计量（perf 验收用）
        stallTimer = Timer.scheduledTimer(withTimeInterval: 0.05,
                                          repeats: true) { [weak self] _ in
            guard let self else { return }
            let gap = Date().timeIntervalSince(self.lastBeat) - 0.05
            if gap > self.maxRunloopStall { self.maxRunloopStall = gap }
            self.lastBeat = Date()
        }
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func vaultWiped() {
        // The wipe is committed before this event. No tab may retain sessions,
        // remote files or secrets belonging to the erased Vault, including Local.
        for tab in tabs where tab !== vaultTab && tab !== sftpTab {
            tab.kill()
            tab.view.removeFromSuperview()
        }
        sftpTab.sftp.resetAfterVaultWipe()
        OperationFeedback.dismissAll(in: self)
        ForwardMgr.shared.stopAll()
        NotifyCenter.shared.clear()
        vaultTab.resetBrowserStateAfterVaultWipe()
        tabs = [vaultTab, sftpTab]
        strip.tabs = tabs
        showSection(8)
        applySettings()
    }

    func newTabPage() {
        let tab = NewTab()
        configureNewTab(tab)
        tabs.append(tab); strip.tabs = tabs; select(tabs.count - 1)
    }
    private func configureNewTab(_ tab:NewTab) {
        tab.page.onLocal = { [weak self, weak tab] in
            guard let self, let tab, self.tabs.indices.contains(self.selTab),self.tabs[self.selTab] === tab else { return }
            self.newLocalTab()
        }
        tab.page.onWorkspace = { [weak self, weak tab] in
            guard let self, let tab, self.tabs.indices.contains(self.selTab),self.tabs[self.selTab] === tab else { return }
            self.openWorkspacePicker()
        }
        tab.page.onCollaboration = { [weak self, weak tab] in
            guard let self, let tab, self.tabs.indices.contains(self.selTab), self.tabs[self.selTab] === tab else { return }
            self.newCollaboration()
        }
        tab.page.onNewHost = { [weak self] in
            guard let self else { return }
            self.vaultTab.newHost(in: self)
        }
        tab.page.onConnect = { [weak self, weak tab] intent in
            guard let self, let tab, self.tabs.indices.contains(self.selTab),self.tabs[self.selTab] === tab else { return }
            switch intent {
            case .saved(let id):
                let store = HostStore(); store.reload()
                guard let host = store.hosts.first(where: { $0.id == id }) else { return }
                self.openSSH(hostId: id, quickTarget: nil, title: host.label)
            case .quick(let target): self.openSSH(hostId: nil, quickTarget: target, title: target)
            case .desktop(let target): self.openQuickDesktop(target)
            }
        }
    }
    private func installSessionTab(_ tab: TermTab) {
        if tabs.indices.contains(selTab), let old = tabs[selTab] as? NewTab {
            tab.adoptEmptyTabIdentity(old.id)
            tabs[selTab] = tab
        } else { tabs.append(tab); selTab = tabs.count - 1 }
        tab.onChange = { [weak self] in self?.strip.scheduleMetadataRefresh() }
        strip.tabs = tabs; select(selTab)
    }
    func appendTransferredTab(_ tab:WsTab) {
        tabs.append(tab); tab.onChange = { [weak self] in self?.strip.scheduleMetadataRefresh() }
        strip.tabs = tabs; select(tabs.count-1)
    }
    @discardableResult
    func moveTab(_ tab:TermTab,to target:MainWindow,at insertion:Int) -> Bool {
        guard target !== self,attachedSheet == nil,target.attachedSheet == nil,
              tabs.contains(where: { $0 === tab }),tab.closable else { return false }
        guard let plan = TabWindowTransfer.prepare(tab,source:tabs,selected:selTab,destination:target.tabs,at:insertion) else { return false }
        (tab as? DesktopTab)?.prepareWindowTransfer(from:self,to:target,index:tabs.firstIndex { $0 === tab } ?? 2)
        tab.dismissOverlays()
        let active = tabs.indices.contains(selTab) ? tabs[selTab] : nil
        let targetActive = target.tabs.indices.contains(target.selTab) ? target.tabs[target.selTab] : nil
        cancelDocking()
        tab.view.removeFromSuperview(); tabFocus.removeValue(forKey:tab.id)
        tabs = plan.source; strip.tabs = tabs
        if active === tab { selTab = -1; select(plan.sourceSelection) }
        else { selTab = plan.sourceSelection; strip.selected = selTab }
        target.tabs = plan.destination
        if let targetActive,let index = target.tabs.firstIndex(where: { $0 === targetActive }) { target.selTab = index }
        target.strip.tabs = target.tabs
        tab.onChange = { [weak target] in target?.strip.scheduleMetadataRefresh() }
        if let newTab = tab as? NewTab { target.configureNewTab(newTab) }
        tab.didMove(to:target)
        target.select(plan.destinationSelection); target.applySettings()
        (tab as? WsTab)?.ws.layoutNow()
        target.makeKeyAndOrderFront(nil); target.restoreFocusToTab()
        (NSApp.delegate as? App)?.closeEmptySessionWindow(self,activating:target)
        return true
    }
    func duplicateTab(_ source: TermTab, inNewWindow: Bool) {
        guard let index = tabs.firstIndex(where: { $0 === source }), let ws = source as? WsTab,
              !ws.ws.isWorkspace, let original = ws.ws.focusedLeaf, original.session != nil,
              let leaf = original.wsClone() else { return }
        let copy = WsTab(leaf:leaf)
        if let title = source.customTitle { _ = copy.rename(title) }
        copy.iconName = source.iconName
        let target: MainWindow
        if inNewWindow {
            guard let app = NSApp.delegate as? App else { return }
            target = app.newSessionWindow()
        } else { target = self }
        let insertion = inNewWindow ? target.tabs.count : index+1
        target.tabs.insert(copy,at:insertion)
        copy.onChange = { [weak target] in target?.strip.scheduleMetadataRefresh() }
        target.strip.tabs = target.tabs; target.select(insertion); target.applySettings()
        if let ssh = leaf as? SSHTab { ssh.conn.window = target }
        if let size = original.term?.fontSize { leaf.term?.fontSize = size }
        copy.ws.layoutNow(); leaf.startSession(); target.restoreFocusToTab()
    }
    func ownsFeedbackSource(_ source: NSView) -> Bool {
        tabs.contains { source === $0.view || source.isDescendant(of: $0.view) }
            || vaultTab.ownsFeedbackSource(source)
    }

    func newLocalTab(hostID: String? = nil) {
        let leaf = TermTab.local(rows: 24, cols: 80)
        leaf.originatingHostID = hostID
        let t = WsTab(leaf: leaf)
        installSessionTab(t)
        applySettings()
        t.ws.layoutNow()          // term 真实 frame → 正确 rows/cols
        leaf.startSession()
        t.term?.window?.makeFirstResponder(t.term)
    }
    func newCollaboration() {
        let leaf=WorkspacePickerTab(),tab=WsTab(restoring:[leaf],model:WsModel(firstId:leaf.wsLeafId),title:L("Agent 协作"),workspaceMode:true)
        do {
            let controller=try tab.enableCollaboration(); _=tab.rename(L("Agent 协作"))
            installSessionTab(tab); applySettings(); tab.ws.layoutNow(); controller.showDesign()
        } catch { tab.kill(); terminalInputFeedback(L("无法打开协作工作区，请检查本地数据目录"),in:content) }
    }
    func openRecording(_ url:URL) {
        let tab=RecordingPlaybackTab(url:url);installSessionTab(tab);applySettings()
    }
    func showSerialForm() { SerialForm.present(in:self) }
    func openSerial(_ configuration: SerialConfiguration) -> String? {
        let leaf = SerialTab(configuration:configuration)
        leaf.startSession()
        if let error = leaf.connectionError { leaf.kill(); return error }
        let tab = WsTab(leaf:leaf)
        installSessionTab(tab); applySettings(); tab.ws.layoutNow()
        // Sheet dismissal restores focus to this already-connected terminal.
        tab.term?.window?.makeFirstResponder(tab.term)
        return nil
    }
    func select(_ i: Int) {
        guard i >= 0 && i < tabs.count else { return }
        let span = PageSwitchTrace.begin("TabSwitch"); defer { span.end() }
        let sequence = PageSwitchTrace.requested()
        tabs[i].allTerms.forEach { $0.switchSequence = sequence }
        // Every route (mouse, shortcut, notification and dev action) uses this
        // cleanup. Do not rely on an outside mouse click to dismiss overlays.
        Palette.close(in: self, restoreFocus: false)
        if VMenu.isOpen(in: self) { VMenu.close() }
        closeNotifs(notifPanel, restoreFocus: false)
        if selTab >= 0 && selTab < tabs.count {
            let previous = tabs[selTab]
            if previous is WsTab || previous.session != nil {
                lastSnippetTab = previous
                lastSnippetLeaf = (previous as? WsTab).map { $0.ws.focusedLeaf } ?? previous
                lastSnippetSessionRevision = lastSnippetLeaf?.sessionRevision
            }
            let focus = FocusBookmark(window: self)
            if focus.belongs(to: tabs[selTab].view) { tabFocus[tabs[selTab].id] = focus }
            tabs[selTab].dismissOverlays()
        }
        selTab = i
        windowChrome?.sidebar.isHidden = !(tabs[i] is WsTab)
        windowChrome?.needsLayout = true
        strip.selected = i
        let card = tabs[i].view
        updateTerminalTransparency()
        TabSurfacePresentation.show(card,previous:contentCard,in:content,retaining:tabs.map(\.view))
        contentCard = card
        refreshRemoteImmersion()
        if !suspendsRestoredActivation {
            let selected = tabs[i]
            SessionRestoration.activateReopened(selected)
            (selected as? DesktopTab)?.activateRestoredPresentationIfReady()
        }
        restoreFocusToTab()
        tabFocus = tabFocus.filter { key, _ in tabs.contains { $0.id == key } }
        // 切到该 tab → 清 watch 角标（对齐 linux refresh_active 清 dot）
        if tabs.indices.contains(selTab),let w = tabs[selTab] as? WsTab {
            for l in w.ws.leavesList where l.watchBadge != nil {
                l.watchBadge = nil
                l.onChange?()
            }
        }
        strip.reloadMetadata()
    }
    // ---------------- FR-12 viewer tab ----------------

    /// 对齐 hb_share_open_viewer：同 share 的 viewer 已存在时，
    /// 旧页 ended → 换新，否则释放多余 ctx 并切换。
    func openViewer(_ ctx: ShareService.PeerCtx, title: String) {
        if let old = tabs.firstIndex(where: {
            ($0 as? ShareTab)?.ctx?.shareId == ctx.shareId }) {
            if let st = tabs[old] as? ShareTab, st.ended {
                closeTabNow(old,closingEmptyWindow:false)
            } else {
                ShareService.shared.releasePeer(ctx)
                select(old)
                return
            }
        }
        let t = ShareTab(ctx: ctx, title: title)
        tabs.append(t)
        strip.tabs = tabs
        select(tabs.count - 1)
    }

    /// ShareTab "离开/关闭"（对齐 on_leave → hb_window_close_tab）。
    func closeShareTab(_ t: ShareTab) {
        if let i = tabs.firstIndex(where: { $0 === t }) {
            closeTabNow(i)
        }
    }

    /// 供共享卡片点击切换（对齐 hb_window_switch_tab）。
    func selectTab(_ t: TermTab) {
        if let i = tabs.firstIndex(where: { $0 === t }) { select(i) }
    }

    /// 侧栏分区名 → 切 Vault tab + 分区（share/account 入口用）。
    func showSectionByName(_ name: String) {
        if let i = kSections.firstIndex(where: { $0.id == name }) {
            showSection(i)
        }
    }

    func closeTab(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        closeTab(index)
    }
    func closeTab(_ i: Int) {
        guard tabs.indices.contains(i), tabs[i].closable else { return }   // pinned 不可关
        let t = tabs[i]
        if t is ShareTab { closeTabNow(i); return }  // viewer 无确认
        if t.running {
            let a = NSAlert()
            a.messageText = L("会话仍在运行")
            a.informativeText = L("关闭标签页将终止其中的进程。")
            a.addButton(withTitle: L("关闭"))
            a.addButton(withTitle: L("取消"))
            DialogRegistry.shared.present(alert: a, kind: "close-tab",
                                          in: self, waitForDismissal:true) { [weak self] ok in
                guard ok, let self else { return }
                guard let current = self.tabs.firstIndex(where: { $0.id == t.id }) else { return }
                self.closeTabNow(current)
            }
            return
        }
        closeTabNow(i)
    }
    static func shouldCloseEmptySessionWindow(tabs:[TermTab],openWindowCount:Int) -> Bool {
        openWindowCount >= 2 && !tabs.contains { $0.closable && !($0 is NewTab) }
    }
    func closeTabNow(_ i: Int,closingEmptyWindow:Bool = true,remember:Bool = true) {
        guard tabs.indices.contains(i), tabs[i].closable else { return }
        let t = tabs[i]
        let closedKind:TabCloseFocus.Kind = t is NewTab ? .other : .session
        let selected = tabs.indices.contains(selTab) ? tabs[selTab].id : nil
        if remember,t.sessionListState != .connecting,let saved = SessionRestoration.capture(t) {
            try? closedSessionStack.push(.init(windowID:sessionLayoutID,index:i,tab:saved))
        }
        t.kill()
        t.view.removeFromSuperview()
        tabs.remove(at: i)
        strip.tabs = tabs
        if selected != t.id, let index = tabs.firstIndex(where: { $0.id == selected }) {
            // Preserve the actual responder, field selection and mounted view
            // when a background tab closes (including after an async alert).
            selTab = index; strip.selected = index
        } else {
            let kinds:[TabCloseFocus.Kind] = tabs.map {
                if $0 === vaultTab { return .vault }
                if $0 === sftpTab { return .sftp }
                return $0 is NewTab ? .other : .session
            }
            if let next=TabCloseFocus.next(in:kinds,closedIndex:i,closedKind:closedKind) { select(next) }
        }
        tabFocus.removeValue(forKey:t.id)
        if closingEmptyWindow { (NSApp.delegate as? App)?.closeEmptySessionWindow(self) }
    }

    /// Confirmed host deletion closes dependent tabs; undo restores only data.
    func closeSessions(forHost id: String) {
        for index in tabs.indices.reversed() where tabs[index].closable &&
            tabs[index].referencedHostIDs.contains(id) {
            closeTabNow(index,remember:false)
        }
        sftpTab.sftp.disconnect(hostID: id)
    }
    @objc func toggleSidebar() {
        if tabs.indices.contains(selTab),let tab = tabs[selTab] as? WsTab {
            tab.ws.toggleAssist()
        }
        if selTab == 0 { vaultTab.toggleSidebar() }
    }

    // ---- 通知中心（FR-13，对齐 hb-window.c build_bell） ----
    static func notificationTabIndex(target: UUID, tabs: [TermTab]) -> Int? {
        tabs.firstIndex { $0.notificationTargetIDs.contains(target) }
    }
    func selectNotificationTarget(_ target: UUID) {
        guard let index = Self.notificationTabIndex(target: target, tabs: tabs) else { return }
        select(index)
        if let workspace = tabs[index] as? WsTab,
           let leaf = workspace.ws.leavesList.first(where: { $0.id == target }),
           let node = workspace.ws.leafById(leaf.wsLeafId) {
            workspace.ws.focus(node, grab: true)
        }
    }
    @objc private func toggleNotifs() {
        if let p = notifPanel {
            closeNotifs(p)
            return
        }
        let p = NotifyPanel()
        notificationFocus = FocusBookmark(window: self)
        p.setAccessibilityIdentifier("notification-panel")
        p.onJump = { [weak self] target in
            guard let self else { return }
            // select(_:) closes this panel only after a live target resolves.
            if let app = NSApp.delegate as? App,
               app.mainWindows.contains(where:{ Self.notificationTabIndex(target:target,tabs:$0.tabs) != nil }) {
                app.showNotificationTarget(target)
            } else { self.selectNotificationTarget(target) }
        }
        p.onClose = { [weak self] in self?.closeNotifs(self?.notifPanel) }
        p.onSizeChange = { [weak self, weak p] in
            guard let p else { return }; self?.positionNotifs(p)
        }
        positionNotifs(p)
        if let root = contentView { WindowOverlay.attach(p, to: root, order: .notification) }
        notifPanel = p
        p.beginViewing()
        ViewEntrance.show(p,duration:0.18,offset:-5,scale:0.97,origin:CGPoint(x:1,y:1),key:"harbor-notification-entry")
    }
    private func positionNotifs(_ panel: NotifyPanel) {
        guard let root = contentView else { return }
        let size = panel.fittedSize(width: min(380, max(1, root.bounds.width - 24)),
                                   maximumHeight: max(1, root.bounds.height - 62))
        panel.frame = NSRect(x: root.bounds.maxX - 12 - size.width,
                             y: root.bounds.maxY - 50 - size.height,
                             width: size.width, height: size.height)
    }
    private func closeNotifs(_ p: NotifyPanel?, restoreFocus: Bool = true) {
        guard let p, p === notifPanel else { return }
        ViewEntrance.cancel(in:p)
        p.endViewing()
        p.removeFromSuperview()
        notifPanel = nil
        let bookmark = notificationFocus
        notificationFocus = nil
        if restoreFocus, bookmark?.restore(in: self) != true { restoreFocusToTab() }
    }
    @objc private func refreshBellBadge() {
        let n = NotifyCenter.shared.unread
        bellBadge.setCount(n)
        bell.setAccessibilityHelp(String(format: L("%d 条未读通知"),n))
        notifPanel?.rebuild()
    }

    /// 由主机页/快速连接起 SSH tab。
    /// 主机 ctx/抽屉 SFTP（linux hb_host_action_sftp）：
    /// 左 Local + 右 host，并切到 SFTP tab。
    func openSftp(hostId: String) {
        sftpTab.openHost(hostId)
        select(1)
    }
    /// SFTP 连接失败卡的“编辑主机”：复用 hosts 页的编辑表单。
    func editHostById(_ id: String) {
        vaultTab.editHostById(id, in: self)
    }

    /// rdp/vnc 主机 → 桌面 tab（hosts 页/命令面板/cmdConnect 共用入口）。
    /// 桌面页无终端，不进 Workspace（linux 同样是独立 page 类型）。
    func openDesktop(hostId: String, title: String, launch: RemoteAppLaunchRequest? = nil, shortcutKey: String? = nil) {
        let leaf = DesktopTab(hostId: hostId, title: title, launch:launch, shortcutKey:shortcutKey)
        installSessionTab(leaf)
        applySettings()
        leaf.startSession()     // view 已入 content、尺寸定稿
    }

    func openQuickDesktop(_ target:DesktopQuickTarget) {
        let leaf = DesktopTab(hostId:"", title:target.description, quick:target)
        installSessionTab(leaf)
        applySettings()
        leaf.startSession()
    }

    func openSSH(hostId: String?, quickTarget: String?, title: String) {
        if let hostId, let o = Vault.shared.get(hostId) {
            let proto = hb_obj_get_str(o, "proto").str
            hb_obj_free(o)
            if proto == "local" {
                newLocalTab(hostID: hostId)
                return
            }
            if proto == "rdp" || proto == "vnc" {
                openDesktop(hostId: hostId, title: title)
                return
            }
        }
        let leaf = SSHTab(hostId: hostId, quickTarget: quickTarget,
                          window: self, title: title)
        let t = WsTab(leaf: leaf)
        installSessionTab(t)
        applySettings()
        t.ws.layoutNow()
        leaf.startSession()
    }

    /// Workspace 选择器：2–4 目标一次铺一行（对齐 hb_workspace_pick_targets）。
    func openWorkspacePicker() {
        WsPickSheet(window: self).present()
    }
    /// 创建多 pane Workspace tab（picker 回调 / 命令面板）。
    func openWorkspace(leaves: [TermTab], balanced: Bool = false) {
        guard !leaves.isEmpty else { return }
        let t = WsTab(leaves: leaves,balanced:balanced)
        installSessionTab(t)
        applySettings()
        t.ws.layoutNow()
        // Center-based scaling needs the final pane bounds, after settings and
        // layout. Installing the tab still leaves its child layers at zero size.
        t.ws.startPaneEntrance()
        for l in leaves { l.startSession() }
    }

    // ---- 工作区动作（菜单/快捷键/命令面板共用入口） ----
    private var selWs: Workspace? { (tabs[selTab] as? WsTab)?.ws }
    /// 普通会话 tab → 单叶 WsTab（对齐 linux 首次 split 自动包工作区）。
    private func ensureWorkspace() {
        guard selTab >= 0 && selTab < tabs.count else { return }
        let t = tabs[selTab]
        guard !(t is WsTab), t.closable, t.term != nil else { return }
        let w = WsTab(leaf: t)
        tabs[selTab] = w
        strip.tabs = tabs
        select(selTab)
    }
    func wsSplitRight() { wsSplit(true) }
    func wsSplitDown() { wsSplit(false) }
    private func wsSplit(_ h: Bool) {
        if selWs == nil { ensureWorkspace() }
        _ = selWs?.splitFocused(horizontal: h)
        applySettings()
        strip.reloadMetadata()
    }
    func wsClosePane() {
        if let ws = selWs {
            ws.closeFocused()
            strip.reloadMetadata()
        } else {
            closeTab(selTab)   // 单 pane：关 pane = 关 tab（对齐 linux）
        }
    }
    func wsBroadcast() {
        selWs?.setBroadcast(!(selWs?.broadcast ?? false))
    }
    func wsFocusMode() { selWs?.toggleFocusMode() }
    func wsMove(_ dir: Int) { selWs?.moveFocus(dir: dir) }
    func wsFind() {
        guard selTab >= 0 && selTab < tabs.count else { return }
        tabs[selTab].openFind()
    }

    // ---- 命令面板 ⌘K（FR-20） ----
    func openPalette() { Palette.toggle(in: self) }
    func restoreFocusToTab() {
        guard attachedSheet == nil else { return }
        if Palette.focus(in: self) { return }
        guard tabs.indices.contains(selTab) else { return }
        let tab = tabs[selTab]
        if let tab = tab as? NewTab { makeFirstResponder(tab.page.search); return }
        if let action = tab.stateDefaultAction { makeFirstResponder(action); return }
        if tabFocus[tab.id]?.restore(in: self, within: tab.view) == true { return }
        makeFirstResponder(tab.term)
    }

    /// Native sheets and native tracking menus retain AppKit's cancellation.
    /// Find consumes the first Escape. Otherwise dismiss page overlays in order,
    /// before IME/PTY dispatch, matching the global prototype cancellation.
    @discardableResult
    func dismissTopOverlay() -> Bool {
        guard attachedSheet == nil, tabs.indices.contains(selTab) else { return false }
        let tab = tabs[selTab]
        if strip.cancelRename() { return true }
        if VMenu.isOpen(in:self) { VMenu.close(); return true }
        if tab.isFindOpen {
            tab.closeFind()
            if Palette.isOpen(in: self) { _ = Palette.focus(in: self) }
            return true
        }
        let paletteOpen = Palette.isOpen(in: self)
        if paletteOpen { Palette.close(in: self) }
        var handled = paletteOpen
        if VMenu.isOpen(in: self) { VMenu.close(); handled = true }
        if let sftp = tab as? SFTPTab, sftp.sftp.dismissMenu() { handled = true }
        if let panel = notifPanel {
            closeNotifs(panel, restoreFocus: !paletteOpen)
            handled = true
        }
        if tab.dismissDrawer() { handled = true }
        if !handled, let vault = tab as? VaultTab { handled = vault.clearHostSelection() }
        return handled
    }

    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        FormKeyboardNavigation.editText(event,in:self,fieldsOnly:true) || super.performKeyEquivalent(with:event)
    }
    override func sendEvent(_ event: NSEvent) {
        guard KeyboardFocusVisibility.routeEvent(event,in:self) != nil else { return }
        if FormKeyboardNavigation.editText(event,in:self,fieldsOnly:true) { return }
        if [.leftMouseDown,.rightMouseDown,.otherMouseDown].contains(event.type), let panel = notifPanel {
            let hit = WindowOverlay.hit(in:self,at:event.locationInWindow)
            let inside = hit === panel || hit?.isDescendant(of:panel) == true
            let onBell = hit === bell || hit?.isDescendant(of:bell) == true
            if !inside && !onBell { closeNotifs(panel,restoreFocus:false) }
        }
        // TabStrip passes whitespace through to the chrome for native window dragging.
        if event.type == .rightMouseDown, let windowChrome, attachedSheet == nil,
           WindowOverlay.hit(in:self,at:event.locationInWindow) === windowChrome {
            strip.rightMouseDown(with:event)
            return
        }
        if event.type == .leftMouseDown {
            if hasWorkspaceDragFeedback { cancelDocking() }
            dockCancelled = false
        }
        if event.type == .keyDown,event.keyCode == 53,(dockPreview.superview != nil || hasWorkspaceDragFeedback || strip.isTrackingTabDrag) { cancelDocking(); return }
        if event.type == .keyDown, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           dismissTopOverlay() { return }
        if tabs.indices.contains(selTab), SessionStateAction.handle(event, in: self, tab: tabs[selTab],
            overlaysOpen: tabs[selTab].isFindOpen || Palette.isOpen(in: self) || VMenu.isOpen(in: self) || notifPanel != nil) { return }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        if !dismissTopOverlay() { super.cancelOperation(sender) }
    }
    /// 焦点会话 host（snippet scope 用）
    var focusedHostId: String? {
        selWs?.focusedLeaf?.wsHostId
    }
    var focusedHostGroup: String? {
        guard let id = focusedHostId, let h = Vault.shared.get(id)
        else { return nil }
        defer { hb_obj_free(h) }
        let g = hb_obj_get_str(h, "group").str
        return g.isEmpty ? nil : g
    }

    func paletteExec(_ it: PalItem) {
        switch it.kind {
        case .host:
            openSSH(hostId: it.id, quickTarget: nil, title: it.title)
        case .section:
            if let i = Int(it.id) { showSection(i) }
        case .snippet:
            sendSnippet(id: it.id)
        case .cmd:
            paletteCmd(it.id)
        }
    }
    private func paletteCmd(_ id: String) {
        switch id {
        case "local":      newLocalTab()
        case "workspace":  openWorkspacePicker()
        case "reopen-tab": reopenClosedTab()
        case "broadcast":  wsBroadcast()
        case "focus":      wsFocusMode()
        case "export-logs": exportLogs()
        case "appearance": showSection(7)
        default: break
        }
    }

    /// Palette and Logs page share the same snapshot, write and error receipts.
    func exportLogs(path: String? = nil) {
        guard let root = contentView else { return }
        VaultFileActions.export(.logsCSV, from: root, path: path)
    }

    /// Snippet 发送（对齐 hb_snippet_send）：
    ///   无变量 → 直接 paste 到焦点 session（broadcast 开 → 全 pane）；
    ///   有 {{var}} → 变量对话框（默认/记忆值），渲染后发送；
    ///   run=true → 追加回车。
    private static var snippetLastVals: [String: [String: String]] = [:]
    func fillHistory(_ command:String) {
        guard let delivery = captureSnippetDelivery() else {
            snippetFeedback(L("无法发送：没有可用目标或目标正在接收敏感输入"))
            return
        }
        deliverSnippet(command,run:false,delivery:delivery)
    }
    func sendSnippet(id: String, to target: TermTab? = nil, execute:Bool? = nil) {
        let v = Vault.shared
        guard let snip = v.get(id) else { return }
        defer { hb_obj_free(snip) }
        guard !hb_obj_tombstone(snip), hb_obj_type(snip).str == "snippet" else { return }
        let captured: TerminalInputDelivery?
        if let target {
            captured = TerminalInputDelivery.capture(for: target) { [weak self, weak target] in
                guard let self, let target else { return false }
                return self.tabs.contains { tab in
                    tab === target || (tab as? WsTab)?.ws.leavesList.contains(where: { $0 === target }) == true
                }
            }
        } else { captured = captureSnippetDelivery() }
        guard let delivery = captured else {
            snippetFeedback(L("无法发送：没有可用目标或目标正在接收敏感输入"))
            return
        }
        let body = hb_obj_get_str(snip, "body").str
        let run = execute ?? hb_obj_get_bool(snip, "run", false)
        // 变量提取
        var names: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
        var defs: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
        let nv = hb_snippet_vars(body, &names, &defs)
        var ns: [String] = []
        var ds: [String?] = []
        for i in 0..<nv {
            ns.append(names?[i].map { String(cString: $0) } ?? "")
            ds.append(defs?[i].map { String(cString: $0) })
        }
        if let names { hb_strfreev(names, nv) }
        if let defs { hb_strfreev(defs, nv) }
        if nv == 0 { deliverSnippet(body, run: run, delivery: delivery); return }
        // 变量对话框：每变量一行 field，默认/上次值预填
        let a = NSAlert()
        a.messageText = L("发送 Snippet")
        a.informativeText = L("填写变量值：")
        a.addButton(withTitle: L("发送"))
        a.addButton(withTitle: L("取消"))
        let acc = NSView()
        acc.translatesAutoresizingMaskIntoConstraints = false
        var fields: [NSTextField] = []
        var prev: NSView = acc
        let last = MainWindow.snippetLastVals[id] ?? [:]
        for (i, n) in ns.enumerated() {
            let l = NSTextField(labelWithString: n)
            let f = NSTextField()
            f.placeholderString = ds[i] ?? ""
            f.stringValue = last[n] ?? ds[i] ?? ""
            f.cell?.sendsActionOnEndEditing = false
            f.target = a.buttons[0]
            f.action = #selector(NSButton.performClick(_:))
            f.setAccessibilityLabel(n)
            f.setAccessibilityIdentifier("snipvar-\(n)")
            l.translatesAutoresizingMaskIntoConstraints = false
            f.translatesAutoresizingMaskIntoConstraints = false
            acc.addSubview(l); acc.addSubview(f)
            NSLayoutConstraint.activate([
                l.leadingAnchor.constraint(equalTo: acc.leadingAnchor),
                l.widthAnchor.constraint(equalToConstant: 110),
                f.leadingAnchor.constraint(equalTo: l.trailingAnchor,
                                           constant: 8),
                f.trailingAnchor.constraint(equalTo: acc.trailingAnchor),
                l.centerYAnchor.constraint(equalTo: f.centerYAnchor),
                prev === acc
                    ? f.topAnchor.constraint(equalTo: acc.topAnchor)
                    : f.topAnchor.constraint(
                        equalTo: prev.bottomAnchor, constant: 6),
            ])
            fields.append(f)
            prev = f
        }
        NSLayoutConstraint.activate([
            acc.widthAnchor.constraint(equalToConstant: 320),
            prev.bottomAnchor.constraint(equalTo: acc.bottomAnchor),
        ])
        a.accessoryView = acc
        DialogRegistry.shared.present(alert: a, kind: "snip-vars",
                                      in: self, waitForDismissal: true) { ok in
            guard ok else { return }
            guard delivery.valid else {
                self.snippetFeedback(L("发送已取消：目标或输入状态发生变化"))
                return
            }
            let vals: [String] = fields.map { $0.stringValue }
            var rec: [String: String] = [:]
            for (i, n) in ns.enumerated() { rec[n] = vals[i] }
            MainWindow.snippetLastVals[id] = rec
            // 渲染：空值回退默认（values NULL 元素 = 默认）
            var cvals: [UnsafePointer<CChar>?] = vals.map {
                $0.isEmpty ? nil : UnsafePointer(strdup($0))
            }
            var cnames: [UnsafePointer<CChar>?] = ns.map {
                UnsafePointer(strdup($0))
            }
            var text = body
            if let r = hb_snippet_render(body, &cnames, &cvals, nv) {
                text = String(cString: r)
                free(r)
            }
            for p in cnames { free(UnsafeMutablePointer(mutating: p)) }
            for p in cvals { free(UnsafeMutablePointer(mutating: p)) }
            self.deliverSnippet(text, run: run, delivery: delivery)
        }
    }
    private func snippetFeedback(_ message: String) {
        if let view = contentView { terminalInputFeedback(message, in: view) }
    }
    private var snippetTarget: TermTab? {
        guard tabs.indices.contains(selTab) else { return nil }
        let selected = tabs[selTab]
        guard selected === vaultTab else { return selected }
        // The Snippets page owns the selection while its terminal is hidden.
        guard vaultTab.snippetsRef != nil, let tab = lastSnippetTab,
              tabs.contains(where: { $0 === tab }), let leaf = lastSnippetLeaf,
              leaf.sessionRevision == lastSnippetSessionRevision,
              ((tab as? WsTab)?.ws.focusedLeaf ?? tab) === leaf else { return nil }
        return tab
    }
    func captureSnippetDelivery() -> TerminalInputDelivery? {
        guard let tab = snippetTarget else { return nil }
        let selection = selectionRevision
        let workspace = (tab as? WsTab)?.ws
        let focusRevision = workspace?.focusRevision
        let wasBroadcast = workspace?.broadcast == true
        let revision = workspace?.broadcastRevision
        let focused = workspace?.focusedLeaf?.wsLeafId
        let targets: [TermTab]
        if let workspace {
            targets = wasBroadcast ? workspace.broadcastTargets
                : workspace.focusedLeaf.map { [$0] } ?? []
        } else { targets = [tab] }
        let panes = targets.compactMap { leaf in leaf.session.map { (leaf.wsLeafId, $0) } }
        guard panes.count == targets.count, !panes.isEmpty else { return nil }
        let sessionRevisions = targets.map { $0.sessionRevision }
        return TerminalInputDelivery(panes: panes) { [weak self, weak tab, weak workspace] in
            guard let self, let tab, self.snippetTarget === tab, self.selectionRevision == selection,
                  targets.map({ $0.sessionRevision }) == sessionRevisions else { return false }
            if let workspace {
                guard (tab as? WsTab)?.ws === workspace, workspace.broadcast == wasBroadcast,
                      workspace.broadcastRevision == revision else { return false }
                let current = wasBroadcast ? workspace.broadcastTargets
                    : workspace.focusedLeaf.map { [$0] } ?? []
                guard wasBroadcast || (workspace.focusedLeaf?.wsLeafId == focused
                      && workspace.focusRevision == focusRevision),
                      current.count == targets.count else { return false }
                return zip(current, targets).allSatisfy { a, b in
                    a === b && a.session === panes.first(where: { $0.0 == a.wsLeafId })?.1
                }
            }
            return tab.session === panes[0].1
        }
    }
    /// Busy/unknown input always requires an explicit confirmation, including
    /// single-pane paste. Broadcast additionally lists its exact target scope.
    private func deliverSnippet(_ text: String, run: Bool,
                                delivery: TerminalInputDelivery) {
        guard delivery.valid else {
            snippetFeedback(L("发送已取消：目标或输入状态发生变化")); return
        }
        let confirm = delivery.scope.needsConfirmation || delivery.scope.contexts.count > 1
        let finish = { [weak self] in
            if !delivery.deliver(text, run: run) {
                self?.snippetFeedback(L("发送已取消：目标或输入状态发生变化"))
            }
        }
        guard confirm else { finish(); return }
        let alert = NSAlert()
        alert.messageText = L("确认 Snippet 目标")
        let targetList = delivery.scope.contexts.map { context in
            let leaf = tabs.flatMap { ($0 as? WsTab)?.ws.leavesList ?? [$0] }
                .first { $0.wsLeafId == context.pane }
            let title = leaf?.wsHeadTitle ?? L("终端")
            return title + " · " + context.state.label
        }.joined(separator: "\n")
        alert.informativeText = (run ? L("粘贴并执行（追加回车）") : L("仅粘贴，不追加回车"))
            + "\n" + L("忙碌或未知目标可能正在运行程序，请核实后发送。") + "\n\n" + targetList
        alert.addButton(withTitle: L("发送"))
        alert.addButton(withTitle: L("取消"))
        DialogRegistry.shared.present(alert: alert, kind: "snip-bcast", in: self,
                                      requiresExplicitAction: true) { ok in
            if ok { finish() }
        }
    }

    /// history_enabled 变化 → 应用到所有已开 session（Snippets 页开关）。
    func applyHistorySetting() {
        for t in tabs { t.applyHistoryEnabled() }
    }

    /// 侧栏选区 → 切到 Vault tab 并展示分区（dev select-sidebar 同路）。
    func showSection(_ i: Int) {
        guard i >= 0 && i < kSections.count else { return }
        let sectionChanging = vaultTab.currentSection != i
        Palette.close(in: self)
        if selTab != 0 { select(0) }
        if sectionChanging { vaultTab.view.layer?.removeAnimation(forKey:"harbor-tab-scene") }
        vaultTab.showSection(i)
    }
    func refreshHosts() { vaultTab.refreshHosts() }
    func applySettings() {
        let v = Vault.shared
        var object: OpaquePointer?
        guard let vault = v.vault, hb_vault_settings(vault, &object) == HB_OK, let object else { return }
        defer { hb_obj_free(object) }
        let setting: (String) -> String? = { TerminalPreferences.setting(from: object, key: $0) }
        strip.displayMode = TabDisplayMode(setting: setting("tab_mode"))
        let preferences = TerminalPreferences(setting: setting)
        for t in tabs {
            for term in t.allTerms {
                term.fontName = preferences.fontName
                term.fontSize = preferences.fontSize
                term.lineHeight = preferences.lineHeight
                term.cursorStyle =
                    (Int(setting("cursor_style") ?? "0") ?? 0) + 1
                term.optionIsMeta =
                    (setting("option_meta") ?? "0") == "1"
                term.theme = TermTheme.for(setting("theme"))
                term.autocompleteEnabled = hb_obj_get_bool(object,"autocomplete",false)
                term.ligatures = hb_obj_get_bool(object,"ligatures",false)
                term.backgroundOpacity = preferences.opacity
                term.session?.applyTerminalPreferences()
            }
        }
        updateTerminalTransparency()
    }
    private var hasTranslucentTerminal:Bool {
        tabs.indices.contains(selTab) && tabs[selTab].allTerms.contains { $0.backgroundOpacity < 1 }
    }
    func updateTerminalTransparency() {
        isOpaque = !hasTranslucentTerminal
        backgroundColor = hasTranslucentTerminal ? .clear : Theme.content.color
        content.layer?.hbBgResolver = { [weak self] in
            self?.hasTranslucentTerminal == true ? NSColor.clear.cgColor : Theme.content.color.cgColor
        }
    }
    private func alignTrafficLights() {
        guard !styleMask.contains(.fullScreen),
              let close = standardWindowButton(.closeButton),
              let mini = standardWindowButton(.miniaturizeButton),
              let zoom = standardWindowButton(.zoomButton),
              let tv = close.superview else { return }
        let middle: CGFloat = isRemoteImmersed ? 20.5 : 26
        let y = tv.isFlipped
            ? middle - close.frame.height / 2
            : tv.bounds.height - middle - close.frame.height / 2
        for (i, btn) in [close, mini, zoom].enumerated() {
            btn.setFrameOrigin(NSPoint(x: 13 + CGFloat(i) * 20, y: y))
        }
    }
    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        alignTrafficLights()
    }
    func windowDidResize(_ n: Notification) {
        refreshRemoteImmersion()
        alignTrafficLights()
        SessionLayoutEvents.changed()
        if let notifPanel { positionNotifs(notifPanel) }
    }
    private func refreshRemoteImmersion() {
        guard let windowChrome,let body = contentView else { return }
        let sessions = tabs.filter { $0.closable }
        let desktop = recoveryBanner == nil && permitsRemoteImmersion && sessions.count == 1 && tabs.indices.contains(selTab)
            && tabs[selTab] === sessions.first ? sessions.first as? DesktopTab : nil
        if immersedDesktop !== desktop {
            immersedDesktop?.setWindowImmersed(false)
            immersedDesktop = desktop; desktop?.setWindowImmersed(true)
        }
        isRemoteImmersed = desktop != nil
        windowChrome.isHidden = isRemoteImmersed
        let bannerHeight = recoveryBanner?.intrinsicContentSize.height ?? 0
        let frame = NSRect(x:0,y:0,width:body.bounds.width,height:max(0,body.bounds.height-(isRemoteImmersed ? 0 : 52)-bannerHeight))
        if content.frame != frame { content.frame = frame }
        if let recoveryBanner { recoveryBanner.frame = NSRect(x:0,y:frame.maxY,width:body.bounds.width,height:bannerHeight) }
        alignTrafficLights()
    }
    func windowDidMove(_ n:Notification) { SessionLayoutEvents.changed() }
    func showCrashRecovery(message:String, recover:@escaping () -> Void, ignore:@escaping () -> Void) {
        if let recoveryBanner, recoveryBanner.kind == .crash {
            recoveryBanner.updateMessage(message)
            return
        }
        setRecoveryBanner(SessionRecoveryBar(message:message,recover:recover,ignore:ignore))
    }
    // Startup recovery runs before the first window is ordered on screen.
    func windowDidBecomeKey(_ notification:Notification) { recoveryBanner?.enterIfVisible() }
    func setRecoveryBanner(_ banner:SessionRecoveryBar?) {
        guard recoveryBanner !== banner else { return }
        let restoreFocus = recoveryBanner.map { (firstResponder as? NSView)?.isDescendant(of:$0) == true } ?? false
        if let recoveryBanner { ViewEntrance.cancel(in:recoveryBanner); recoveryBanner.removeFromSuperview() }
        recoveryBanner = banner
        if let banner { contentView?.addSubview(banner) }
        refreshRemoteImmersion()
        banner?.enterIfVisible()
        if restoreFocus { restoreFocusToTab() }
    }
    private(set) var frameBeforeFullScreen: NSRect?
    private(set) var enteredFullScreen = false
    var onRestoredFullScreen: (() -> Void)?
    private func finishFullScreenRestore() {
        let completion = onRestoredFullScreen
        onRestoredFullScreen = nil
        completion?()
    }
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
        // The empty unified toolbar positions the traffic lights in windowed mode.
        // In full screen its opaque background would cover the custom tab strip.
        proposedOptions.union([.autoHideToolbar, .autoHideMenuBar])
    }
    func windowWillEnterFullScreen(_ n: Notification) { frameBeforeFullScreen = frame }
    func windowDidEnterFullScreen(_ n: Notification) {
        enteredFullScreen = true
        finishFullScreenRestore()
        SessionLayoutEvents.changed()
    }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        frameBeforeFullScreen = nil
        finishFullScreenRestore()
        SessionLayoutEvents.changed()
    }
    func windowDidExitFullScreen(_ n: Notification) {
        enteredFullScreen = false
        frameBeforeFullScreen = nil
        alignTrafficLights()
        SessionLayoutEvents.changed()
    }
    func windowDidResignKey(_ n:Notification) {
        if hasWorkspaceDragFeedback { cancelDocking() }
        closeNotifs(notifPanel,restoreFocus:false)
    }
    func windowWillClose(_ n: Notification) {
        finishFullScreenRestore()
        sessionWindowClosed = true
        (NSApp.delegate as? App)?.recovery?.windowClosed(self)
        if hasWorkspaceDragFeedback { cancelDocking() }
        closeNotifs(notifPanel,restoreFocus:false)
        for t in tabs { t.kill() }
    }
    func windowShouldClose(_ s: NSWindow) -> Bool {
        if hasWorkspaceDragFeedback { cancelDocking() }
        closeNotifs(notifPanel,restoreFocus:false)
        if tabs.contains(where:{ $0.running }),let app = NSApp.delegate as? App,
           app.mainWindows.filter({ $0.tabs.contains(where:{ $0.running }) }).count == 1 {
            NSApp.terminate(nil)
            return false
        }
        return true
    }
}
