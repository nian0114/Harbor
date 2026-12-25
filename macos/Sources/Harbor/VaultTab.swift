import AppKit
import CHarbor
import HarborKit

/// 固定的 Vault 标签页（prototype：pinned，不可关/不可拖走）。
/// 视图 = 侧栏 + 分区内容；分区页（主机/密钥/外观…）挂在 sectionArea。
final class VaultTab: TermTab {
    override var onlineCount: Int { 0 }
    override var wakeReconnectable: Bool { false }
    override func dismissOverlays() { hostsPage?.closeDrawer() }
    override func dismissDrawer() -> Bool {
        guard hostsPage?.isDrawerOpen == true else { return false }
        hostsPage?.closeDrawer()
        return true
    }
    func selectAllHosts() -> Bool { hostsPage?.selectAllHosts() ?? false }
    func clearHostSelection() -> Bool { hostsPage?.clearHostSelection() ?? false }
    let sidebar = SidebarView()
    let sectionArea = NSView()
    private var sidebarWidth: NSLayoutConstraint!
    private var sectionWithSidebar: NSLayoutConstraint!
    private var sectionWithoutSidebar: NSLayoutConstraint!
    private(set) var sidebarVisible = true
    private var lastSection = -1
    var currentSection:Int { lastSection }
    private var hostsPage: HostsPage?
    private var keychainPage: KeychainPage?
    private var appearancePanel: AppearancePanel?
    private var snippetsPage: SnippetsPage?
    private var knownPage: KnownPage?
    private let knownBrowserState = KnownBrowserState()
    private var sectionCache: [Int: NSView] = [:]
    private var cacheOrder: [Int] = []
    func resetBrowserStateAfterVaultWipe() {
        knownBrowserState.reset()
        sectionCache.removeAll(); cacheOrder = []; lastSection = -1
    }
    private func retainBrowser(_ page: NSView?, section: Int) {
        guard section >= 0, let page,
              page is HostsPage || page is KeychainPage || page is SnippetsPage || page is KnownPage || page is LogsPage else { return }
        sectionCache[section] = page
        cacheOrder.removeAll { $0 == section }; cacheOrder.append(section)
        // At most three detached browsers, in addition to the current page.
        while cacheOrder.count > 3 { sectionCache.removeValue(forKey: cacheOrder.removeFirst()) }
    }
    private var logsPage: LogsPage?
    private var forwardPage: ForwardPage?
    private var sharePage: SharePage?
    private var accountPage: AccountPage?
    private var sessionsPage: SessionsPage?
    func ownsFeedbackSource(_ source: NSView) -> Bool {
        let pages: [NSView?] = [hostsPage, keychainPage, appearancePanel, snippetsPage,
                              knownPage, logsPage, forwardPage, sharePage, accountPage, sessionsPage]
        return pages.compactMap { $0 }.contains { source === $0 || source.isDescendant(of: $0) }
    }

