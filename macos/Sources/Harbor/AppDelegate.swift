import AppKit
import CHarbor
import HarborKit
import ServiceManagement

/// Menu key equivalents run before a table's keyDown. Respect the actual field
/// editor/table before falling back to terminal-specific selection behavior.
@discardableResult
func selectAllInNativeEditor(_ window: NSWindow?) -> Bool {
    guard let responder = window?.firstResponder,
          responder is NSTextView || responder is NSTableView else { return false }
    return responder.tryToPerform(#selector(NSText.selectAll(_:)), with: nil)
}

// ---------- AppDelegate + 菜单 ----------
final class App: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    var win: MainWindow!
    let closedSessions = ClosedSessionStack()
    var recovery: SessionRecoveryCoordinator?
    private var quitRestoreChoice: Bool?
    private var sessionWindows: [MainWindow] = []
    private var performanceRun: PerformanceRun?
    var mainWindows: [MainWindow] { (([win].compactMap { $0 }) + sessionWindows).filter { !$0.sessionWindowClosed } }
    private lazy var dockMenuController = DockMenuController(windows: { [weak self] in
        guard let self else { return [] }
        let main = self.mainWindows.flatMap { window in
            window.tabs.enumerated().map { index, tab in
                DockMenuController.Entry(window: window, title: tab.title, tabID: tab.id,
                                         isSelected: index == window.selTab,
                                         selectTab: { [weak window] in
                    guard let window, index != window.selTab else { return }
                    window.select(index)
                })
            }
        }
        let tabs = self.mainWindows.flatMap(\.tabs).compactMap { $0 as? DesktopTab }
        let desktops = tabs.compactMap(\.popoutWindow).map { DockMenuController.Entry(window: $0, title: $0.title) }
        return main + desktops + tabs.flatMap { $0.remoteDockEntries }
    }, newWindow: { [weak self] in self?.newWindow() })
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { dockMenuController.makeMenu() }
    private var commandWindow: MainWindow { (NSApp.keyWindow as? MainWindow) ?? (NSApp.mainWindow as? MainWindow) ?? mainWindows.first ?? win }
    func closeEmptySessionWindow(_ window:MainWindow, activating preferred:MainWindow? = nil) {
        let open = mainWindows.filter { $0.isVisible || $0.isMiniaturized }
        let survivors = open.filter { $0 !== window }
        guard open.contains(where: { $0 === window }),window.attachedSheet == nil,
              MainWindow.shouldCloseEmptySessionWindow(tabs:window.tabs,openWindowCount:open.count),
              let next = survivors.first(where: { $0 === preferred })
                ?? survivors.first(where: { $0.isKeyWindow })
                ?? survivors.first(where: { $0.isVisible && !$0.isMiniaturized }) ?? survivors.first else { return }
        if win === window {
            // Menu-bar reopen, menus and future forwarding prompts must follow
            // the surviving window rather than resurrect the closed original.
            sessionWindows.removeAll { $0 === next }; win = next
            ForwardMgr.shared.window = next
            inheritedTextMotion = InheritedTextMotion(in:next.content,initial:Theme.text)
            #if DEBUG
            dev?.win = next
            #endif
        }
        // This is disposal of an emptied window, independent of close-to-tray.
        window.close()
        if next.isMiniaturized { next.deminiaturize(nil) }
        next.makeKeyAndOrderFront(nil)
    }
    func newSessionWindow(at screenPoint:NSPoint? = nil) -> MainWindow {
        let window = MainWindow(startServices:false)
        window.permitsRemoteImmersion = true
        window.minSize.width = 560
        window.setContentSize(NSSize(width:1180,height:780)); window.center()
        if let screenPoint,let screen = NSScreen.screens.first(where: { $0.frame.contains(screenPoint) }) {
            window.setFrame(TabWindowDrag.newWindowFrame(at:screenPoint,size:window.frame.size,visibleFrame:screen.visibleFrame),display:false)
        }
        sessionWindows.append(window)
        NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:.main) { [weak self,weak window] _ in
            self?.sessionWindows.removeAll { $0 === window }
        }
        window.makeKeyAndOrderFront(nil); return window
    }
    #if DEBUG
    var dev: DevServer?
    #endif
    func applicationWillFinishLaunching(_ n: Notification) {
        // Notification responses can arrive during launch. Install the UN
        // delegate before creating windows or completing application launch.
        _ = NotifyCenter.shared.system
        // 自己的 tab 模型；关掉系统窗口恢复（崩溃历史弹窗会阻塞无头测试）。
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        #if DEBUG
        // 在 didFinish（系统恢复弹窗会阻塞它）之前先起 dev.sock。
        if ProcessInfo.processInfo.environment["HARBOR_DEV_ACTIONS"] == "1" {
            dev = DevServer(win: nil)
        }
        #endif
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        let notificationLaunch = n.userInfo?[NSApplication.launchUserNotificationUserInfoKey] != nil
        // MenuBar/SleepPolicy/applyLoginItem 都会经 Vault 取设置——
        // 必须先建主窗口：全新数据目录下首次触 Vault 会弹 DEK
        // runModal，不能发生在窗口存在之前（会阻塞 launch）。
        // FR-15 语言：装 en 表 + 给 core 装翻译钩子（会话线程也会
        // 调 HB_TR；表不可变、无锁查询）。必须在任何 UI 构建之前，
        // 否则视图创建期已固化的文案会与新语言混杂。language 是设备
        // 本地设置，启动期读 dataDir 镜像（兼容旧 UserDefaults），
        // 不碰 Vault（首次触库会弹 DEK runModal，阻塞 launch）。
        let startupLang = Lang.loadStartupSetting()
        Lang.apply(startupLang.rawValue)
        hb_set_translator { Lang.cTranslate($0) }
        // Observe key/close events before any owned window is presented.
        _ = dockMenuController
        win = MainWindow()
        buildMenus()
        MenuBar.shared.install()
        SleepPolicy.shared.install()
        applyLoginItem()
        SSHAgentService.shared.startIfConfigured()
        _ = TeamVaultService.shared
        // --background：登录项/菜单栏后台启动 —— 不显示主窗口
        // （linux --background 同义；窗口照常创建，随时可唤回）。
        let bg = ProcessInfo.processInfo.arguments
            .contains("--background")
        if !bg && !notificationLaunch && !notificationActivationReceived {
            startupPresentationPending = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.startupPresentationPending else { return }
                self.startupPresentationPending = false
                if self.recovery == nil { self.win.center() }
                if PerformanceRun.requested { PerformanceRun.positionWindow(self.win) }
                self.win.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps:true)
            }
        } else {
            NSApp.setActivationPolicy(.accessory)
        }
        // --local：启动即开一个本地终端（scripting/冒烟测试用；
        // 与 linux 端等价入口 newtab 对应）。
        if ProcessInfo.processInfo.arguments.contains("--local") || PerformanceRun.requested {
            win.newLocalTab()
        }
        // FR-15 主题 + 快捷键：settings.ui_theme/shortcuts_macos
        // 经同步推送或界面修改都要即时重应用。
        applyTheme()
        ShortcutKit.shared.reload()    // 有效绑定 → 菜单键位
        appObs = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            if Theme.mode == .system { self?.applyTheme() }
        }
        NotificationCenter.default.addObserver(
            forName: .hbVaultChanged, object: nil, queue: .main)
        { [weak self] n in
            if (n.userInfo?["type"] as? String) == "settings" {
                self?.applyTheme()
                self?.mainWindows.forEach { $0.applySettings() }
                ShortcutKit.shared.reload()
            }
        }
        #if DEBUG
        if dev == nil,
           ProcessInfo.processInfo.environment["HARBOR_DEV_ACTIONS"] == "1" {
            dev = DevServer(win: win)
        }
        dev?.win = win
        #endif
        if PerformanceRun.requested { performanceRun = PerformanceRun(window:win) }
        else {
            let coordinator = SessionRecoveryCoordinator(app:self,directory:Vault.shared.dataDir)
            recovery = coordinator
            do { try coordinator.start() }
            catch { terminalInputFeedback(L("会话布局读取失败，已打开干净工作台"),in:win.content) }
        }
        enableRemoteShortcuts()
    }
    func enableRemoteShortcuts() {
        shortcutReady = true
        let requests = pendingShortcuts
        pendingShortcuts.removeAll()
        for url in requests { openRemoteShortcut(url) }
    }
    private var shortcutReady = false
    private var pendingShortcuts: [URL] = []
    func application(_ application: NSApplication, open urls: [URL]) {
        var seen = Set<URL>()
        for url in urls where url.isFileURL && url.pathExtension == "harborremoteapp" {
            guard seen.insert(url).inserted else { continue }
            if shortcutReady { openRemoteShortcut(url) }
            else if !pendingShortcuts.contains(url) { pendingShortcuts.append(url) }
        }
    }
    private func openRemoteShortcut(_ url: URL) {
        let key = url.deletingPathExtension().lastPathComponent
        guard let (id,request) = try? RemoteAppShortcut.resolve(url,dataDir:Vault.shared.dataDir),
              let host = Vault.shared.get(id) else {
            RemoteAppShortcut.stopProxy(key)
            showMainWindow()
            terminalInputFeedback(L("启动入口已失效，请检查主机和收藏应用。"),in:win.content)
            return
        }
        defer { hb_obj_free(host) }
        guard !hb_obj_tombstone(host), hb_obj_type(host).str == "host", hb_obj_get_str(host,"proto").str == "rdp" else {
            RemoteAppShortcut.stopProxy(key)
            showMainWindow()
            terminalInputFeedback(L("启动入口已失效，请检查主机和收藏应用。"),in:win.content)
            return
        }
        for window in mainWindows {
            guard let tab = window.tabs.compactMap({ $0 as? DesktopTab }).first(where:{ $0.shortcutKey == key }) else { continue }
            window.selectTab(tab)
            DockMenuController.activateWindow(window)
            tab.remoteAppWindows?.activateFromProxy()
            return
        }
        showMainWindow()
        let name = hb_obj_get_str(host,"name").str
        win.openDesktop(hostId:id,title:name.isEmpty ? hb_obj_get_str(host,"address").str : name,launch:request,shortcutKey:key)
    }
    private var appObs: NSKeyValueObservation?
    private var startupPresentationPending = false
    private var notificationActivationReceived = false
    func suppressNotificationLaunchPresentation() {
        notificationActivationReceived = true
        startupPresentationPending = false
    }
    private var applyingAppearance = false
    private var inheritedTextMotion: InheritedTextMotion?
    private var appliedInitialTheme = false
    private var appliedThemeSignature: String?

    /// ui_theme: light→强制亮 / dark→强制暗 / system→NSApp 跟随系统。
    /// Theme.mode 决定 token 解析；reapply 重算注册的 layer/文字色，
    /// 逐 view 标脏重绘（draw 路径按访问时 mode 现取色）。
    func applyTheme() {
        guard !applyingAppearance else { return }
        applyingAppearance = true
        defer { applyingAppearance = false }
        if inheritedTextMotion == nil, let root = win?.content {
            inheritedTextMotion = InheritedTextMotion(in: root,initial: Theme.text)
        }
        let m = Vault.shared.setting("ui_theme") ?? "light"
        let mode = Theme.Mode(rawValue: m) ?? .light
        let id = AppTheme.for(Vault.shared.setting("app_theme")).id
        let effective = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])?.rawValue ?? ""
        let signature = mode.rawValue + ":" + id + (mode == .system ? ":" + effective : "")
        guard appliedThemeSignature != signature || Theme.mode != mode || Theme.appThemeID != id else { return }
        TactileFeedback.finishAll()
        Theme.mode = mode
        Theme.appThemeID = id
        appliedThemeSignature = signature
        switch Theme.mode {
        case .light:
            if NSApp.appearance?.name != .aqua { NSApp.appearance = NSAppearance(named:.aqua) }
        case .dark:
            if NSApp.appearance?.name != .darkAqua { NSApp.appearance = NSAppearance(named:.darkAqua) }
        case .system:
            if NSApp.appearance != nil { NSApp.appearance = nil }
        }
        inheritedTextMotion?.change(to: Theme.text,animated: appliedInitialTheme)
        appliedInitialTheme = true
        Theme.reapply()
        for w in NSApp.windows { markDirty(w.contentView) }
        NotificationCenter.default.post(name:.init("hb.app.theme"),object:nil)
    }
    private func markDirty(_ v: NSView?) {
        guard let v else { return }
        v.needsDisplay = true
        v.subviews.forEach { markDirty($0) }
    }

    /// 显示主窗口（系统通知点击、菜单栏"显示 Harbor"同路）。
    /// 窗口被关到菜单栏（orderOut）或 accessory 策略下都能唤回。
    func showMainWindow() {
        if win?.sessionWindowClosed == true {
            win = mainWindows.first ?? MainWindow(startServices:false)
            sessionWindows.removeAll { $0 === win }
            ForwardMgr.shared.window = win
            inheritedTextMotion = InheritedTextMotion(in:win.content,initial:Theme.text)
            #if DEBUG
            dev?.win = win
            #endif
            recovery?.windowClosed(win)
        }
        guard let win else { return }
        DockMenuController.activateWindow(win)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool) -> Bool {
        // AppKit counts auxiliary windows too. Prefer the frontmost session
        // on this Space, including detached desktops, before restoring a main window.
        if sender.modalWindow == nil, !dockMenuController.raiseVisibleSession(in: sender) {
            showMainWindow()
        }
        return true
    }
    func showNotificationTarget(_ target: UUID) {
        guard let window = mainWindows.first(where: {
            MainWindow.notificationTabIndex(target: target, tabs: $0.tabs) != nil
        }) else { showMainWindow(); return }
        NSApp.setActivationPolicy(.regular)
        window.selectNotificationTarget(target)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    // Closing the last idle window leaves the macOS application running.
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication)
        -> Bool {
        false
    }

    /// start_at_login → SMAppService.mainApp 注册/注销（macOS 13+）。
    /// 启动时对齐一次设置意图（注册表可能被系统重置）；
    /// 返回错误描述（ad-hoc 签名也可能被系统拒绝 → 设置页显示）。
    @discardableResult
    func applyLoginItem() -> String? {
        let want = Vault.shared.settingsBool("start_at_login", false)
        let svc = SMAppService.mainApp
        // 未开启且未注册 → 什么都不做（unregister 未注册会抛错）。
        guard want || svc.status != .notRegistered else { return nil }
        do {
            if want { try svc.register() }
            else { try svc.unregister() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
    /// dev 可读：.notRegistered/.enabled/.requiresApproval/.notFound
    var devLoginStatus: String {
        "\(SMAppService.mainApp.status.rawValue)"
    }

    var exitPolicy: String {
        let value = Vault.shared.setting("session_exit_policy") ?? "ask"
        return ["ask","restore","clean"].contains(value) ? value : "ask"
    }
    var restoreAtQuit: Bool { quitRestoreChoice ?? (exitPolicy == "restore" || (exitPolicy == "ask" && Vault.shared.settingsBool("session_restore_choice",true))) }
    func makeQuitAlert() -> (NSAlert,NSButton,NSButton) {
        let alert = NSAlert()
        alert.messageText = L("仍有会话在运行")
        let tabs = mainWindows.flatMap(\.tabs).filter { $0.running }
        let ssh = tabs.flatMap { ($0 as? WsTab)?.ws.leavesList ?? [$0] }.filter { $0 is SSHTab && $0.running }.count
        let workspace = tabs.filter { ($0 as? WsTab)?.ws.isWorkspace == true }.count
        let desktops = tabs.filter { $0 is DesktopTab }.count
        alert.informativeText = String(format:L("%d 个 SSH · %d 个 Workspace · %d 个 RDP/VNC\n退出 Harbor 将终止所有活动会话。"),ssh,workspace,desktops)
        alert.addButton(withTitle:L("退出")); alert.addButton(withTitle:L("取消"))
        let restore = NSButton(checkboxWithTitle:L("下次打开 Harbor 时恢复这些窗口和标签页"),target:nil,action:nil)
        restore.state = Vault.shared.settingsBool("session_restore_choice",true) ? .on : .off
        restore.setAccessibilityIdentifier("quit-restore-layout")
        let remember = NSButton(checkboxWithTitle:L("下次不再询问"),target:nil,action:nil)
        remember.setAccessibilityIdentifier("quit-remember-policy")
        let stack = NSStackView(views:[restore,remember]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.frame = NSRect(x:0,y:0,width:max(360,stack.fittingSize.width),height:64)
        alert.accessoryView = stack
        return (alert,restore,remember)
    }
    func acceptQuit(restore:Bool,remember:Bool) {
        quitRestoreChoice = restore
        Vault.shared.setSettingsBool("session_restore_choice",restore)
        if remember { Vault.shared.setSetting("session_exit_policy",restore ? "restore" : "clean") }
    }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        guard win != nil else { return .terminateNow }
        guard mainWindows.contains(where:{ $0.tabs.contains(where:{ $0.running }) }),exitPolicy == "ask" else { return .terminateNow }
        if DialogRegistry.shared.pendingTerminate { return .terminateLater }
        showMainWindow()
        let (alert,restore,remember) = makeQuitAlert()
        DialogRegistry.shared.pendingTerminate = true
        DialogRegistry.shared.present(alert:alert,kind:"quit-confirm",in:win) { [weak self] ok in
            guard DialogRegistry.shared.pendingTerminate else { return }
            DialogRegistry.shared.pendingTerminate = false
            if ok { self?.acceptQuit(restore:restore.state == .on,remember:remember.state == .on) }
            NSApp.reply(toApplicationShouldTerminate:ok)
        }
        return .terminateLater
    }

    // terminateNow 不保证 windowWillClose —— 显式 kill 全部 tab
    // （ConnCtl.join 收尾日志行；等价 linux hb_conn_ctl_dispose）。
    func applicationWillTerminate(_ n: Notification) {
        SleepPolicy.shared.releaseAssertion()
        recovery?.finish(restoreOnLaunch:restoreAtQuit)
        SSHAgentService.shared.stop()
        ForwardMgr.shared.stopAll()   /* 摘掉转发会话；enabled 不动 */
        mainWindows.forEach { $0.tabs.forEach { $0.kill() } }
        #if DEBUG
        dev?.removeSocket()
        PairedFrameSample.flushReports()
        #endif
    }

    private func item(_ t: String, _ a: Selector?, _ k: String,
                      _ m: NSEvent.ModifierFlags = .command,
                      id: String? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
        i.keyEquivalentModifierMask = m
        if let id { i.identifier = NSUserInterfaceItemIdentifier(id) }
        return i
    }
    func buildMenus() {
        let main = NSMenu()
        let app = NSMenuItem()
        main.addItem(app)
        let am = NSMenu(title: "Harbor")
        am.addItem(item(L("关于 Harbor"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "", id: "about"))
        am.addItem(.separator())
        am.addItem(item(L("设置…"), #selector(showSettings), ",", id: "settings"))
        am.addItem(.separator())
        am.addItem(item(L("退出 Harbor"), #selector(NSApplication.terminate(_:)), "q", id: "quit"))
        app.submenu = am

        let file = NSMenuItem()
        main.addItem(file)
        let fm = NSMenu(title: L("文件"))
        fm.addItem(item(L("新建窗口"), #selector(newWindow), "n", id: "new-window"))
        fm.addItem(item(L("新建标签页"), #selector(newTab), "t", id: "new-local-tab"))
        fm.addItem(item(L("重新打开关闭的标签页"), #selector(reopenTab), "t", [.command,.shift],id:"reopen-tab"))
        fm.addItem(item(L("串口终端"), #selector(newSerial), "", id: "new-serial"))
        fm.addItem(item(L("打开录制回放…"),#selector(openRecording),"",id:"open-recording"))
        fm.addItem(item("SSH Agent…", #selector(showSSHAgent), "", id: "ssh-agent"))
        fm.addItem(item(L("预览 Markdown"),#selector(openMarkdown),"m",[.command,.shift],id:"markdown-preview"))
        fm.addItem(item(L("命令面板"), #selector(openPalette), "k", id: "palette"))
        fm.addItem(item(L("新建工作区…"), #selector(openWorkspacePicker),
                        "w", [.command, .option], id: "new-workspace"))
        fm.addItem(item(L("关闭标签页"), #selector(closeTab), "w", id: "close-tab"))
        fm.addItem(item(L("关闭当前窗格"), #selector(closePane), "w",
                        [.command, .shift], id: "close-pane"))
        file.submenu = fm

        let edit = NSMenuItem()
        main.addItem(edit)
        let em = NSMenu(title: L("编辑"))
        em.addItem(item(L("撤销"), NSSelectorFromString("undo:"), "z", id: "undo"))
        em.addItem(item(L("重做"), NSSelectorFromString("redo:"), "z",
                        [.command, .shift], id: "redo"))
        em.addItem(.separator())
        // Standard selectors give the native field editor first refusal.
        // The delegate remains the fallback for the focused terminal pane.
        em.addItem(item(L("剪切"), #selector(NSText.cut(_:)), "x"))
        em.addItem(item(L("拷贝"), #selector(NSText.copy(_:)), "c", id: "copy"))
        em.addItem(item(L("粘贴"), #selector(NSText.paste(_:)), "v", id: "paste"))
        em.addItem(item(L("全选"), #selector(selectAll), "a", id: "select-all"))
        em.addItem(.separator())
        edit.submenu = em

        let sess = NSMenuItem()
        main.addItem(sess)
        let sm = NSMenu(title: L("会话"))
        sm.addItem(item(L("向右分屏"), #selector(splitRight), "d",
                        [.command, .shift], id: "split-right"))
        sm.addItem(item(L("向下分屏"), #selector(splitDown), "e",
                        [.command, .shift], id: "split-down"))
        sm.addItem(item(L("输入广播"), #selector(toggleBroadcast), "b",
                        [.command, .shift], id: "broadcast"))
        sm.addItem(item(L("开始录制…"),#selector(toggleRecording),"",id:"recording"))
        sm.addItem(.separator())
        sm.addItem(item(L("焦点移到左侧窗格"), #selector(moveLeft),
                        "", [.command, .option], id: "pane-left"))
        sm.addItem(item(L("焦点移到右侧窗格"), #selector(moveRight),
                        "", [.command, .option], id: "pane-right"))
        sm.addItem(item(L("焦点移到上方窗格"), #selector(moveUp),
                        "", [.command, .option], id: "pane-up"))
        sm.addItem(item(L("焦点移到下方窗格"), #selector(moveDown),
                        "", [.command, .option], id: "pane-down"))
        let remote = NSMenuItem(title:L("远程桌面"),action:nil,keyEquivalent:"")
        let remoteMenu = NSMenu(title:L("远程桌面"))
        for (title,command) in [(L("发送 Ctrl+Alt+Del"),"cad"),(L("发送 Win"),"win"),(L("只读观看"),"readonly"),(L("适应窗口（取消=原始大小）"),"fit"),(L("快捷键透传"),"pass"),(L("远程桌面显示与转发"),"settings")] {
            let entry = item(title,#selector(remoteCommand(_:)),""); entry.representedObject = command; remoteMenu.addItem(entry)
        }
        remote.submenu = remoteMenu; sm.addItem(.separator()); sm.addItem(remote)
        sess.submenu = sm
        // ⌘⌥←→↑↓：keyEquivalent 用 unicode arrow
        let arrowKeys: [String: String] = [
            "pane-left": "\u{f702}", "pane-right": "\u{f703}",
            "pane-up": "\u{f700}", "pane-down": "\u{f701}",
        ]
        for m in sm.items {
            if let id = m.identifier?.rawValue, let k = arrowKeys[id] {
                m.keyEquivalent = k
            }
        }

        let view = NSMenuItem()
        main.addItem(view)
        let vm = NSMenu(title: L("显示"))
        vm.addItem(item(L("放大字体"), #selector(fontPlus), "+", id: "font-plus"))
        vm.addItem(item(L("缩小字体"), #selector(fontMinus), "-", id: "font-minus"))
        vm.addItem(item(L("实际大小"), #selector(fontReset), "0", id: "font-reset"))
        vm.addItem(.separator())
        vm.addItem(item(L("上一个标签页"), #selector(prevTab), "[",
                        [.command, .shift], id: "prev-tab"))
        vm.addItem(item(L("下一个标签页"), #selector(nextTab), "]",
                        [.command, .shift], id: "next-tab"))
        for i in 1...9 {
            vm.addItem(item(String(format: L("标签页 %d"), i), #selector(gotoTab(_:)),
                            "\(i)", id: "tab-\(i)"))
        }
        view.submenu = vm

        let win = NSMenuItem()
        main.addItem(win)
        let wm = NSMenu(title: L("窗口"))
        wm.addItem(item(L("最小化"), #selector(NSWindow.miniaturize(_:)), "m"))
        wm.addItem(item(L("缩放"), #selector(NSWindow.zoom(_:)), ""))
        win.submenu = wm

        let help = NSMenuItem()
        main.addItem(help)
        help.submenu = NSMenu(title: L("帮助"))

        NSApp.mainMenu = main
    }
    private var activeDesktop: DesktopTab? {
        if let window = NSApp.keyWindow as? RemoteAppWindow {
            return mainWindows.flatMap(\.tabs).compactMap { $0 as? DesktopTab }.first { desktop in
                desktop.remoteAppWindows?.entries.values.contains { $0.window === window } == true
            }
        }
        if let window = NSApp.keyWindow as? RemoteDesktopWindow {
            return mainWindows.flatMap(\.tabs).compactMap { $0 as? DesktopTab }.first { $0.popoutWindow === window }
        }
        return commandWindow.tabs[commandWindow.selTab] as? DesktopTab
    }
    @objc private func remoteCommand(_ item:NSMenuItem) {
        if let command = item.representedObject as? String { activeDesktop?.performRemoteCommand(command) }
    }
    private var recordingLeaf:TermTab? {
        let window=commandWindow
        guard window.tabs.indices.contains(window.selTab) else { return nil }
        let tab=window.tabs[window.selTab]
        return (tab as? WsTab)?.ws.focusedLeaf ?? tab
    }
    @objc private func toggleRecording() { if let leaf=recordingLeaf { TerminalRecordingActions.toggle(leaf,in:commandWindow) } }
    @objc private func openRecording() { TerminalRecordingActions.open(in:commandWindow) }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(reopenTab) { return commandWindow.closedSessionStack.count > 0 }
        if item.action == #selector(toggleRecording) {
            let leaf=recordingLeaf;item.title=leaf?.recordingOn == true ? L("停止录制") : L("开始录制…");item.state=leaf?.recordingOn == true ? .on : .off
            return leaf?.session?.alive == true
        }
        guard item.action == #selector(remoteCommand(_:)) else { return true }
        guard let desktop = activeDesktop, let command = item.representedObject as? String else {
            item.state = .off; return false
        }
        item.state = desktop.remoteCommandState(command)
        return !desktop.dead
    }
    @objc func newTab() { if mainWindows.isEmpty { showMainWindow() }; commandWindow.newTabPage() }
    @objc func reopenTab() { commandWindow.reopenClosedTab() }
    @objc func newSerial() { commandWindow.showSerialForm() }
    @objc func showSSHAgent() { SSHAgentSettings.present(in:commandWindow) }
    @objc func newWindow() {
        NSApp.setActivationPolicy(.regular)
        let window = newSessionWindow()
        window.newTabPage()
        DockMenuController.activateWindow(window)
    }
    @objc func openMarkdown() {
        let tab = commandWindow.tabs[commandWindow.selTab]
        let leaf = (tab as? WsTab)?.ws.focusedLeaf ?? tab
        leaf.markdown.open()
    }
    @objc func openPalette() { commandWindow.openPalette() }
    @objc func openWorkspacePicker() { commandWindow.openWorkspacePicker() }
    @objc func closePane() { commandWindow.wsClosePane() }
    @objc func openFind() { commandWindow.wsFind() }
    @objc func splitRight() { commandWindow.wsSplitRight() }
    @objc func splitDown() { commandWindow.wsSplitDown() }
    @objc func toggleBroadcast() { commandWindow.wsBroadcast() }
    @objc func toggleFocusMode() { commandWindow.wsFocusMode() }
    @objc func moveLeft() { commandWindow.wsMove(0) }
    @objc func moveRight() { commandWindow.wsMove(1) }
    @objc func moveUp() { commandWindow.wsMove(2) }
    @objc func moveDown() { commandWindow.wsMove(3) }
    @objc func closeTab() {
        closeActiveTab(in:NSApp.keyWindow)
    }
    func closeActiveTab(in window: NSWindow?) {
        if let window = window as? RemoteAppWindow { window.performClose(nil); return }
        commandWindow.closeTab(commandWindow.selTab)
    }
    @objc func copy(_ sender: Any?) { commandWindow.tabs[commandWindow.selTab].term?.copySelection() }
    @objc func paste(_ sender: Any?) { commandWindow.tabs[commandWindow.selTab].term?.paste() }
    @objc func selectAll() {
        if !(commandWindow.firstResponder is NSTextView), commandWindow.tabs[commandWindow.selTab] === commandWindow.vaultTab, commandWindow.vaultTab.selectAllHosts() { return }
        if selectAllInNativeEditor(NSApp.keyWindow ?? commandWindow.attachedSheet ?? commandWindow) { return }
        commandWindow.tabs[commandWindow.selTab].term?.selectAll(nil)
    }
    @objc func prevTab() { commandWindow.select((commandWindow.selTab + commandWindow.tabs.count - 1)
                                      % max(commandWindow.tabs.count, 1)) }
    @objc func nextTab() { commandWindow.select((commandWindow.selTab + 1)
                                      % max(commandWindow.tabs.count, 1)) }
    @objc func gotoTab(_ s: NSMenuItem) {
        if let i = Int(String(s.title.last!)) { commandWindow.select(i - 1) }
    }
    private var fontBase: CGFloat = 14
    @objc func fontPlus() { setFont(+1) }
    @objc func fontMinus() { setFont(-1) }
    @objc func fontReset() { setFont(0) }
    private func setFont(_ d: CGFloat) {
        let t = commandWindow.tabs[commandWindow.selTab].term
        if d == 0 { t?.fontSize = fontBase }
        else { t?.fontSize += d }
    }
    @objc func showSettings() {
        commandWindow.vaultTab.sidebar.select(7)
        commandWindow.showSection(7)
    }
}