    init() {
        let root = ViewportContentView()
        super.init(title: L("保险库"), view: root)
        closable = false
        iconName = "server"
        let v = view
        v.wantsLayer = true
        v.layer?.hbBg = "content"
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sectionArea.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(sidebar); v.addSubview(sectionArea)
        sidebarWidth = sidebar.widthAnchor.constraint(equalToConstant: 200)
        sectionWithSidebar = sectionArea.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor)
        sectionWithoutSidebar = sectionArea.leadingAnchor.constraint(equalTo: v.leadingAnchor)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: v.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            sidebarWidth,
            sectionWithSidebar,
            sectionArea.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            sectionArea.topAnchor.constraint(equalTo: v.topAnchor),
            sectionArea.bottomAnchor.constraint(equalTo: v.bottomAnchor),
        ])
        root.onViewportChange = { [weak self] in self?.updateViewport() }
    }

    var onSSH: ((String?, String?, String) -> Void)?

    func toggleSidebar() {
        sidebarVisible.toggle()
        sidebar.isHidden = !sidebarVisible
        (sidebarVisible ? sectionWithoutSidebar : sectionWithSidebar).isActive = false
        (sidebarVisible ? sectionWithSidebar : sectionWithoutSidebar).isActive = true
    }

    private func updateViewport() {
        let compact = DesktopViewport.isCompact(view)
        sidebar.compact = compact
        let width: CGFloat = compact ? 62 : 200
        if sidebarWidth.constant != width { sidebarWidth.constant = width }
    }

    func showSection(_ i: Int) {
        guard i >= 0 && i < kSections.count else { return }
        let span = PageSwitchTrace.begin("VaultSectionSwitch"); defer { span.end() }
        // Keyboard and accessibility navigation do not send the outside click
        // that normally closes a page's root-level menu before replacing it.
        if let window = view.window { VMenuSurface.dismissExisting(in: window) }
        let previousSection = lastSection
        let changing = previousSection != i
        dismissOverlays()
        sidebar.select(i)
        lastSection = i
        if !changing, !sectionArea.subviews.isEmpty { return }
        // 分区页按 area.bounds 一次性排固定帧：视图树未排布时
        // bounds 为空 → 子帧全算错（搜索框出界、滚动区负高）。
        // 先求解约束；仍为空（首启先于 select）→ 下次 runloop 再建。
        view.layoutSubtreeIfNeeded()
        let area = sectionArea
        guard !area.bounds.isEmpty else {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lastSection == i else { return }
                self.showSection(i)
            }
            return
        }
        let sec = kSections[i].id
        ViewEntrance.cancel(in:area)
        defer {
            if changing, let page = area.subviews.last { ViewEntrance.show(page,duration:0.15,offset:3,fromOpacity:0.4,key:"harbor-section-scene") }
        }
        let cached = sectionCache.removeValue(forKey: i)
        cacheOrder.removeAll { $0 == i }
        retainBrowser(area.subviews.first, section: previousSection)
        appearancePanel?.removeFromSuperview(); appearancePanel = nil
        hostsPage?.removeFromSuperview(); hostsPage = nil
        keychainPage?.removeFromSuperview(); keychainPage = nil
        snippetsPage?.removeFromSuperview(); snippetsPage = nil
        knownPage?.removeFromSuperview(); knownPage = nil
        logsPage?.removeFromSuperview(); logsPage = nil
        forwardPage?.removeFromSuperview(); forwardPage = nil
        sharePage?.removeFromSuperview(); sharePage = nil
        accountPage?.removeFromSuperview(); accountPage = nil
        sessionsPage?.removeFromSuperview(); sessionsPage = nil
        if let cached {
            cached.frame = area.bounds
            area.addSubview(cached)
            hostsPage = cached as? HostsPage; keychainPage = cached as? KeychainPage
            snippetsPage = cached as? SnippetsPage; knownPage = cached as? KnownPage; logsPage = cached as? LogsPage
            return
        }
        if sec == "sessions" {
            let page = SessionsPage(frame: area.bounds, owner: view.window as? MainWindow)
            page.autoresizingMask = [.width, .height]
            area.addSubview(page)
            sessionsPage = page
            return
        }
        if sec == "hosts" {
            let p = HostsPage(frame: area.bounds)
            p.autoresizingMask = [.width, .height]
            p.onConnect = { [weak self] h in
                self?.onSSH?(h.id, nil, h.label)
            }
            p.onQuick = { [weak self] s in
                self?.onSSH?(nil, s, s)
            }
            p.onDesktopQuick = { [weak self] target in
                (self?.view.window as? MainWindow)?.openQuickDesktop(target)
            }
            p.onSftp = { [weak self] id in
                (self?.view.window as? MainWindow)?.openSftp(hostId: id)
            }
            area.addSubview(p)
            hostsPage = p
            return
        }
        if sec == "keychain" {
            let p = KeychainPage(frame: area.bounds)
            p.autoresizingMask = [.width, .height]
            area.addSubview(p)
            keychainPage = p
            return
        }
        if sec == "snippets" {
            let p = SnippetsPage(frame: area.bounds)
            p.autoresizingMask = [.width, .height]
            p.onSendSnippet = { [weak self] id in
                (self?.view.window as? MainWindow)?.sendSnippet(id: id)
            }
            p.onHistoryToggle = { [weak self] in
                (self?.view.window as? MainWindow)?.applyHistorySetting()
            }
            p.hostLabel = { id in
                guard let h = Vault.shared.get(id) else { return id }
                defer { hb_obj_free(h) }
                let n = hb_obj_get_str(h, "name").str
                let a = hb_obj_get_str(h, "addr").str
                return n.isEmpty ? (a.isEmpty ? id : a)
                    : (a.isEmpty ? n : "\(n) (\(a))")
            }
            area.addSubview(p)
            snippetsPage = p
            return
        }
        if sec == "knownhosts" {
            let p = KnownPage(frame: area.bounds, browserState: knownBrowserState)
            p.autoresizingMask = [.width, .height]
            area.addSubview(p)
            knownPage = p
            return
        }
        if sec == "logs" {
            let p = LogsPage(frame: area.bounds)
            p.autoresizingMask = [.width, .height]
            area.addSubview(p)
            logsPage = p
            return
        }
        if sec == "fwd" {
            let p = ForwardPage(frame: area.bounds)
            p.autoresizingMask = [.width, .height]
            area.addSubview(p)
            forwardPage = p
            return
        }
        if sec == "shared" {
            let p = SharePage(frame: area.bounds)
            p.autoresizingMask = [.width, .height]
            area.addSubview(p)
            sharePage = p
            return
        }
        if sec == "account" {
            let p = AccountPage(frame: area.bounds)
            p.autoresizingMask = [.width, .height]
            area.addSubview(p)
            accountPage = p
            return
        }
        if sec == "appearance" {
            let p = AppearancePanel()
            p.onChange = { [weak self] in
                (self?.view.window as? MainWindow)?.applySettings()
            }
            appearancePanel = p
            p.frame = area.bounds
            p.autoresizingMask = [.width, .height]
            area.addSubview(p)
        }
    }
    func refreshHosts() { hostsPage?.reload() }
    var snippetsRef: SnippetsPage? { snippetsPage }
    var knownRef: KnownPage? { knownPage }
    var forwardRef: ForwardPage? { forwardPage }
    var accountRef: AccountPage? { accountPage }
    var logsRef: LogsPage? { logsPage }
    /// dev hook 找页面（page(HostsPage.self) 走 contentCard 子树）
    /// SFTP 连接失败卡“编辑主机”入口：临时 HostStore 取 rec → 同
    /// hosts 页的编辑 sheet（HostForm + apply 写回同一对象）。
    func editHostById(_ id: String, in parent: NSWindow) {
        // The Vault view is detached while SSH/SFTP is visible. The caller's
        // window remains the presentation anchor even when no HostsPage exists.
        let w = DialogRegistry.sheetParent(for: parent)
        let store = HostStore()
        store.reload()
        guard let h = store.hosts.first(where: { $0.id == id }) else {
            let alert = NSAlert()
            alert.messageText = L("主机对象不存在或已删除")
            alert.addButton(withTitle: L("关闭"))
            DialogRegistry.shared.present(alert: alert, kind: "host-missing", in: w) { _ in }
            return
        }
        presentHostEditor(h, in: w)
    }
    func newHost(in parent: NSWindow) {
        presentHostEditor(nil, in: DialogRegistry.sheetParent(for: parent))
    }
    private func presentHostEditor(_ h: HostRec?, in w: NSWindow) {
        let persistence = QuickSSHHostStore()
        let sheet = HostEditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
            styleMask: [.borderless], backing: .buffered, defer: false)
        sheet.isOpaque = false
        sheet.backgroundColor = .clear
        sheet.hasShadow = true
        sheet.isReleasedWhenClosed = false
        let form = HostForm(frame: NSRect(x: 0, y: 0, width: 520, height: 640),
                            title: h == nil ? L("新建主机") : L("编辑主机"))
        if let h { form.fill(h) }
        form.onSave = { [weak form] rec, pw in
            switch persistence.save(rec, password: pw) {
            case .failure(.host):
                form?.restorePasswordForRetry(pw)
                if let root = w.contentView { OperationFeedback.info(L("保存主机失败，请重试"), in: root, kind: .err) }
                return
            case .failure(.password):
                var saved = rec; saved.id = persistence.savedID ?? rec.id
                form?.fill(saved)
                form?.restorePasswordForRetry(pw)
                if let root = w.contentView { OperationFeedback.info(L("主机字段已保存，但密码未保存，请重新输入后重试"), in: root, kind: .err) }
                return
            case .success: break
            }
            w.endSheet(sheet)
            if let root = w.contentView { OperationFeedback.info(h == nil ? L("主机已创建") : L("主机已更新"), in: root) }
        }
        form.onCancel = { w.endSheet(sheet) }
        sheet.contentView = form
        sheet.initialFirstResponder = form.initialField
        sheet.fitToParent(w) { _ in 640 }
        sheet.present(in:w)
    }

    func page<T: NSView>(_ t: T.Type) -> T? {
        func walk(_ v: NSView) -> T? {
            for s in v.subviews {
                if let m = s as? T { return m }
                if let m = walk(s) { return m }
            }
            return nil
        }
        return walk(sectionArea)
    }
}

/// 固定的 SFTP 标签页（pinned）：SftpView 双栏浏览器。
final class SFTPTab: TermTab {
    let sftp: SftpView
    init() {
        let v = SftpView()
        sftp = v
        super.init(title: "SFTP", view: v)
        closable = false
        iconName = "folder"
        sftp.tab = self
        sftp.hostEditor = { [weak self] id in
            (self?.view.window as? MainWindow)?.editHostById(id)
        }
    }
    /// linux hb_sftp_view_open_host：左 Local，右该 host。
    func openHost(_ id: String) {
        sftp.panes[0].pick(nil)
        sftp.panes[1].pick(id)
    }
    override func dismissOverlays() { sftp.closeMenus() }
    /// 远端 pane 的 ConnCtl 集合（日志行收尾/断开用）
    var devState: String { sftp.devState }
    override var running: Bool {
        panesAlive() || sftp.xers.contains { $0.state == .run }
    }
    private func panesAlive() -> Bool {
        sftp.panes.contains { $0.sess != nil || $0.ctl != nil }
    }
    /// linux hb_sftp_view_online：每个已连接的远端 pane +1。
    override var onlineCount: Int {
        sftp.panes.filter { $0.sess != nil }.count
    }
    /// linux hb_sftp_view_disconnect_all：远端 pane 回 select。
    override func disconnect() { sftp.disconnectAll() }
    /// 休眠唤醒不走 restart：用户重新挑选远端（linux 同）。
    override var wakeReconnectable: Bool { false }
    override func kill() {
        sftp.teardown()   // 各 pane ConnCtl cancel+join → 日志行收尾
        super.kill()
    }
    deinit { sftp.teardown() }
}
