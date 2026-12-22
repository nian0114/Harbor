#if DEBUG
import Foundation
import AppKit
import QuartzCore
import ScreenCaptureKit
import CHarbor
import HarborKit

/// 开发钩子（仅 DEBUG + HARBOR_DEV_ACTIONS=1）：
/// $HARBOR_DATA_DIR/dev.sock 上的行协议。配合 scripts/dev-mac.sh。
final class DevServer {
    private var fd: Int32 = -1
    private var boundSocket: stat?
    private var src: DispatchSourceRead?
    private let ioQueue = DispatchQueue(label: "harbor.dev.io")
    /// 可在 IO 线程直接执行的命令（仅触 DialogRegistry 的 sheet 控件）。
    private let offMainSafe: Set<String> = [
        "postkey", "quit-reply",
    ]
    private static let capturePanelOverrides: Void = {
        for (original, replacement) in [
            ("runModal", "hb_captureRunModal"),
            ("beginWithCompletionHandler:", "hb_captureBeginWithCompletionHandler:"),
            ("beginSheetModalForWindow:completionHandler:", "hb_captureBeginSheetModalForWindow:completionHandler:"),
        ] {
            if let a = class_getInstanceMethod(NSSavePanel.self, NSSelectorFromString(original)),
               let b = class_getInstanceMethod(NSSavePanel.self, NSSelectorFromString(replacement)) {
                method_exchangeImplementations(a, b)
            }
        }
    }()
    private var screenShotState = "idle"
    private var scrollState = "idle"
    private var recoveryClipboard: NSPasteboard?
    private var recoveryExpected: String?
    private var trackedMenu: NSMenu?
    private var menuObservers: [NSObjectProtocol] = []
    weak var win: MainWindow?
    let path: String

    /// 在主 runloop 上执行。dispatch .main 在 NSApp.terminate 的
    /// _shouldTerminate 嵌套事件循环 / sheet 模态期不会 drain，dev 命令饿死；
    /// 这里把 block 注册到各常用 runloop mode，先到先执行（主线程单发，flag 去重）。
    private func runOnMain(_ b: @escaping () -> Void) {
        final class Box { var done = false }
        let box = Box()
        let wrap: () -> Void = {
            guard !box.done else { return }
            box.done = true
            b()
        }
        DispatchQueue.main.async(execute: wrap)
        for m in [RunLoop.Mode.default.rawValue,
                  RunLoop.Mode.modalPanel.rawValue,
                  RunLoop.Mode.eventTracking.rawValue,
                  "NSConnectionReplyMode"] {
            CFRunLoopPerformBlock(CFRunLoopGetMain(), m as CFString, wrap)
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    init?(win: MainWindow?) {
        self.win = win
        if ProcessInfo.processInfo.environment["HARBOR_CAPTURE_PANEL_DIR"] != nil {
            _ = Self.capturePanelOverrides
        }
        path = Vault.shared.dataDir.appendingPathComponent("dev.sock").path
        menuObservers.append(NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { [weak self] n in
                self?.trackedMenu = n.object as? NSMenu
            })
        menuObservers.append(NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { [weak self] n in
                if self?.trackedMenu === (n.object as? NSMenu) { self?.trackedMenu = nil }
            })
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        // A shell started by a debug command must not keep the listener alive.
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else {
            close(fd)
            fd = -1
            return nil
        }
        // listen fd 非阻塞：accept 循环靠 EAGAIN 收尾，不能堵主队列
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        var pathBuf = [CChar](repeating: 0, count: 104)
        _ = path.withCString { strncpy(&pathBuf, $0, 103) }
        withUnsafeMutableBytes(of: &addr.sun_path) { dst in
            dst.copyBytes(from: pathBuf.map { UInt8(bitPattern: $0) })
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, len) } } == 0 && listen(fd, 4) == 0
        guard ok else { return nil }
        var info = stat()
        if lstat(path, &info) == 0 { boundSocket = info }
        // 读/accept 走后台队列，命令再经 CFRunLoopPerformBlock(AllModes) 上主线程。
        // 不能用 .main 派发队列：NSApp.terminate 的 _shouldTerminate 嵌套事件循环
        // 和 sheet 模态期都不 drain 主派发队列，dev 命令会饿死（quit 确认无法驱动）。
        let s = DispatchSource.makeReadSource(fileDescriptor: fd,
                                              queue: ioQueue)
        s.setEventHandler { [weak self] in
            self?.accept()
        }
        s.resume()
        src = s
    }
    // AppKit can terminate without releasing the delegate or the active quit command.
    func removeSocket() {
        guard let boundSocket else { return }
        self.boundSocket = nil
        var current = stat()
        if lstat(path, &current) == 0, current.st_dev == boundSocket.st_dev,
           current.st_ino == boundSocket.st_ino, current.st_mode & S_IFMT == S_IFSOCK {
            unlink(path)
        }
    }
    deinit {
        for observer in menuObservers { NotificationCenter.default.removeObserver(observer) }
        ClipboardCopy.endDevCapture()
        src?.cancel(); if fd >= 0 { close(fd) }; removeSocket()
    }

    private func accept() {
        var c: Int32
        repeat {
            c = Darwin.accept(fd, nil, nil)
            if c >= 0 {
                guard fcntl(c, F_SETFD, FD_CLOEXEC) == 0 else {
                    close(c)
                    continue
                }
                let cfd = c   // 捕获值，不能引用循环变量（结束后为 -1）
                _ = fcntl(cfd, F_SETFL, fcntl(cfd, F_GETFL) | O_NONBLOCK)
                let s = DispatchSource.makeReadSource(fileDescriptor: cfd,
                                                      queue: ioQueue)
                var buf = ""
                s.setEventHandler { [weak self] in
                    var chunk = [UInt8](repeating: 0, count: 8192)
                    let n = read(cfd, &chunk, chunk.count)
                    if n <= 0 { s.cancel(); close(cfd); return }
                    buf += String(decoding: chunk[0..<n], as: UTF8.self)
                    let respond: (String) -> Void = { cmdline in
                        let resp = (self?.handle(cmdline) ?? "ERR") + "\n"
                        resp.withCString { ptr in
                            var off = 0, n = strlen(ptr)
                            while off < n {
                                let w = Darwin.write(cfd, ptr + off,
                                                     n - off)
                                if w > 0 { off += w; continue }
                                // cfd 非阻塞：EAGAIN 时等可写
                                if w < 0 && errno == EAGAIN {
                                    var p = pollfd(fd: cfd,
                                                   events: Int16(POLLOUT),
                                                   revents: 0)
                                    _ = poll(&p, 1, 5000)
                                    continue
                                }
                                break
                            }
                        }
                    }
                    while let eol = buf.firstIndex(of: "\n") {
                        let line = String(buf[..<eol])
                        buf.removeSubrange(...eol)
                        // NSApp.terminate 的 _shouldTerminate 嵌套事件循环会
                        // 饿死主 runloop 的所有 mode；此期间唯一线程安全的驱动
                        // 方式是 postEvent（文档允许任意线程调用）。
                        let first = line.split(separator: " ").first
                            .map(String.init) ?? ""
                        if self?.offMainSafe.contains(first) == true {
                            respond(line)
                        } else {
                            self?.runOnMain { respond(line) }
                        }
                    }
                }
                s.setCancelHandler { }
                s.resume()
                // 防止过早释放
                objc_setAssociatedObject(self, Unmanaged.passUnretained(
                    s as AnyObject).toOpaque(), s, .OBJC_ASSOCIATION_RETAIN)
            }
        } while c >= 0
    }

    private func handle(_ line: String) -> String {
        let parts = line.split(separator: " ", maxSplits: 1)
        let cmd = String(parts.first ?? "")
        let arg = parts.count > 1 ? String(parts[1]) : ""
        // type/ime-* 负载为 base64，wire 单行协议零转义歧义
        switch cmd {
        case "ping": return "OK pong"
        case "postkey": return cmdPostKey(arg)
        case "quit-reply":
            // _shouldTerminate 嵌套循环期间主 runloop 全 mode 饿死，
            // reply() 仅是置旗+唤醒，可安全在 IO 线程调用。
            DialogRegistry.shared.pendingTerminate = false
            NSApp.reply(toApplicationShouldTerminate:
                            arg == "1" || arg == "true" || arg == "quit")
            return "OK"
        case "snapshot": return cmdSnapshot(arg)
        case "snapshot-ui": return cmdSnapshotUI(arg)
        case "snapshot-screen": return cmdSnapshotScreen(arg)
        case "snapshot-screen-notification": return cmdSnapshotScreen(arg, notifications: true)
        case "snapshot-screen-state": return screenShotState
        case "ui-info": return cmdUIInfo(arg)
        case "appearance-state":
            let items = (win?.tabs ?? []).flatMap { tab in
                tab.allTerms.enumerated().map { index, terminal -> [String: Any] in
                    var info = terminal.appearanceInfo
                    info["tab"] = tab.id.uuidString; info["index"] = index
                    return info
                }
            }
            let data = (try? JSONSerialization.data(withJSONObject: items)) ?? Data()
            return String(data: data, encoding: .utf8) ?? "[]"
        case "ui-reveal":
            guard let view = captureViews(arg).first, let scroll = view.enclosingScrollView,
                  let document = scroll.documentView else { return "ERR expected view inside a scroll view" }
            document.layoutSubtreeIfNeeded()
            let rect = document.convert(view.bounds, from: view)
            var point = scroll.contentView.bounds.origin
            let limit = max(0, document.bounds.height-scroll.contentView.bounds.height)
            point.y = min(limit, max(0, document.isFlipped ? rect.minY-16 : rect.maxY-scroll.contentView.bounds.height+16))
            scroll.contentView.scroll(to: point); scroll.reflectScrolledClipView(scroll.contentView)
            return "OK"
        case "ui-scroll":
            let parts = arg.components(separatedBy: " --edge ")
            guard parts.count == 2, ["top", "bottom", "left", "right"].contains(parts[1]),
                  let scroll = captureViews(parts[0]).first as? NSScrollView,
                  let document = scroll.documentView else { return "ERR expected scroll view and edge" }
            var point = scroll.contentView.bounds.origin
            if parts[1] == "left" || parts[1] == "right" {
                point.x = parts[1] == "right" ? max(0, document.bounds.width-scroll.contentView.bounds.width) : 0
            } else {
                let bottom = parts[1] == "bottom"
                point.y = bottom == document.isFlipped ? max(0, document.bounds.height-scroll.contentView.bounds.height) : 0
            }
            scroll.contentView.scroll(to: point)
            scroll.reflectScrolledClipView(scroll.contentView)
            return "OK"
        case "ui-layout":
            guard let window = win, let root = window.contentView else { return "ERR no window" }
            root.layoutSubtreeIfNeeded()
            let workspace = (window.tabs[window.selTab] as? WsTab)?.ws
            let columns = captureViews("class=VPanelColumns").compactMap { $0 as? VPanelColumns }
            let info: [String: Any] = [
                "viewportWidth": root.bounds.width, "viewportHeight": root.bounds.height,
                "windowFrame": NSStringFromRect(window.frame),
                "backgroundDraggable": window.isMovableByWindowBackground,
                "sidebarVisible": window.selTab == 0 && window.vaultTab.sidebarVisible,
                "sidebarWidth": window.vaultTab.sidebar.bounds.width,
                "sidebarCompact": window.vaultTab.sidebar.compact,
                "focusedPane": workspace?.leavesList.firstIndex(where: { $0 === workspace?.focusedLeaf }) ?? -1,
                "assistRequested": workspace?.assistOn ?? false,
                "assistVisible": workspace?.assistVisible ?? false,
                "columns": columns.map { column -> [String: Any] in
                    ["width": column.bounds.width, "stacked": column.orientation == .vertical,
                     "gap": column.spacing,
                     "panels": column.arrangedSubviews.map { NSStringFromRect($0.frame) }]
                }]
            let data = (try? JSONSerialization.data(withJSONObject: info)) ?? Data()
            return String(data: data, encoding: .utf8) ?? "{}"
        case "ui-ax": return cmdUIAX(arg)
        case "ui-ax-press":
            guard let view = captureViews(arg).first, view.accessibilityPerformPress() else { return "ERR no accessible press action" }
            return "OK"
        case "toast-state":
            let cards = captureViews("class=SftpToast").compactMap { ($0 as? SftpToast)?.devState }
            let data = (try? JSONSerialization.data(withJSONObject: cards)) ?? Data()
            return String(data: data, encoding: .utf8) ?? "[]"
        case "ui-focus-info":
            let key = NSApp.keyWindow.flatMap { $0.isVisible ? $0 : nil }
            let window = key ?? win.map { DialogRegistry.sheetParent(for: $0) }
            let responder = window?.firstResponder
            let editor = responder as? NSTextView
            let control: NSView?
            if editor?.isFieldEditor == true {
                control = captureViews("class=NSTextField").first { $0.window === window && ($0 as? NSControl)?.currentEditor() === responder }
                    ?? captureViews("class=NSSecureTextField").first { $0.window === window && ($0 as? NSControl)?.currentEditor() === responder }
                    ?? editor?.delegate as? NSView
            } else { control = responder as? NSView }
            var item: [String: Any] = [
                "class": responder.map { String(describing: type(of: $0)) } ?? "",
                "id": control?.accessibilityIdentifier() ?? "",
                "window": window?.windowNumber ?? 0,
                "appActive": NSApp.isActive, "keyWindow": window?.isKeyWindow ?? false]
            if let editor { item["selection"] = NSStringFromRange(editor.selectedRange()) }
            let data = (try? JSONSerialization.data(withJSONObject: item)) ?? Data()
            return String(data: data, encoding: .utf8) ?? "{}"
        case "ui-windows":
            let items: [[String: Any]] = NSApp.windows.map { window in
                ["class": String(describing: type(of: window)), "visible": window.isVisible,
                 "modal": window === NSApp.modalWindow, "sheet": window.isSheet, "key": window.isKeyWindow,
                 "number": window.windowNumber, "frame": NSStringFromRect(window.frame)]
            }
            let data = (try? JSONSerialization.data(withJSONObject: items)) ?? Data()
            return String(data: data, encoding: .utf8) ?? "[]"
        case "ui-click": return cmdUIClick(arg)
        case "ui-pointer-click": return cmdUIPointerClick(arg)
        case "ui-pointer-phase":
            let parts=arg.split(separator:" ").map(String.init)
            guard parts.count >= 4,let number=Int(parts[1]),let x=Double(parts[2]),let y=Double(parts[3]),
                  let window=NSApp.windows.first(where: { $0.windowNumber == number && $0.isVisible }) else { return "ERR expected phase window x y [clicks]" }
            let types:[String:NSEvent.EventType] = ["down":.leftMouseDown,"drag":.leftMouseDragged,"up":.leftMouseUp,
                                                    "right-down":.rightMouseDown,"right-up":.rightMouseUp]
            guard let type=types[parts[0]],let event=NSEvent.mouseEvent(with:type,location:NSPoint(x:x,y:y),modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:number,context:nil,eventNumber:0,
                clickCount:parts.count > 4 ? Int(parts[4]) ?? 1 : 1,
                pressure:(type == .leftMouseUp || type == .rightMouseUp) ? 0 : 1) else { return "ERR phase" }
            NSApp.postEvent(event,atStart:false);return "OK"
        case "ui-hover": return cmdUIHover(arg)
        case "ui-focus":
            guard let view = captureViews(arg).first, let window = view.window
            else { return "ERR no visible view" }
            window.makeKey()
            let focused=window.makeFirstResponder(view)
            // Flush the same native window update used after ordinary events.
            // Successive popups have no text-editing notification to invalidate
            // the previous field's focus layer.
            window.update()
            return focused ? "OK" : "ERR cannot focus"
        case "ui-select":
            let parts = arg.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, let index = Int(parts[1]),
                  let popup = captureViews("id=" + parts[0]).first as? NSPopUpButton,
                  popup.isEnabled, popup.itemArray.indices.contains(index)
            else { return "ERR no enabled popup or item" }
            popup.selectItem(at: index)
            popup.sendAction(popup.action, to: popup.target)
            return "OK"
        case "ui-panel-cancel":
            guard let panel = NSApp.windows.compactMap({ $0 as? NSSavePanel })
                .first(where: { $0.isVisible }) else { return "ERR no visible file panel" }
            panel.cancel(nil)
            return "OK"
        case "ui-panel-directory":
            let panels = [NSApp.modalWindow, win?.attachedSheet].compactMap { $0 }
                + NSApp.windows
            guard let panel = panels.compactMap({ $0 as? NSSavePanel }).first(where: { $0.isVisible }),
                  FileManager.default.fileExists(atPath: arg) else { return "ERR no visible file panel or directory" }
            panel.directoryURL = URL(fileURLWithPath: arg, isDirectory: true)
            return "OK"
        case "ui-panel-path":
            guard let panel = NSApp.windows.compactMap({ $0 as? NSSavePanel }).first(where: { $0.isVisible })
            else { return "ERR no visible file panel" }
            return "OK " + (panel.directoryURL?.resolvingSymlinksInPath().path ?? "")
        case "ui-menu": return cmdUIMenu(arg)
        case "ui-menu-info":
            func items(_ menu: NSMenu) -> [[String: Any]] {
                menu.items.map { item in
                    var row: [String: Any] = ["title": item.title, "enabled": item.isEnabled,
                        "id": item.identifier?.rawValue ?? "", "highlighted": menu.highlightedItem === item]
                    if let submenu = item.submenu { row["children"] = items(submenu) }
                    return row
                }
            }
            let data = (try? JSONSerialization.data(withJSONObject: trackedMenu.map { items($0) } ?? [])) ?? Data()
            return String(data: data, encoding: .utf8) ?? "[]"
        case "type":    return cmdType(arg)
        case "key":     return cmdKey(arg)
        case "ime-mark":   return cmdIme(arg, commit: false)
        case "ime-commit": return cmdIme(arg, commit: true)
        case "resize":  return cmdResize(arg)
        case "newtab":  win?.newLocalTab(); return "OK"
        case "recovery-visible":
            guard let app = NSApp.delegate as? App else { return "ERR no app" }
            let visible = app.mainWindows.filter { window in
                window.isVisible && NSScreen.screens.contains { $0.visibleFrame.contains(window.frame) }
            }
            return String(visible.count)
        case "recovery-fullscreen":
            var args = arg.split(separator: " ")
            let toggle = args.first == "toggle"
            if toggle { args.removeFirst() }
            var target = win
            if let raw = args.first {
                guard args.count == 1, let id = UUID(uuidString: String(raw)) else { return "ERR window ID" }
                target = (NSApp.delegate as? App)?.mainWindows.first { $0.sessionLayoutID == id }
            }
            guard let target else { return "ERR no window" }
            if toggle { target.toggleFullScreen(nil); return "OK" }
            if target.enteredFullScreen { return "FULL" }
            return target.frameBeforeFullScreen == nil ? "NORMAL" : "ENTERING"
        case "newtab-secondary":
            guard let active=NSApp.keyWindow as? MainWindow, active !== win else { return "WAIT" }
            active.newLocalTab()
            return "OK"
        case "new-tab-page": win?.newTabPage(); return "OK"
        case "motion-reduce":
            guard ["on","off"].contains(arg) else { return "ERR expected on/off" }
            ViewEntrance.devReduceMotion = arg == "on"
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
            win?.strip.needsLayout = true
            return "OK"
        case "closetab":
            win?.closeTab(win?.selTab ?? 0); return "OK"
        case "select-sidebar":
            if let i = Int(arg) { win?.showSection(i) }
            return "OK"
        case "action": return cmdAction(arg)
        case "select": return cmdSelect(arg)
        case "stall-reset":
            win?.maxRunloopStall = 0; return "OK"
        case "set":    return cmdSet(arg)
        case "backup-export": return cmdBackupExport(arg)
        case "backup-import": return cmdBackupImport(arg)
        case "backup-export-prompt", "backup-import-prompt":
            guard arg.hasPrefix("/"), let panel = page(AppearancePanel.self) else { return "ERR backup path or page" }
            let url = URL(fileURLWithPath: arg)
            if cmd == "backup-export-prompt" { panel.beginBackupExport(to: url) }
            else { panel.beginBackupImport(from: url) }
            return "OK"
        case "setbool":
            // setbool <key> <0|1> —— bool 型设置（settingsBool 读的
            // 是 cJSON bool，"1" 字符串读不出）。
            let kv = arg.split(separator: " ", maxSplits: 1)
            guard kv.count == 2 else { return "ERR setbool-args" }
            Vault.shared.setSettingsBool(String(kv[0]),
                                         kv[1] != "0")
            win?.applySettings()
            return "OK"
        case "state":  return cmdState()
        case "tab-strip": return win?.strip.devState ?? "{}"
        case "gridinfo": return cmdGridInfo()
        case "terminal-style":
            guard let term = selTab?.term else { return "ERR no-terminal" }
            let data = (try? JSONSerialization.data(withJSONObject: term.visualInfo)) ?? Data()
            return String(data:data,encoding:.utf8) ?? "{}"
        case "hier":    return cmdHier(arg)
        case "dialogs": return DialogRegistry.shared.json
        case "dialog-fill":
            // Empty base64 represents clearing a field, not a missing payload.
            let kv = arg.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            guard kv.count == 2, !kv[0].isEmpty,
                  let d = Data(base64Encoded: String(kv[1])),
                  let txt = String(data: d, encoding: .utf8) else {
                return "ERR usage: dialog-fill <field> <base64>" }
            return (DialogRegistry.shared.fill(field: String(kv[0]),
                                               text: txt)
                    || fillInAllWindows(field: String(kv[0]),
                                        text: txt))
                ? "OK" : "ERR no field"
        case "dialog-press":
            return DialogRegistry.shared.press(arg) ? "OK" : "ERR no button"
        case "click":    return cmdClick(arg)
        case "dismiss-modal": return cmdDismissModal()
        case "hosts":    return cmdHosts()
        case "import-sshcfg": return cmdImportCfg(arg)
        case "connect":  return cmdConnect(arg)
        case "search":   return cmdSearch(arg)
        case "host-set": return cmdHostSet(arg)
        case "kc-gen":   return cmdKcGen(arg)
        case "kc-import": return cmdKcImport(arg)
        case "kc-import-prompt":
            guard !arg.isEmpty, let p = page(KeychainPage.self)
            else { return "ERR no keychain page or path" }
            p.importKey(path: arg)
            return "OK"
        case "kc-list":  return cmdKcList()
        case "kc-del":   return cmdKcDel(arg)
        case "kc-sel":   return cmdKcSel(arg)
        case "host-sel": return cmdHostSel(arg)
        case "host-group": return cmdHostGroup(arg)
        case "host-del": return cmdHostDel(arg)
        case "scroll-test": return cmdScrollTest()
        case "scroll-frames": return cmdScrollFrames(stationary: arg == "stationary")
        case "scroll-result": return scrollState
        // ---- M2a dev hooks（split/broadcast/focus 走 action 菜单 id） ----
        case "pal-open":
            if let win { Palette.open(in: win) }; return "OK"
        case "pal-type":
            Palette.devType(arg); return "OK"
        case "pal-items":
            return Palette.devItems.enumerated().map {
                "\($0)|\($1.kind)|\($1.title)|\($1.id)"
            }.joined(separator: "\n")
        case "pal-enter":
            Palette.devExec(Int(arg) ?? Palette.devSel); return "OK"
        case "pal-close":
            Palette.closeCurrent(); return "OK"
        case "pal-state":
            return "open=\(Palette.isOpen) sel=\(Palette.devSel) " +
                   "n=\(Palette.devItems.count)"
        case "find-open":
            win?.wsFind(); return "OK"
        case "find-type":
            selTab?.devFindSet(arg); return "OK"
        case "find-next":
            selTab?.devFindStep(1); return "OK"
        case "find-prev":
            selTab?.devFindStep(-1); return "OK"
        case "find-close":
            selTab?.closeFind(); return "OK"
        case "find-count":
            return selTab?.findCountText ?? "ERR no-tab"
        case "ws-state":
            return selWs?.devState ?? "ERR no-workspace"
        case "ws-focus-pane":
            return cmdWsFocusPane(arg)
        case "notifs":
            return NotifyCenter.shared.json
        case "sysnotifs":
            // M8 系统通知接缝的实际调用（focus-DND/quiet 验证用）
            if let r = NotifyCenter.shared.system
                as? RecordingSystemNotifier {
                return "OK " + r.calls.joined(separator: " ;; ")
            }
            if let u = NotifyCenter.shared.system
                as? UNSystemNotifier {
                return "OK " + u.calls.joined(separator: " ;; ")
            }
            return "ERR"
        case "notif-auth":
            if let u = NotifyCenter.shared.system as? UNSystemNotifier {
                return "OK \(u.devAuthStatus)"
            }
            return "ERR"
        case "notif-delivered":
            guard let u = NotifyCenter.shared.system
                as? UNSystemNotifier else { return "ERR" }
            var out = "ERR"
            let sem = DispatchSemaphore(value: 0)
            u.devDelivered { s in out = "OK " + s; sem.signal() }
            _ = sem.wait(timeout: .now() + 10)
            return out
        case "notif-click":
            // 用真实投递的 userInfo 走点击路由（无参数→最近一次）。
            guard let u = NotifyCenter.shared.system
                as? UNSystemNotifier else { return "ERR" }
            var info = u.lastUserInfo ?? [:]
            if let index = Int(arg), let w = win, w.tabs.indices.contains(index) {
                info["target"] = w.tabs[index].id.uuidString
            }
            u.devSimulateClick(info)
            return "OK"
        case "notif-post":
            // 直接打系统通知接缝（M8 投递/授权验证用）：
            // notif-post <tab|-1> <title>|<body>[|high]
            guard let u = NotifyCenter.shared.system
                as? UNSystemNotifier else { return "ERR" }
            let parts = arg.split(separator: " ", maxSplits: 1)
            let ti = Int(parts.first.map(String.init) ?? "-1") ?? -1
            let fs = (parts.count > 1 ? String(parts[1]) : "")
                .split(separator: "|").map(String.init)
            guard fs.count >= 2 else { return "ERR notif-post-args" }
            let target = win.flatMap { $0.tabs.indices.contains(ti) ? $0.tabs[ti].id : nil }
            let id = NotifyCenter.shared.post(kind: "info", title: fs[0], body: fs[1], targetID: target)
            u.post(title: fs[0], body: fs[1], notificationID: id,
                   targetID: target,
                   priorityHigh: fs.count > 2 && fs[2] == "high")
            return "OK"
        case "notif-jump":
            // Same stable notification identity as the normal row click.
            guard let i = Int(arg), i >= 0,
                  i < NotifyCenter.shared.items.count else { return "ERR" }
            let item = NotifyCenter.shared.items[i]
            NotifyCenter.shared.markRead(item.id)
            if let target = item.targetID { win?.selectNotificationTarget(target) }
            return "OK"
        case "tray-menu":
            return "OK " + MenuBar.shared.devMenuItems
                .joined(separator: " ;; ")
        case "tray-count":
            return "OK \(MenuBar.onlineCount(win))"
        case "tray-action":
            guard let i = Int(arg),
                  MenuBar.shared.devPerformItem(i) else { return "ERR" }
            return "OK"
        case "close-win":
            // 模拟点窗口 ×（走 windowShouldClose → close_to_tray 分支）
            win?.performClose(nil)
            return "OK"
        case "login-status":
            return "OK \((NSApp.delegate as? App)?.devLoginStatus ?? "-")"
        case "login-apply":
            let e = (NSApp.delegate as? App)?.applyLoginItem()
            return "OK \(e ?? "nil")"
        case "sleep-sim":
            // 模拟系统 willSleep/didWake（同 NSWorkspace 通知路径）。
            if arg == "wake" { SleepPolicy.shared.devWake() }
            else { SleepPolicy.shared.devSleep() }
            return "OK"
        case "assert-state":
            let held = SleepPolicy.shared.devAssertionHeld
            return "OK \(held ? "held" : "none")"
        case "watch-badge":
            if let w = selTab as? WsTab,
               let g = w.badgeGlyph { return "badge=\(g.0)" }
            return "badge=\(selTab?.watchBadge ?? "none")"
        case "watch-state":
            guard let leaf = devActiveLeaf() ?? selTab else { return "ERR no terminal" }
            let state: [String: Any] = ["enabled": leaf.watchOn, "signals": leaf.watchSignals,
                "badge": leaf.watchBadge ?? "", "badgeRevision": leaf.watchBadgeRevision,
                "ssh": leaf.isSSHLeaf, "defaultSSH": WatchCtl.defaultOn(isSSH: true),
                "defaultLocal": WatchCtl.defaultOn(isSSH: false), "policy": WatchCtl.defaultPolicyDescription,
                "globalRules": WatchSettings.strv("watch_rules")]
            return (try? JSONSerialization.data(withJSONObject: state)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        case "watch-test": return cmdWatchTest(arg)
        case "watch-install":
            // 本地 OSC133 集成安装；$HOME 由进程环境决定（测试可换临时 HOME）
            let (ok, err) = WatchInstaller.installLocal(arg)
            return ok ? "OK \(WatchInstaller.rcPath(arg))"
                      : "ERR \(err ?? "?")"
        case "snippet-new": return cmdSnippetNew(arg)
        case "mode":   return cmdMode(arg)
        case "activate":
            // 置为 key window（focus-DND 等 isKeyWindow 语义测试用）
            NSApp.activate(ignoringOtherApps: true)
            let target = win.map { DialogRegistry.sheetParent(for: $0) }
            target?.makeKeyAndOrderFront(nil)
            return "OK key=\(target?.isKeyWindow == true) active=\(NSApp.isActive) sel=\(win?.selTab ?? -1)"
        case "force-focus":
            // SSH 驱动不出真实 key window —— 强制 route 的 focused 判定
            switch arg {
            case "on":  WatchRoute.devForceFocused = true
            case "off": WatchRoute.devForceFocused = false
            default:    WatchRoute.devForceFocused = nil
            }
            return "OK focus=\(WatchRoute.devForceFocused.map { $0 ? "on" : "off" } ?? "auto")"
        // ---- M2b: Snippets/History/Known/Logs 页面 + 助手栏 ----
        case "snip-mode":
            guard let p = win?.vaultTab.snippetsRef
            else { return "ERR no-page" }
            p.devMode(arg); return "OK"
        case "snip-state":
            return win?.vaultTab.snippetsRef?.devState ?? "ERR no-page"
        case "snip-send":
            guard let w = win else { return "ERR" }
            w.sendSnippet(id: arg); return "OK"
        case "snip-editor":
            win?.vaultTab.snippetsRef?.devOpenEditor()
            return "OK"
        case "snip-imp":
            win?.vaultTab.snippetsRef?.importJSON(path: arg)
            return "OK"
        case "assist":
            guard let w = selWs else { return "ERR no-ws" }
            w.setAssist(arg == "on"); return "OK \(arg)"
        case "assist-state":
            guard let w = selWs
            else { return "ERR no-ws" }
            return w.assistOn ? "on" : "off"
        case "known-import": return cmdKnownImport(arg)
        case "known-export":
            guard let p = win?.vaultTab.knownRef
            else { return "ERR no-page" }
            p.exportFile(path: arg); return "OK"
        case "known-state":
            return win?.vaultTab.knownRef?.devState ?? "ERR no-page"
        case "known-del":
            guard let v = Vault.shared.vault else { return "ERR" }
            _ = arg.withCString { hb_vault_delete(v, $0) }
            win?.vaultTab.knownRef?.reload()
            return "OK"
        case "logs-state":
            return win?.vaultTab.logsRef?.devState ?? "ERR no-page"
        case "logs-export":
            let kv = arg.split(separator: " ", maxSplits: 1)
            guard kv.count == 2, let p = win?.vaultTab.logsRef
            else { return "ERR usage" }
            p.export(json: kv[0] == "json", path: String(kv[1]))
            return "OK"
        case "export-file":
            let kv = arg.split(separator: " ", maxSplits: 1).map(String.init)
            let kinds: [String: VaultExport.Kind] = ["hosts": .hosts, "snippets": .snippets,
                "forwards": .forwards, "public": .publicKeys, "known": .knownHosts,
                "csv": .logsCSV, "logs": .logsJSON]
            guard kv.count == 2, let kind = kinds[kv[0]], let root = win?.contentView else { return "ERR usage" }
            VaultFileActions.export(kind, from: root, path: kv[1])
            return "OK"
        case "import-file":
            let kv = arg.split(separator: " ", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { return "ERR usage" }
            switch kv[0] {
            case "hosts":
                guard let p = page(HostsPage.self) else { return "ERR no-page" }
                p.importJSON(path: kv[1])
            case "ssh":
                guard let p = page(HostsPage.self) else { return "ERR no-page" }
                p.importSSHConfig(path: kv[1])
            case "snippets":
                guard let p = page(SnippetsPage.self) else { return "ERR no-page" }
                p.importJSON(path: kv[1])
            case "known":
                guard let p = page(KnownPage.self) else { return "ERR no-page" }
                p.importFile(path: kv[1])
            default: return "ERR usage"
            }
            return "OK"
        case "hist-count":
            guard let v = Vault.shared.vault else { return "ERR" }
            let cb: hb_history_cb = { _, ud in
                ud!.assumingMemoryBound(to: Int.self).pointee += 1
                return true }
            var c = 0
            _ = hb_vault_history_foreach(v, nil, nil, cb, &c)
            return "OK \(c)"
        case "hist-clear":
            guard let v = Vault.shared.vault else { return "ERR" }
            _ = hb_vault_history_clear(v); return "OK"
        // ---- M3: SFTP ----
        case "tab-sel":                          // <i>：切换 tab
            guard let i = Int(arg), let w = win,
                  i >= 0 && i < w.tabs.count else { return "ERR" }
            w.select(i); return "OK \(i)"
        case "tab-reorder":
            let values = arg.split(separator: " ").compactMap { Int($0) }
            guard values.count == 2, let w = win,
                  values.allSatisfy({ w.tabs.indices.contains($0) && w.tabs[$0].closable })
            else { return "ERR tab-reorder indices" }
            w.strip.onReorder?(values[0], values[1])
            return "OK"
        case "tab-close":
            guard let index = Int(arg), let w = win, w.tabs.indices.contains(index)
            else { return "ERR tab-close index" }
            w.closeTab(index)
            return "OK"
        case "sftp":     return win?.sftpTab.devState ?? "ERR"
        case "sftp-entries":
            guard let index = Int(arg), let pane = sftpPane(index) else { return "ERR pane" }
            let rows = pane.shown.enumerated().map { index, entry -> [String: Any] in
                ["index": index, "name": entry.name, "path": entry.path, "directory": entry.isDir,
                 "link": entry.isLink, "selected": pane.table.selectedRowIndexes.contains(index)]
            }
            return (try? JSONSerialization.data(withJSONObject: rows)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        case "sftp-pick":                        // <i> local|<host_id>
            let kv = arg.split(separator: " ", maxSplits: 1)
            guard kv.count == 2, let i = Int(kv[0]),
                  let p = sftpPane(i) else { return "ERR usage" }
            p.pick(kv[1] == "local" ? nil : String(kv[1]))
            return "OK"
        case "sftp-cd":                          // <i> <path>
            let kv = arg.split(separator: " ", maxSplits: 1)
            guard kv.count == 2, let i = Int(kv[0]),
                  let p = sftpPane(i) else { return "ERR usage" }
            p.browseTo(String(kv[1]), nav: true); return "OK"
        case "sftp-nav":                         // <i> up|back|fwd
            let kv = arg.split(separator: " ")
            guard kv.count == 2, let i = Int(kv[0]),
                  let p = sftpPane(i) else { return "ERR usage" }
            p.devNav(String(kv[1])); return "OK"
        case "sftp-filter":                      // <i> <text>
            let kv = arg.split(separator: " ", maxSplits: 1)
            guard let i = Int(kv[0]), let p = sftpPane(i)
            else { return "ERR usage" }
            p.devFilter(kv.count > 1 ? String(kv[1]) : ""); return "OK"
        case "sftp-hidden":                      // <i> on|off
            let kv = arg.split(separator: " ")
            guard kv.count == 2, let i = Int(kv[0]),
                  let p = sftpPane(i) else { return "ERR usage" }
            p.devHidden(kv[1] == "on"); return "OK"
        case "sftp-sel":                         // <i> <idx,idx,...>
            let kv = arg.split(separator: " ")
            guard kv.count == 2, let i = Int(kv[0]),
                  let p = sftpPane(i) else { return "ERR usage" }
            p.devSelect(kv[1].split(separator: ",")
                                   .compactMap { Int($0) })
            return "OK sel=\(p.selItems().count)"
        case "sftp-dbl":                         // <i> <idx>
            let kv = arg.split(separator: " ")
            guard kv.count == 2, let i = Int(kv[0]),
                  let r = Int(kv[1]), let p = sftpPane(i)
            else { return "ERR usage" }
            p.devActivate(r); return "OK"
        case "sftp-op":                          // <i> <mkdir|rename|delete|chmod|copy|open|refresh|selectall>
            let kv = arg.split(separator: " ")
            guard kv.count == 2, let i = Int(kv[0]),
                  let p = sftpPane(i) else { return "ERR usage" }
            switch kv[1] {
            case "mkdir": p.actMkdir()
            case "rename": p.actRename()
            case "delete": p.actDelete()
            case "chmod": p.actChmod()
            case "copy": p.actCopy()
            case "open": p.actOpen()
            case "refresh": p.actRefresh()
            case "selectall": p.actSelectAll()
            default: return "ERR op"
            }
            return "OK"
        case "sftp-cancel":                      // <i>：取消连接
            guard let i = Int(arg), let p = sftpPane(i)
            else { return "ERR usage" }
            p.devCancel(); return "OK"
        case "sftp-xfer":                        // <id>：cancel/retry（按行态）
            guard let id = Int(arg), let v = win?.sftpTab.sftp
            else { return "ERR usage" }
            v.devXfer(id); return "OK"
        case "sftp-clear":
            win?.sftpTab.sftp.devClearDone(); return "OK"
        /* ---- FR-06 端口转发 dev 钩子 ---- */
        case "fwd":
            return win?.vaultTab.forwardRef?.devState ?? "ERR no-page"
        case "fwd-mgr":                          // 运行态（不依赖页面）
            var s = ""
            for (id, st) in ForwardMgr.shared.devRuns {
                s += "\(id) \(st)\n"
            }
            return s.isEmpty ? "(none)" : s
        case "fwd-sw":                           // <id|idx> on|off
            let kv = arg.split(separator: " ")
            guard kv.count == 2 else { return "ERR usage" }
            guard let id = fwdRuleId(String(kv[0]))
            else { return "ERR no-rule" }
            win?.vaultTab.forwardRef?.devSwitch(id, kv[1] == "on")
            return "OK"
        case "fwd-add":                          // kind baddr bport daddr dport via [start] [auto]
            return cmdFwdAdd(arg)
        case "fwd-del":                          // <id|idx>
            guard let id = fwdRuleId(arg)
            else { return "ERR no-rule" }
            Vault.shared.delete(id); return "OK"
        case "fwd-form":                         // [id|idx]：打开新建/编辑 sheet
            let id = arg.isEmpty ? nil : fwdRuleId(arg)
            if !arg.isEmpty && id == nil { return "ERR no-rule" }
            win?.vaultTab.forwardRef?.devOpenForm(id)
            return "OK"
        /* ---- M6 账号同步 dev 钩子（对齐 linux app.sync-auth/
         *      sync-state/resolve/dev-words/objcount） ---- */
        case "sync-state":
            return (win?.vaultTab.accountRef?.devState
                    ?? "ERR no-page")
        case "sync-auth":                        // op|srv|em|pw|totp|words|newpw|extra
            return cmdSyncAuth(arg)
        case "sync-auth-result":                 // 最近一次异步结果
            return lastSyncAuthResult
        case "sync-kick":
            SyncService.shared.syncNow(); return "OK"
        case "sync-scope":                       // <scope> on|off
            let kv = arg.split(separator: " ")
            guard kv.count == 2 else { return "ERR usage" }
            SyncService.shared.setScope(String(kv[0]),
                                        kv[1] == "on")
            return "OK"
        case "resolve":                          // <id> other|keep
            let kv = arg.split(separator: " ")
            guard kv.count == 2,
                  let s = SyncService.shared.sync
            else { return "ERR usage" }
            if kv[1] == "other" {
                kv[0].withCString {
                    _ = hb_sync_conflict_take_other(s, $0) }
                SyncService.shared.syncNow()
            } else {
                kv[0].withCString {
                    _ = hb_sync_conflict_keep_local(s, $0) }
            }
            return "RESOLVE-RESULT id=\(kv[0]) mode=\(kv[1])"
        case "dev-copy-fixture":
            guard ProcessInfo.processInfo.environment["HARBOR_CAPTURE_PANEL_DIR"] != nil
            else { return "ERR capture-instance-required" }
            switch arg {
            case "begin":
                ClipboardCopy.beginDevCapture()
                return "OK isolated copy fixture"
            case "read":
                guard let board = ClipboardCopy.devCapturePasteboard
                else { return "ERR no-copy-fixture" }
                return "OK " + Data((board.string(forType: .string) ?? "").utf8).base64EncodedString()
            case "end":
                ClipboardCopy.endDevCapture()
                return "OK"
            default: return "ERR expected begin|read|end"
            }
        case "dev-words-random":
            guard let account = win?.vaultTab.accountRef else { return "ERR account page required" }
            var entropy = (0..<32).map { _ in UInt8.random(in: .min ... .max) }
            defer { entropy.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
            var output = [CChar](repeating: 0, count: 512)
            defer { output.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
            guard hb_bip39_encode(&entropy, &output, output.count) == 0 else { return "ERR recovery fixture" }
            recoveryClipboard?.releaseGlobally()
            let pasteboard = NSPasteboard(name: .init("HarborRecoveryFixture-"+UUID().uuidString))
            recoveryClipboard = pasteboard
            let words = String(cString: output)
            recoveryExpected = words
            account.devWords(words, pasteboard: pasteboard)
            return "OK disposable recovery fixture"
        case "dev-recovery-copy-check":
            let matches = recoveryExpected != nil && recoveryClipboard?.string(forType: .string) == recoveryExpected
            recoveryClipboard?.releaseGlobally(); recoveryClipboard = nil; recoveryExpected = nil
            return matches ? "OK clipboard matched 24 disposable words" : "ERR clipboard mismatch"
        case "dev-words":                        // <24 words> → 恢复码网格
            win?.vaultTab.accountRef?.devWords(arg)
            return "OK"
        /* ---- M7 共享 dev 钩子（对齐 linux app.share-*） ---- */
        case "share-start":                      // <0|1> view|collab
            return cmdShareStart(arg)
        case "share-start-result":
            return lastShareStart
        case "share-stop":
            return cmdShareStop()
        case "share-mode":                       // <0|1>
            return cmdShareMode(arg)
        case "share-regen":
            return cmdShareRegen()
        case "share-kick":                       // <pid>
            return cmdShareKick(arg)
        case "share-info":
            return cmdShareInfo()
        case "share-list":
            return cmdShareList()
        case "share-list-result":
            return lastShareList
        case "share-join":                       // member <sid>|guest <link> <code>
            return cmdShareJoin(arg)
        case "share-join-result":
            return lastShareJoin
        case "share-input":                      // <text> → viewer peer_input
            return cmdShareInput(arg)
        case "share-screen":                     // <path> → viewer 屏文本
            return cmdShareScreen(arg)
        case "share-state":
            return cmdShareState()
        case "share-dialog":                     // 打开 owner 对话框
            return cmdShareDialog()
        case "dev-local-share-end":             // local engine only, no Relay
            guard let win else { return "ERR no-window" }
            return ShareService.shared.devLocalEndedPeer(reason: arg) {
                win.openViewer($0, title: "Local engine fixture")
            } ? "OK local engine ended" : "ERR local engine fixture"
        case "objcount":                         // <type> → 范围内对象数
            return "OK \(Vault.shared.list(arg).count)"
        case "mkobj":                            // type|k=v|k=v…（#i=int）
            return cmdMkobj(arg)
        case "setfield":                         // id|k=v（#i=int）
            return cmdSetfield(arg)
        case "setsecret":                        // id|field|text（@file）
            return cmdSetsecret(arg)
        case "chksecret":                        // id|field → len
            let kv = arg.components(separatedBy: "|")
            guard kv.count == 2,
                  let sec = Vault.shared.secret(kv[0], kv[1])
            else { return "CHKSECRET len=0" }
            return "CHKSECRET id=\(kv[0]) field=\(kv[1]) " +
                   "len=\(sec.count)"
        case "rd":                               // 桌面页状态 JSON
            return "OK " + (selDesktop()?.devState ?? "{}")
        case "rd-type":                          // <text>：逐字符 keysym
            selDesktop()?.devType(arg); return "OK"
        case "rd-click":                         // <x> <y> [btn]：fb 坐标
            let a = arg.split(separator: " ")
            guard a.count >= 2, let x = Int(a[0]), let y = Int(a[1])
            else { return "ERR args" }
            selDesktop()?.devClick(x, y,
                a.count > 2 ? UInt32(a[2]) ?? 1 : 1)
            return "OK"
        case "rd-move":                          // <x> <y>
            let a2 = arg.split(separator: " ")
            guard a2.count == 2, let x = Int(a2[0]), let y = Int(a2[1])
            else { return "ERR args" }
            selDesktop()?.devMove(x, y); return "OK"
        case "rd-key":                           // <keysym-hex>
            guard let s = UInt32(arg, radix: 16) else { return "ERR" }
            selDesktop()?.devKey(s); return "OK"
        case "rd-clip":                          // <text>：本地→远端
            selDesktop()?.devClip(arg); return "OK"
        case "rd-fps":                           // [sec]
            return "OK " + (selDesktop()?
                .devFps(Double(arg) ?? 0) ?? "no-desktop")
        case "quit":     NSApp.terminate(nil); return "OK"
        default: return "ERR unknown"
        }
    }

    private func sftpPane(_ i: Int) -> SftpPane? {
        let v = win?.sftpTab.sftp
        return (i == 0 || i == 1) ? v?.panes[i] : nil
    }

    // Generic UI capture drivers: DEBUG only, gated by HARBOR_DEV_ACTIONS.
    // Match real visible views and invoke their normal event/action handlers.
    private func captureViews(_ selector: String) -> [NSView] {
        var matches: [NSView] = []
        var visited = Set<ObjectIdentifier>()
        // Parent and child modals share field/scroll identifiers. Allow callers
        // to target the actual owning window instead of the first parent match.
        let selection = selector.components(separatedBy: " --window ")
        guard selection.count <= 2 else { return [] }
        let windowNumber: Int?
        if selection.count == 2 {
            guard let number = Int(selection[1]), number > 0 else { return [] }
            windowNumber = number
        } else { windowNumber = nil }
        let parts = selection[0].split(separator: "=", maxSplits: 1).map(String.init)
        let kind = parts.count == 2 ? parts[0] : "id"
        let value = parts.count == 2 ? parts[1] : selection[0]
        func walk(_ view: NSView) {
            guard !view.isHiddenOrHasHiddenAncestor,
                  visited.insert(ObjectIdentifier(view)).inserted else { return }
            let id = view.accessibilityIdentifier()
            let rawLabel = (view as? NSButton)?.attributedTitle.string
                ?? (view as? NSTextField)?.stringValue ?? ""
            let label = rawLabel.replacingOccurrences(of: "\u{fffc}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if (kind == "id" && id == value)
                || (kind == "class" && String(describing: type(of: view)) == value)
                || (kind == "text" && label == value)
                || (kind == "window" && view === view.window?.contentView
                    && view.window.map { String(describing: type(of: $0)) == value } == true) { matches.append(view) }
            for child in view.subviews { walk(child) }
            if let scroll = view as? NSScrollView, let doc = scroll.documentView { walk(doc) }
        }
        var windows = NSApp.orderedWindows
        for window in NSApp.windows where !windows.contains(where: { $0 === window }) { windows.append(window) }
        if let modal = NSApp.modalWindow, !windows.contains(where: { $0 === modal }) { windows.insert(modal, at: 0) }
        if let w = win, !windows.contains(where: { $0 === w }) { windows.append(w) }
        if let sheet = win?.attachedSheet { windows.insert(sheet, at: 0) }
        for window in windows where window.isVisible && (windowNumber == nil || window.windowNumber == windowNumber) {
            if let root = window.contentView { walk(root) }
        }
        return matches
    }
    /// Read the real native AX interfaces; does not synthesize accessible text.
    private func cmdUIAX(_ selector: String) -> String {
        let result: [[String: Any]] = captureViews(selector).map { view in
            var item: [String: Any] = ["id": view.accessibilityIdentifier(),
                "class": String(describing: type(of: view)), "element": view.isAccessibilityElement(),
                "role": view.accessibilityRole()?.rawValue ?? "",
                "label": view.accessibilityLabel() ?? "", "help": view.accessibilityHelp() ?? "",
                "focused": view.isAccessibilityFocused(), "tooltip": view.toolTip ?? "",
                "backgroundAlpha": view.layer?.backgroundColor?.alpha ?? 0]
            if let canvas = view as? RdCanvasView { item["focusRingVisible"] = canvas.focusRingVisible }
            if let terminal = view as? TerminalView {
                item["value"] = terminal.accessibilityValue() as? String ?? ""
                item["length"] = terminal.accessibilityNumberOfCharacters()
                item["visibleRange"] = NSStringFromRange(terminal.accessibilityVisibleCharacterRange())
                item["valueSettable"] = terminal.isAccessibilitySelectorAllowed(#selector(terminal.setAccessibilityValue(_:)))
            }
            return item
        }
        return (try? JSONSerialization.data(withJSONObject: result))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
    private func cmdUIInfo(_ selector: String) -> String {
        func colorHex(_ value: CGColor?) -> String? {
            guard let value, let color = NSColor(cgColor: value)?.usingColorSpace(.sRGB) else { return nil }
            return String(format: "#%02x%02x%02x", Int((color.redComponent*255).rounded()),
                          Int((color.greenComponent*255).rounded()), Int((color.blueComponent*255).rounded()))
        }
        func animationInfo(_ animation:CAAnimation) -> [String:Any] {
            var result:[String:Any] = ["duration":animation.duration,"beginTime":animation.beginTime]
            if let timing = animation.timingFunction {
                var a:[Float] = [0,0],b:[Float] = [0,0]
                timing.getControlPoint(at:1,values:&a); timing.getControlPoint(at:2,values:&b)
                result["curve"] = a+b
            }
            if let basic = animation as? CABasicAnimation { result["property"] = basic.keyPath ?? "" }
            if let group = animation as? CAAnimationGroup { result["children"] = (group.animations ?? []).map(animationInfo) }
            return result
        }
        let info: [[String: Any]] = captureViews(selector).map { view in
            var item: [String: Any] = ["id": view.accessibilityIdentifier(),
             "class": String(describing: type(of: view)),
             "text": (view as? NSButton)?.attributedTitle.string
                ?? (view as? NSTextField)?.stringValue ?? "",
             "window": view.window?.windowNumber ?? 0,
             "alpha": view.alphaValue, "animations": view.layer?.animationKeys() ?? [],
             "frame": NSStringFromRect(view.convert(view.bounds, to: nil))]
            if let layer = view.layer {
                item["animationDetails"] = Dictionary(uniqueKeysWithValues:(layer.animationKeys() ?? []).compactMap { key in layer.animation(forKey:key).map { (key,animationInfo($0)) } })
                let presented = layer.presentation() ?? layer
                item["modelScale"] = layer.transform.m11; item["presentedScale"] = presented.transform.m11
                item["presentedOpacity"] = presented.opacity
                item["presentedTranslation"] = [presented.transform.m41,presented.transform.m42]
            }
            if let target = view as? TactileTarget,let feedback = TactileFeedback.forView(view) {
                item["tactileStyle"] = String(describing:target.tactileStyle)
                item["tactileHovered"] = feedback.hovered; item["tactilePressed"] = feedback.pressed
            }
            if let row = view as? ForwardTableRow {
                item["columnWidths"] = row.cells.map { $0.frame.width }
                item["actionClipped"] = row.cells.last?.layer?.masksToBounds ?? false
            }
            if let button = view as? NSButton, view.accessibilityIdentifier().hasPrefix("watch-") {
                item["state"] = button.state.rawValue
                item["enabled"] = button.isEnabled
            }
            if let editor = view as? NSTextView, view.accessibilityIdentifier().hasPrefix("watch-") {
                item["text"] = editor.string
                item["documentSize"] = NSStringFromSize(editor.frame.size)
                item["visibleRect"] = NSStringFromRect(editor.visibleRect)
            }
            if view.accessibilityIdentifier().hasPrefix("sftp-") || view is HostItem || view is TransferQueueDock {
                item["backgroundColor"] = colorHex(view.layer?.backgroundColor)
                item["cornerRadius"] = view.layer?.cornerRadius ?? 0
            }
            if let page = view as? SftpConnectionPage {
                item["lines"] = page.lines; item["logsHidden"] = page.logCard.isHidden
                item["logFrame"] = NSStringFromRect(page.logCard.frame)
                item["actionsFrame"] = NSStringFromRect(page.actions.frame)
                item["documentSize"] = NSStringFromSize(page.content.frame.size)
            }
            if let queue = view as? TransferQueueDock {
                item["headerHeight"] = queue.headerHeight; item["rowsHeight"] = queue.rowsHeight
                item["documentSize"] = NSStringFromSize(queue.scroll.documentView?.frame.size ?? .zero)
                item["clipBounds"] = NSStringFromRect(queue.scroll.contentView.bounds)
            }
            if let table = view as? SftpTable {
                item["documentBounds"] = NSStringFromRect(table.bounds)
                item["clipBounds"] = NSStringFromRect(table.enclosingScrollView?.contentView.bounds ?? .zero)
                item["permissionRect"] = NSStringFromRect(table.rect(ofColumn: 4))
                if let header = table.headerView {
                    item["permissionHeaderWindowRect"] = NSStringFromRect(header.convert(header.headerRect(ofColumn: 4), to: nil))
                    item["permissionCellWindowRect"] = NSStringFromRect(table.convert(table.rect(ofColumn: 4), to: nil))
                }
                item["columns"] = table.tableColumns.map { ["id": $0.identifier.rawValue, "width": $0.width] as [String: Any] }
                item["rowFrames"] = (0..<table.numberOfRows).map { NSStringFromRect(table.rect(ofRow: $0)) }
            }
            if let progress = view as? SSHConnectionProgress {
                item["current"] = progress.current ?? -1; item["failed"] = progress.failed
                let describe: (NSView) -> [String: Any] = { part in
                    ["frame": NSStringFromRect(part.frame), "color": colorHex(part.layer?.backgroundColor) ?? "",
                     "radius": part.layer?.cornerRadius ?? 0, "animations": part.layer?.animationKeys() ?? []]
                }
                item["nodes"] = progress.nodes.map(describe); item["bars"] = progress.bars.map(describe)
            }
            if let log = view as? SSHLogView {
                item["text"] = log.stringValue; item["fontSize"] = 12
                item["minimumLineHeight"] = 22.8; item["maximumLineHeight"] = 22.8
                item["iconFrames"] = log.iconFrames.map(NSStringFromRect)
                item["textFrame"] = NSStringFromRect(log.textView.frame)
                item["selection"] = log.textView.selectedRanges.map { NSStringFromRange($0.rangeValue) }
            }
            if let page = view as? SSHConnectionPage {
                item["documentSize"] = NSStringFromSize(page.content.frame.size)
                item["clipBounds"] = NSStringFromRect(page.contentView.bounds)
                item["logsHidden"] = page.logCard.isHidden
                item["logFrame"] = NSStringFromRect(page.logCard.frame)
                item["actionsFrame"] = NSStringFromRect(page.actions.frame)
                item["cardColor"] = colorHex(page.logCard.layer?.backgroundColor)
                item["cardRadius"] = page.logCard.layer?.cornerRadius ?? 0
                item["logAlignmentRect"] = NSStringFromRect(page.logLabel.alignmentRect(forFrame: page.logLabel.frame))
            }
            if let text = view as? NSTextView, text.accessibilityIdentifier() == "snip-body",
               let container = text.textContainer, let manager = text.layoutManager {
                manager.ensureLayout(for: container)
                item["text"] = text.string
                item["documentWidth"] = text.bounds.width
                item["containerWidth"] = container.containerSize.width
                item["textUsedBounds"] = NSStringFromRect(manager.usedRect(for: container))
            }
            if let field = view as? NSTextField, let font = field.font {
                item["alignmentWidth"] = field.alignmentRect(forFrame: field.frame).width
                item["drawingWidth"] = field.cell?.drawingRect(forBounds: field.bounds).width ?? field.bounds.width
                item["fontSize"] = font.pointSize
                if let editor = field.currentEditor() as? NSTextView {
                    item["editorFontSize"] = (editor.typingAttributes[.font] as? NSFont)?.pointSize ?? 0
                    item["editorKern"] = editor.typingAttributes[.kern] as? NSNumber ?? 0
                }
                item["fontName"] = font.fontName
                item["monospace"] = font.fontDescriptor.symbolicTraits.contains(.monoSpace)
                item["fontWeight"] = (font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any])?[.weight] ?? 0
                item["lineBreakMode"] = field.lineBreakMode.rawValue
                item["alignment"] = field.alignment.rawValue
                item["textColor"] = colorHex(field.textColor?.cgColor)
                item["preferredMaxLayoutWidth"] = field.preferredMaxLayoutWidth
                if field.attributedStringValue.length > 0,
                   let paragraph = field.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle {
                    item["minimumLineHeight"] = paragraph.minimumLineHeight
                    item["maximumLineHeight"] = paragraph.maximumLineHeight
                }
            }
            if let page=view as? HostsPage { item["previewHostIDs"]=page.previewHostIDs;item["sortMode"]=page.hostSortMode }
            if let collection=view as? NSCollectionView,let layout=collection.collectionViewLayout as? NSCollectionViewFlowLayout {
                item["itemSize"]=NSStringFromSize(layout.itemSize)
                item["clipWidth"]=collection.enclosingScrollView?.contentView.bounds.width ?? 0
                item["items"]=(0..<collection.numberOfItems(inSection: 0)).compactMap { index -> [String: Any]? in
                    let path=IndexPath(item: index,section: 0)
                    guard let card=collection.item(at: path) as? HostCardItem,let host=card.host else { return nil }
                    return ["id":host.id,"label":host.label,"proto":host.proto,"selected":card.isSelected,
                        "frame":NSStringFromRect(layout.layoutAttributesForItem(at: path)?.frame ?? .zero)]
                }
            }
            if let table=view as? NSTableView,["hosts-table","kc-table","known-table","logs-table"].contains(table.accessibilityIdentifier()) {
                item["rowHeight"]=table.rowHeight;item["rowCount"]=table.numberOfRows
                item["headerHeight"]=table.headerView?.bounds.height ?? 0
                item["clipWidth"]=table.enclosingScrollView?.contentView.bounds.width ?? 0
                item["columns"]=table.tableColumns.map { ["id":$0.identifier.rawValue,"width":$0.width] as [String: Any] }
                item["rows"]=(0..<table.numberOfRows).map { ["index":$0,"frame":NSStringFromRect(table.rect(ofRow: $0)),"windowFrame":NSStringFromRect(table.convert(table.rect(ofRow:$0),to:nil))] as [String: Any] }
            }
            if let row = view as? VTableRowView { item["hasBottomSeparator"] = row.hasBottomSeparator }
            if let card = view as? SnippetCard {
                item["masksToBounds"] = card.layer?.masksToBounds ?? true
                item["shadowRadius"] = card.shadow?.shadowBlurRadius ?? 0
                item["shadowOffset"] = NSStringFromSize(card.shadow?.shadowOffset ?? .zero)
                item["shadowAlpha"] = (card.shadow?.shadowColor as? NSColor)?.alphaComponent ?? 0
            }
            if let card=view as? HostCard {
                item["selected"]=card.selected
                item["shadowRadius"]=card.layer?.shadowRadius ?? 0
                item["shadowOpacity"]=card.layer?.shadowOpacity ?? 0
                item["shadowOffset"]=NSStringFromSize(card.layer?.shadowOffset ?? .zero)
                item["borderColor"]=colorHex(card.layer?.borderColor)
            }
            if let button=view as? HBtn {
                item["paddedSize"]=NSStringFromSize(button.paddedContentSize)
                item["backgroundColor"]=colorHex(button.layer?.backgroundColor)
            }
            if let button=view as? HostModeButton {
                item["selected"]=button.selected;item["hovered"]=button.hovered
                item["backgroundColor"]=colorHex(button.layer?.backgroundColor)
            }
            if let sort=view as? SortSel { item["selected"]=sort.selected;item["items"]=sort.items }
            if let row=view as? HostDrawerRow {
                item["key"]=row.keyLabel.stringValue;item["value"]=row.valueLabel.stringValue
                item["keyRect"]=NSStringFromRect(row.keyLabel.alignmentRect(forFrame: row.keyLabel.frame))
                item["valueRect"]=NSStringFromRect(row.valueLabel.alignmentRect(forFrame: row.valueLabel.frame))
                item["last"]=row.last
            }
            if let sidebar = view as? SidebarView { item["compact"] = sidebar.compact }
            if let row = view as? SideItem {
                item["route"] = row.index; item["text"] = row.title
                item["selected"] = row.isOn; item["hovered"] = row.hovered; item["compact"] = row.compact
                item["icon"] = row.iconName; item["iconSlot"] = NSStringFromRect(row.iconSlot)
                item["textRect"] = NSStringFromRect(row.titleRect)
                item["fontSize"] = SideItem.font.pointSize
                item["iconColor"] = colorHex(row.iconColor.cgColor)
                item["iconRect"] = NSStringFromRect(row.iconRect)
                item["iconStrokeWidth"] = SideItem.iconStroke
                item["displayedIconColor"] = colorHex(row.displayedColors.icon.cgColor)
                item["displayedBackgroundColor"] = colorHex(row.displayedColors.background.cgColor)
                item["colorTransitionDuration"] = SideItem.transitionDuration
                item["backgroundColor"] = colorHex(row.backgroundColor?.cgColor)
            }
            if let chip = view as? SidebarAccountChip {
                item["hovered"] = chip.hovered; item["compact"] = chip.compact
                item["hoverBackground"] = colorHex(chip.layer?.backgroundColor)
                item["cornerRadius"] = chip.layer?.cornerRadius ?? 0
                item["animations"] = chip.layer?.animationKeys() ?? []
                item["avatarRect"] = NSStringFromRect(chip.avatar.frame)
                item["nameRect"] = NSStringFromRect(chip.nameLabel.alignmentRect(forFrame: chip.nameLabel.frame))
                item["statusRect"] = NSStringFromRect(chip.statusLabel.alignmentRect(forFrame: chip.statusLabel.frame))
            }
            if let close = view as? ModalCloseButton {
                item["iconWidth"] = close.image?.size.width ?? 0
                item["iconHeight"] = close.image?.size.height ?? 0
                item["hoverBackground"] = colorHex(close.layer?.backgroundColor)
                item["cornerRadius"] = close.layer?.cornerRadius ?? 0
            }
            if let button = view as? TitlebarIconButton {
                item["iconWidth"] = button.image?.size.width ?? 0
                item["iconHeight"] = button.image?.size.height ?? 0
                item["fontSize"] = button.font?.pointSize ?? 0
                item["hoverBackground"] = colorHex(button.layer?.backgroundColor)
                item["hoverAlpha"] = button.layer?.backgroundColor?.alpha ?? 0
                item["cornerRadius"] = button.layer?.cornerRadius ?? 0
                item["animations"] = button.layer?.animationKeys() ?? []
            }
            if let badge = view as? UnreadBadge {
                item["text"] = badge.label.stringValue
                item["count"] = badge.count
                item["fontSize"] = badge.label.font?.pointSize ?? 0
                item["textRect"] = NSStringFromRect(badge.label.alignmentRect(forFrame: badge.label.frame))
                item["animations"] = badge.layer?.animationKeys() ?? []
            }
            if let button = view as? TBtn {
                item["mode"] = String(describing: button.mode)
                item["fontSize"] = button.contentFont.pointSize
                item["iconWidth"] = button.contentIconSize
                item["intrinsicWidth"] = button.intrinsicContentSize.width
                item["intrinsicHeight"] = button.intrinsicContentSize.height
            }
            if let button = view as? WorkspacePaneAction {
                item["mode"] = String(describing:button.mode)
                item["iconWidth"] = button.contentIconSize
                item["intrinsicWidth"] = button.intrinsicContentSize.width
                item["intrinsicHeight"] = button.intrinsicContentSize.height
            }
            if let pill = view as? WorkspaceBroadcastPill {
                item["mode"] = pill.included ? "on" : "plain"
                item["fontSize"] = pill.contentFont.pointSize
                item["iconWidth"] = 0
                item["intrinsicWidth"] = pill.intrinsicContentSize.width
                item["intrinsicHeight"] = pill.intrinsicContentSize.height
            }
            if let pane = view as? WorkspacePaneView {
                item["broadcastInsetVisible"] = pane.isBroadcastTarget
                item["paneLocalFrame"] = NSStringFromRect(pane.frame)
                item["paneHeadHeight"] = pane.subviews.first?.bounds.height ?? 0
                item["cornerRadius"] = pane.layer?.cornerRadius ?? 0
                item["borderWidth"] = pane.layer?.borderWidth ?? 0
                if let inset = pane.layer?.sublayers?.compactMap({ $0 as? CAShapeLayer }).first {
                    item["insetHidden"] = inset.isHidden
                    item["insetWidth"] = inset.lineWidth
                    item["insetAlpha"] = inset.strokeColor?.alpha ?? 0
                    item["insetAnimations"] = inset.animationKeys() ?? []
                }
                item["marginRect"] = NSStringFromRect(pane.superview?.bounds ?? .zero)
            }
            if let row = view as? ForwardTableRow {
                item["header"] = row.isHeader; item["last"] = row.isLast
                item["columns"] = row.cells.map { NSStringFromRect($0.frame) }
                item["contentFrames"] = row.contents.map { NSStringFromRect($0.convert($0.bounds, to: nil)) }
                item["actionWidth"] = ForwardTableRow.actionWidth
            }
            if let toggle = view as? NSSwitch { item["on"] = toggle.state == .on }
            if let surface = view as? RdFrameSurface {
                item["focused"] = surface.focused
                item["cornerRadius"] = surface.layer?.cornerRadius ?? 0
                item["shadowRadius"] = surface.shadow?.shadowBlurRadius ?? 0
                item["shadowOffsetY"] = surface.shadow?.shadowOffset.height ?? 0
                item["shadowAlpha"] = (surface.shadow?.shadowColor as? NSColor)?.alphaComponent ?? 0
                item["animations"] = surface.layer?.animationKeys() ?? []
                item["masksToBounds"] = surface.layer?.masksToBounds ?? true
            }
            if let canvas = view as? RdCanvasView {
                let rect = canvas.drawRect()
                item["imageFrame"] = NSStringFromRect(canvas.convert(NSRect(x: rect.x, y: rect.y, width: rect.w, height: rect.h), to: nil))
            }
            if let box = view as? FindFieldBox {
                box.refreshFocus()
                item["focused"] = box.isInputFocused
                item["borderColor"] = colorHex(box.layer?.borderColor)
                item["backgroundColor"] = colorHex(box.layer?.backgroundColor)
                item["cornerRadius"] = box.layer?.cornerRadius ?? 0
                item["animationKeys"] = box.layer?.animationKeys() ?? []
                item["shadowOpacity"] = box.layer?.shadowOpacity ?? 0
            }
            if let button = view as? FindIconButton {
                item["hovered"] = button.hovering
                item["backgroundColor"] = colorHex(button.layer?.backgroundColor) ?? "transparent"
                item["cornerRadius"] = button.layer?.cornerRadius ?? 0
                item["animationKeys"] = button.layer?.animationKeys() ?? []
            }
            if let terminal = view as? TerminalView { item.merge(terminal.appearanceInfo) { _, new in new } }
            if let button = view as? AppearanceThemeButton {
                item["selected"] = button.state == .on
                item["theme"] = button.theme.id
                item["previewRect"] = NSStringFromRect(button.previewRect)
                if let halo = button.layer?.sublayers?.compactMap({ $0 as? CAShapeLayer }).first {
                    item["haloWidth"] = halo.lineWidth; item["haloHidden"] = halo.isHidden
                    item["haloColorAlpha"] = halo.strokeColor?.alpha ?? 0
                }
            }
            if let slider = view as? NSSlider {
                item["value"] = slider.doubleValue; item["min"] = slider.minValue; item["max"] = slider.maxValue
                item["ticks"] = slider.numberOfTickMarks; item["continuous"] = slider.isContinuous
                item["discrete"] = slider.allowsTickMarkValuesOnly
            }
            if let toggle = view as? VSwitch {
                item["on"] = toggle.isOn; item["hovered"] = toggle.hovered; item["pressed"] = toggle.pressed
                if let track = toggle.layer?.sublayers?.first as? CAGradientLayer,
                   let knob = toggle.layer?.sublayers?.last as? CAGradientLayer {
                    item["trackRect"] = NSStringFromRect(track.frame); item["knobRect"] = NSStringFromRect(knob.frame)
                    item["trackColors"] = (track.colors as? [CGColor] ?? []).compactMap { colorHex($0) }
                    item["opacity"] = track.opacity
                }
            }
            if let scroll = view as? NSScrollView, let document = scroll.documentView {
                item["documentHeight"] = document.bounds.height
                item["documentVisibleRect"] = NSStringFromRect(document.visibleRect)
                item["documentFlipped"] = document.isFlipped
            }
            if view is VTextBox || view is VPill || view is VPanel || view is VCardSurface || view is ModalFieldBox || view is VMenuPanel || view is VMenuItem || view is VIconBtn || view is UnreadBadge {
                item["backgroundColor"] = colorHex(view.layer?.backgroundColor)
                item["borderColor"] = colorHex(view.layer?.borderColor)
                item["cornerRadius"] = view.layer?.cornerRadius ?? 0
            }
            if let box = view as? VTextBox {
                item["boxKind"] = box.isCode ? "code" : "hint"
            }
            if let pill = view as? VPill, let stack = pill.subviews.first as? NSStackView {
                let label = stack.arrangedSubviews.compactMap { $0 as? NSTextField }.first
                item["pillText"] = label?.stringValue ?? ""
                item["pillTextColor"] = colorHex(label?.textColor?.cgColor)
                if let dot = stack.arrangedSubviews.first, !(dot is NSTextField) {
                    item["dotColor"] = colorHex(dot.layer?.backgroundColor)
                    item["dotSize"] = NSStringFromSize(dot.bounds.size)
                }
            }
            if let row = view as? VMenuItem {
                item["text"] = row.label.stringValue
                item["enabled"] = row.isEnabled
                item["destructive"] = row.isDestructive
                item["fontSize"] = row.label.font?.pointSize ?? 0
                item["textColor"] = colorHex(row.label.textColor?.cgColor)
                item["textRect"] = NSStringFromRect(row.label.alignmentRect(forFrame: row.label.frame))
                item["animations"] = row.layer?.animationKeys() ?? []
            }
            if let row = view as? NotifRow {
                item["notificationID"] = row.notificationID.uuidString
                item["unread"] = row.unread
                item["hovered"] = row.hovered
                item["backgroundColor"] = colorHex(row.layer?.backgroundColor)
                item["cornerRadius"] = row.layer?.cornerRadius ?? 0
                item["animations"] = row.layer?.animationKeys() ?? []
            }
            if view is VPanel || view is VCardSurface || view is VMenuPanel || view is NotifyPanel, let layer = view.layer {
                item["masksToBounds"] = layer.masksToBounds
                item["shadowRadius"] = layer.shadowRadius
                item["shadowOffset"] = NSStringFromSize(layer.shadowOffset)
                item["shadowOpacity"] = layer.shadowOpacity
                item["shadowColorAlpha"] = layer.shadowColor?.alpha ?? 0
                item["shadowPathBounds"] = NSStringFromRect(layer.shadowPath?.boundingBox ?? .zero)
                if let card = view as? VCardSurface { item["contentClipped"] = card.contentSurface.layer?.masksToBounds ?? false }
            }
            if let heading = view as? VPanelHeading, let parent = heading.superview as? VPanel {
                item["followingSpacing"] = parent.customSpacing(after: heading)
                if let index = parent.arrangedSubviews.firstIndex(of: heading), index+1 < parent.arrangedSubviews.count {
                    item["followingSubtitle"] = parent.arrangedSubviews[index+1].accessibilityIdentifier() == "panel-subtitle"
                }
            }
            if let cell = view as? SftpFileCell {
                let text = cell.l.alignmentRect(forFrame: cell.l.frame)
                item["column"] = cell.identifier?.rawValue ?? ""
                item["text"] = cell.l.stringValue
                item["textFrame"] = NSStringFromRect(cell.l.frame)
                item["cellBounds"] = NSStringFromRect(cell.bounds)
                item["leadingInset"] = cell.showsIcon ? cell.ic.frame.minX : text.minX
                item["trailingInset"] = cell.bounds.width - text.maxX
                item["topInset"] = text.minY
                item["bottomInset"] = cell.bounds.height - text.maxY - 1
                item["fontSize"] = cell.l.font?.pointSize ?? 0
                item["lineBreakMode"] = cell.l.lineBreakMode.rawValue
            }
            if view.accessibilityIdentifier() == "palette-panel", let layer = view.layer {
                item["shadowPathEmpty"] = layer.shadowPath?.isEmpty ?? true
                item["masksToBounds"] = layer.masksToBounds
                item["shadowOpacity"] = layer.shadowOpacity
                item["shadowRadius"] = layer.shadowRadius
                item["shadowOffset"] = NSStringFromSize(layer.shadowOffset)
                item["shadowColorAlpha"] = layer.shadowColor?.alpha ?? 0
                item["shadowPathBounds"] = NSStringFromRect(layer.shadowPath?.boundingBox ?? .zero)
            }
            if let box = view as? ModalFieldBox {
                item["inputFocused"] = box.isInputFocused
                item["borderWidth"] = box.layer?.borderWidth ?? 0
                if let control = box.subviews.compactMap({ $0 as? NSControl }).first {
                    let alignment = control.alignmentRect(forFrame: control.frame)
                    item["inputInsetX"] = control.frame.minX
                    item["inputAlignmentInsetX"] = alignment.minX
                    item["inputPaddingX"] = alignment.minX - (box.layer?.borderWidth ?? 0)
                    item["inputID"] = control.accessibilityIdentifier()
                    item["inputClass"] = String(describing: type(of: control))
                    item["inputFontSize"] = control.font?.pointSize ?? 0
                }
                if let halo = box.layer?.sublayers?.first(where: { $0.borderWidth == 3 }) {
                    item["haloWidth"] = halo.borderWidth
                    item["haloHidden"] = halo.isHidden
                    item["haloColorAlpha"] = halo.borderColor?.alpha ?? 0
                    item["haloFrame"] = NSStringFromRect(halo.frame)
                    item["haloAnimations"] = halo.animationKeys() ?? []
                    item["haloShadowOpacity"] = halo.shadowOpacity
                }
            }
            if let header = view as? NSTableHeaderView,
               let cell = header.tableView?.tableColumns.first?.headerCell as? TableHeadCell {
                item["sortHovered"] = cell.sortHovered
                item["sortTitle"] = cell.stringValue
            }
            if let popup = view as? NSPopUpButton {
                item["items"] = popup.itemTitles
                item["selected"] = popup.indexOfSelectedItem
            }
            if let label = view.accessibilityLabel() { item["label"] = label }
            if let control = view as? NSControl { item["enabled"] = control.isEnabled }
            if view.accessibilityIdentifier().hasPrefix("sidebar-section-") || view is PalRow {
                item["selected"] = view.isAccessibilitySelected()
            }
            if let progress = view as? TransferProgressView {
                item["fraction"] = progress.fraction
                item["filledWidth"] = progress.filledWidth
                item["trackWidth"] = progress.bounds.width
                item["gradientVisible"] = progress.gradientVisible
            }
            return item
        }
        let data = (try? JSONSerialization.data(withJSONObject: info)) ?? Data()
        return String(data: data, encoding: .utf8) ?? "[]"
    }
    private func cmdUIHover(_ argument: String) -> String {
        var selector = argument, leaving = false, hit = false
        while true {
            if selector.hasSuffix(" --leave") { leaving = true; selector.removeLast(" --leave".count) }
            else if selector.hasSuffix(" --hit") { hit = true; selector.removeLast(" --hit".count) }
            else { break }
        }
        let parts = selector.components(separatedBy: " --at ")
        guard parts.count <= 2, let view = captureViews(parts[0]).first else { return "ERR no visible view" }
        var local = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        if parts.count == 2 {
            let coordinates = parts[1].split(separator: " ").compactMap { Double($0) }
            guard coordinates.count == 2 else { return "ERR expected x y" }
            local = NSPoint(x: coordinates[0], y: coordinates[1])
        }
        return Self.dispatchCaptureHover(in: view, at: local, leaving: leaving, hit: hit)
    }
    /// Optional descendant targeting uses the same AppKit geometry as normal
    /// pointer hit testing, scoped to a selected view in this app's own window.
    static func dispatchCaptureHover(in view: NSView, at local: NSPoint, leaving: Bool, hit: Bool) -> String {
        guard let window = view.window else { return "ERR no window" }
        guard view.bounds.contains(local) else { return "ERR point outside view" }
        let target: NSView
        if hit {
            guard let found = view.hitTest(view.convert(local, to: view.superview)) else { return "ERR no hit view" }
            target = found
        } else { target = view }
        let point = view.convert(local, to: nil)
        guard let event = NSEvent.mouseEvent(with: .mouseMoved, location: point,
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: 0, pressure: 0) else { return "ERR no-event" }
        // Normal view handlers, without setting application selection state.
        TactileFeedback.forView(target)?.update(hovered:!leaving,pressed:false)
        if leaving { target.mouseExited(with: event) }
        else { target.mouseEntered(with: event); target.mouseMoved(with: event) }
        return hit ? "OK target=\(String(describing: type(of: target)))" : "OK"
    }
    /// Send app-local pointer events through the real window hit test and
    /// gesture recognizers. Queue mouseUp first because AppKit controls may
    /// synchronously track until release. No global input or AX automation.
    private func cmdUIPointerClick(_ argument: String) -> String {
        let options = argument.components(separatedBy: " --modifiers ")
        guard options.count <= 2 else { return "ERR modifiers" }
        var modifiers: NSEvent.ModifierFlags = []
        if options.count == 2 {
            for flag in options[1].split(separator: ",") {
                switch flag {
                case "command": modifiers.insert(.command)
                case "shift": modifiers.insert(.shift)
                case "option": modifiers.insert(.option)
                case "control": modifiers.insert(.control)
                default: return "ERR modifier"
                }
            }
        }
        let eventFlags = modifiers
        let double=options[0].hasSuffix(" --double")
        let selector=double ? String(options[0].dropLast(9)) : options[0]
        let parts=selector.components(separatedBy: " --at ")
        guard let view=captureViews(parts[0]).first,let window=view.window else { return "ERR no visible view" }
        var local=NSPoint(x: view.bounds.midX,y: view.bounds.midY)
        if parts.count==2 {
            let coordinates=parts[1].split(separator: " ").compactMap { Double($0) }
            guard coordinates.count==2 else { return "ERR expected x y" }
            local=NSPoint(x: coordinates[0],y: coordinates[1])
        }
        guard view.bounds.contains(local) else { return "ERR point outside visible view" }
        let point=view.convert(local,to: nil)
        DispatchQueue.main.async {
            window.makeKeyAndOrderFront(nil)
            for count in 1...(double ? 2 : 1) {
                let time=ProcessInfo.processInfo.systemUptime
                guard let down=NSEvent.mouseEvent(with: .leftMouseDown,location: point,modifierFlags: eventFlags,timestamp: time,
                    windowNumber: window.windowNumber,context: nil,eventNumber: count,clickCount: count,pressure: 1),
                    let up=NSEvent.mouseEvent(with: .leftMouseUp,location: point,modifierFlags: eventFlags,timestamp: time+0.001,
                    windowNumber: window.windowNumber,context: nil,eventNumber: count,clickCount: count,pressure: 0) else { return }
                NSApp.postEvent(up,atStart: true)
                NSApp.sendEvent(down)
                // Views that do not enter a tracking loop leave the release
                // queued. Drain that exact release before the next click.
                if let release=NSApp.nextEvent(matching: .leftMouseUp,until: Date(),inMode: .default,dequeue: true) { NSApp.sendEvent(release) }
            }
        }
        return "OK"
    }
    private func cmdUIClick(_ selector: String) -> String {
        guard let view = captureViews(selector).first, let window = view.window
        else { return "ERR no visible view" }
        if let control = view as? NSControl, !control.isEnabled { return "ERR disabled" }
        // Opening NSMenu enters a tracking loop. Reply before dispatch so the
        // next socket command can inspect/select the menu in that runloop mode.
        DispatchQueue.main.async {
            if let button = view as? NSButton { button.performClick(nil); return }
            if let toggle = view as? VSwitch { _ = toggle.accessibilityPerformPress(); return }
            if let control = view as? NSControl, !(control is VSwitch), control.action != nil {
                control.sendAction(control.action, to: control.target); return
            }
            let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            if let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1) { view.mouseDown(with: event) }
        }
        return "OK"
    }
    private func cmdUIMenu(_ label: String) -> String {
        guard let menu = trackedMenu else { return "ERR no tracking menu" }
        func find(_ menu: NSMenu) -> (NSMenu, Int)? {
            for (index, item) in menu.items.enumerated() where item.isEnabled && !item.isSeparatorItem {
                if item.title == label || item.identifier?.rawValue == label { return (menu, index) }
                if let child = item.submenu, let match = find(child) { return match }
            }
            return nil
        }
        let match = find(menu) ?? Int(label).flatMap { index -> (NSMenu, Int)? in
            guard menu.items.indices.contains(index), menu.items[index].isEnabled,
                  !menu.items[index].isSeparatorItem else { return nil }
            return (menu, index)
        }
        guard let (target, index) = match, target.items[index].action != nil else { return "ERR no enabled menu action" }
        var root = menu
        while let parent = root.supermenu { root = parent }
        root.cancelTrackingWithoutAnimation()
        DispatchQueue.main.async { target.performActionForItem(at: index) }
        return "OK"
    }
    private func cmdSnapshotScreen(_ path: String, notifications: Bool = false) -> String {
        guard #available(macOS 14.0, *) else { return "ERR macOS 14 required" }
        guard let window = (NSApp.keyWindow as? RemoteDesktopWindow) ?? win, !path.isEmpty else { return "ERR no window" }
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            return "ERR screen-recording-permission-required"
        }
        guard let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow,
                CGWindowID(window.windowNumber)) as? [[String: Any]])?.first,
              let bounds = info[kCGWindowBounds as String] as? [String: Any],
              let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
        else { return "ERR window bounds unavailable" }
        let windowIDs = Set(NSApp.windows.filter { $0.isVisible }.map { CGWindowID(truncatingIfNeeded: $0.windowNumber) })
        screenShotState = "pending: shareable content"
        // Work off the main queue: NSMenu tracking does not drain that queue.
        // Completion returns through the existing all-modes socket dispatcher.
        Task.detached { [weak self] in
            let result: String
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                self?.runOnMain { [weak self] in self?.screenShotState = "pending: capture image" }
                guard let display = content.displays.first(where: { $0.frame.intersects(rect) })
                else { throw NSError(domain: "HarborCapture", code: 1) }
                var windows = content.windows.filter { windowIDs.contains($0.windowID) }
                if notifications {
                    let banners = content.windows.filter {
                        $0.owningApplication?.bundleIdentifier == "com.apple.notificationcenterui"
                            && $0.isOnScreen && $0.frame.intersects(rect)
                    }
                    guard !banners.isEmpty else {
                        throw NSError(domain: "HarborCapture", code: 3, userInfo: [
                            NSLocalizedDescriptionKey: "notification-banner-not-visible-in-Harbor-window"])
                    }
                    windows += banners
                }
                let filter = SCContentFilter(display: display, including: windows)
                let config = SCStreamConfiguration()
                config.width = Int(rect.width); config.height = Int(rect.height)
                config.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
                config.showsCursor = false; config.capturesAudio = false
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                let bitmap = NSBitmapImageRep(cgImage: image)
                guard let png = bitmap.representation(using: .png, properties: [:])
                else { throw NSError(domain: "HarborCapture", code: 2) }
                try png.write(to: URL(fileURLWithPath: path))
                result = "OK captured isolated Harbor windows"
            } catch { result = "ERR screen capture: \(error.localizedDescription)" }
            self?.runOnMain { [weak self] in self?.screenShotState = result }
        }
        return "OK pending"
    }

    private func cmdSnapshotUI(_ path: String) -> String {
        guard let window = win, let main = window.contentView?.superview ?? window.contentView,
              !path.isEmpty,
              let canvas = UICaptureBitmap(width: Int(window.frame.width), height: Int(window.frame.height))
        else { return "ERR snapshot-ui canvas" }
        func paint(_ view: NSView, _ frame: NSRect) {
            canvas.paint(view, in: frame)
        }
        paint(main, NSRect(origin: .zero, size: window.frame.size))
        var windows = Array(NSApp.orderedWindows.reversed())
        // Nested sheets are not always included in orderedWindows. Paint the
        // entire attached chain last, from parent to frontmost child.
        var sheets: [NSWindow] = []
        var parent: NSWindow = window
        while let sheet = parent.attachedSheet {
            sheets.append(sheet)
            parent = sheet
        }
        windows.removeAll { candidate in sheets.contains { $0 === candidate } }
        windows.append(contentsOf: sheets)
        var count = 0
        for child in windows where child !== window && child.isVisible {
            guard let view = child.contentView?.superview ?? child.contentView else { continue }
            let frame = child.frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
            guard frame.intersects(NSRect(origin: .zero, size: window.frame.size)) else { continue }
            paint(view, frame); count += 1
        }
        guard let png = canvas.png else { return "ERR png" }
        do { try png.write(to: URL(fileURLWithPath: path)) }
        catch { return "ERR write" }
        return "OK overlays=\(count)"
    }

    private func cmdSnapshot(_ arg: String) -> String {
        // 整窗（含标题栏/标签条）：渲染 frame 视图而不是 contentView
        guard let v = win?.contentView?.superview ?? win?.contentView
        else { return "ERR" }
        let path = arg.isEmpty ? "/tmp/harbor-snap.png" : arg
        func encodePNG(_ view: NSView) -> Data? {
            guard let bitmap = UICaptureBitmap(width: Int(view.bounds.width), height: Int(view.bounds.height)) else { return nil }
            bitmap.paint(view, in: NSRect(origin: .zero, size: view.bounds.size))
            return bitmap.png
        }
        guard let png = encodePNG(v) else { return "ERR png" }
        do { try png.write(to: URL(fileURLWithPath: path)) }
        catch { return "ERR write" }
        // 有 sheet/alert 也渲染出来（<path>.sheet.png）
        var extra = ""
        if let sh = win.map({ DialogRegistry.sheetParent(for: $0) }),
           sh !== win,
           let cv = sh.contentView?.superview ?? sh.contentView {
            if let p2 = encodePNG(cv) {
                try? p2.write(to: URL(fileURLWithPath: path + ".sheet.png"))
                extra = " +sheet"
            }
        }
        return "OK \(path)\(extra)"
    }
    private func cmdAction(_ arg: String) -> String {
        // 按 identifier 查找并触发菜单项/已注册动作
        func find(_ menu: NSMenu, _ id: String) -> NSMenuItem? {
            for it in menu.items {
                if it.identifier?.rawValue == id { return it }
                if let m = find(it.submenu ?? NSMenu(), id) { return m }
            }
            return nil
        }
        guard !arg.isEmpty,
              let it = find(NSApp.mainMenu ?? NSMenu(), arg)
        else { return "ERR unknown action" }
        guard let act = it.action else { return "ERR no-action" }
        // 异步派发：NSApp.terminate → _shouldTerminate 会在主队列开嵌套事件循环
        // 等待 reply(toApplicationShouldTerminate:)；同步执行会死锁本 dev server。
        DispatchQueue.main.async {
            _ = NSApp.sendAction(act, to: it.target, from: it)
        }
        return "OK"
    }
    private func cmdSet(_ arg: String) -> String {
        // set <vault-key> <value> —— 设置库写入 + 立即应用（主题/字号实测用）
        let kv = arg.split(separator: " ", maxSplits: 1)
        guard kv.count == 2 else { return "ERR set-args" }
        Vault.shared.setSetting(String(kv[0]), String(kv[1]))
        win?.applySettings()
        if kv[0] == "ui_theme" || kv[0] == "app_theme" { (NSApp.delegate as? App)?.applyTheme() }
        if kv[0] == "language" {
            let choice = Lang.Choice.parse(String(kv[1]))
            Vault.shared.setSetting("language", choice.rawValue)
            Lang.apply(choice.rawValue)
            Lang.persistSetting(choice.rawValue)
        }
        return "OK"
    }
    /// backup-export <path> <password>：直接走 core 导出（验证跨平台）。
    private func cmdBackupExport(_ arg: String) -> String {
        let a = arg.split(separator: " ", maxSplits: 1)
        guard a.count == 2, let v = Vault.shared.vault
        else { return "ERR args" }
        var out: UnsafeMutablePointer<UInt8>?
        var len = 0
        let e = a[1].withCString { pw in
            hb_backup_export(v, pw, &out, &len) }
        guard e == HB_OK, let o = out else { return "ERR export \(e.rawValue)" }
        let d = Data(bytes: o, count: len)
        for i in 0..<len { o[i] = 0 }
        free(o)
        do {
            try d.write(to: URL(fileURLWithPath: String(a[0])))
            return "OK \(len)"
        } catch { return "ERR write" }
    }
    /// backup-import <path> <password>：preview + import，报统计。
    private func cmdBackupImport(_ arg: String) -> String {
        let a = arg.split(separator: " ", maxSplits: 1)
        guard a.count == 2, let v = Vault.shared.vault,
              let d = try? Data(contentsOf:
                  URL(fileURLWithPath: String(a[0])))
        else { return "ERR args" }
        var st = hb_backup_stat()
        var e = HB_ERR_INVALID
        d.withUnsafeBytes { raw in
            e = a[1].withCString { pw in
                hb_backup_import(v,
                    raw.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    raw.count, pw, &st) }
        }
        guard e == HB_OK else { return "ERR import \(e.rawValue)" }
        return "OK \(st.total) \(st.created) \(st.overwritten)"
    }
    private func cmdSelect(_ arg: String) -> String {
        // select <r0,c0,r1,c1[,block]> —— r/c 为屏幕行列（scrollback 用负数）
        guard let term = win?.tabs[win?.selTab ?? 0].term else { return "ERR" }
        var block = false
        var a = arg
        if a.hasSuffix(",block") { block = true
            a = String(a.dropLast(6)) }
        let nums = a.split(separator: ",").compactMap { Int($0) }
        guard nums.count == 4 else { return "ERR select-args" }
        term.selAnchor = TerminalView.SelPt(row: nums[0], col: nums[1])
        term.selCaret  = TerminalView.SelPt(row: nums[2], col: nums[3])
        term.blockSel = block
        term.selectionDidChange(); term.poke()
        return "OK"
    }
    private func cmdType(_ arg: String) -> String {
        guard let data = Data(base64Encoded: arg) else { return "ERR b64" }
        if let ws = selWs { ws.routeWrite(data); return "OK" }
        guard let t = win?.tabs[win?.selTab ?? 0].session else { return "ERR" }
        data.withUnsafeBytes { ptr in
            hb_session_write(t.sess, ptr.baseAddress!
                .assumingMemoryBound(to: CChar.self), data.count)
        }
        return "OK"
    }
    private func cmdKey(_ arg: String) -> String {
        // "ctrl+c" | "enter" | "f1" | "up" …
        var mods: Int32 = 0
        var name = arg.lowercased()
        for (k, m) in [("ctrl+", KeyMap.HB_MOD_CTRL),
                       ("shift+", KeyMap.HB_MOD_SHIFT),
                       ("alt+", KeyMap.HB_MOD_ALT)] {
            while name.hasPrefix(k) {
                name.removeFirst(k.count); mods |= m }
        }
        let named: [String: Int32] = [
            "enter": KeyMap.HB_KEY_ENTER, "tab": KeyMap.HB_KEY_TAB,
            "backspace": KeyMap.HB_KEY_BACKSPACE, "esc": KeyMap.HB_KEY_ESCAPE,
            "up": KeyMap.HB_KEY_UP, "down": KeyMap.HB_KEY_DOWN,
            "left": KeyMap.HB_KEY_LEFT, "right": KeyMap.HB_KEY_RIGHT,
            "home": KeyMap.HB_KEY_HOME, "end": KeyMap.HB_KEY_END,
            "pageup": KeyMap.HB_KEY_PAGEUP, "pagedown": KeyMap.HB_KEY_PAGEDOWN,
            "del": KeyMap.HB_KEY_DEL,
        ]
        let ws = selWs
        func write(_ sess: OpaquePointer?, _ data: Data) {
            data.withUnsafeBytes { ptr in
                if let ws { ws.routeWrite(data) }
                else if let sess {
                    hb_session_write(sess, ptr.baseAddress!
                        .assumingMemoryBound(to: CChar.self), data.count)
                }
            }
        }
        let sess = win?.tabs[win?.selTab ?? 0].session?.sess
        if let kk = named[name] {
            if let ws { ws.routeKey(kk, mods) }
            else if let sess {
                hb_session_key(sess, hb_key(rawValue: UInt32(kk)), mods) }
            else { return "ERR" }
            return "OK"
        }
        if name.hasPrefix("f"), let n = Int32(name.dropFirst()),
           n >= 1 && n <= 12 {
            if let ws { ws.routeKey(KeyMap.fkey(n), mods) }
            else if let sess {
                hb_session_key(sess, hb_key(rawValue: UInt32(KeyMap.fkey(n))),
                               mods) }
            else { return "ERR" }
            return "OK"
        }
        if let ch = name.first, name.count == 1 {
            if mods & KeyMap.HB_MOD_CTRL != 0, let a = ch.asciiValue {
                // 真终端发的是裸控制字节，不是 CSI-u
                var b = a & 0x1f
                write(sess, Data(bytes: &b, count: 1))
            } else if let u = ch.unicodeScalars.first {
                if let ws { ws.routeUnichar(u.value, mods) }
                else if let sess {
                    hb_session_unichar(sess, u.value, mods) }
                else { return "ERR" }
            }
            return "OK"
        }
        return "ERR key"
    }
    private func cmdIme(_ arg: String, commit: Bool) -> String {
        guard let term = win?.tabs[win?.selTab ?? 0].term else { return "ERR" }
        guard let data = Data(base64Encoded: arg),
              let str = String(data: data, encoding: .utf8)
        else { return "ERR b64" }
        if commit { term.insertText(str, replacementRange: NSRange()) }
        else { term.setMarkedText(str, selectedRange:
                NSRange(location: str.count, length: 0),
                replacementRange: NSRange()) }
        return "OK"
    }
    static func captureScreenFrame(current:NSRect?,available:[NSRect],size:NSSize) -> NSRect? {
        func fits(_ area:NSRect) -> Bool { area.width >= size.width && area.height >= size.height }
        if let current, fits(current) { return current }
        return available.filter(fits).max { $0.width*$0.height < $1.width*$1.height }
    }
    private func cmdResize(_ arg: String) -> String {
        let ps = arg.split(separator: " ")
        guard ps.count == 2, let w = Double(ps[0]), let h = Double(ps[1]),
              w.isFinite, h.isFinite, w > 0, h > 0,
              let win else { return "ERR" }
        var f = win.frame
        f.size = NSSize(width: w, height: h)
        // A fresh GUI session may place the app on a smaller primary screen.
        // Select a real fitting display instead of accepting AppKit's silent clamp.
        let screens = NSScreen.screens
        let target = ProcessInfo.processInfo.environment["HARBOR_DEV_DISPLAY_ID"]
        let preferred = screens.first { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return target != nil && number?.stringValue == target
        }
        guard let area = Self.captureScreenFrame(current: (preferred ?? win.screen)?.visibleFrame,
            available:screens.map(\.visibleFrame),size:f.size) else {
            return "ERR no-screen-fits-requested-viewport"
        }
        f.origin.x = max(area.minX, min(f.minX, area.maxX-f.width))
        f.origin.y = max(area.minY, min(f.minY, area.maxY-f.height))
        win.setFrame(f, display: true)
        return "OK"
    }
    private func cmdGridInfo() -> String {
        guard let term = win?.tabs[win?.selTab ?? 0].term else { return "ERR" }
        return "OK " + term.gridInfo()
    }
    /// 视图树诊断：class + 窗口坐标 frame + hidden（布局回归排查）。
    private func cmdHier(_ arg: String) -> String {
        guard let root = win?.contentView?.superview ?? win?.contentView
        else { return "ERR" }
        let maxDepth = Int(arg) ?? 6
        var lines: [String] = []
        func walk(_ v: NSView, _ depth: Int) {
            guard depth <= maxDepth else { return }
            let f = v.superview.map {
                v.convert(v.bounds, to: $0) } ?? v.frame
            let wf = v.window.map { _ in
                v.convert(v.bounds, to: nil) } ?? f
            lines.append(
                "\(String(repeating: " ", count: depth * 2))" +
                "\(type(of: v)) f=\(NSStringFromRect(f))" +
                " w=\(NSStringFromRect(wf))" +
                (v.isHidden ? " H" : ""))
            v.subviews.forEach { walk($0, depth + 1) }
        }
        walk(root, 0)
        return "OK\n" + lines.joined(separator: "\n")
    }
    private func cmdState() -> String {
        guard let win else { return "{}" }
        var tabs: [[String: Any]] = []
        for t in win.tabs {
            var d: [String: Any] = ["id": t.id.uuidString,
                                    "targets": t.notificationTargetIDs.map(\.uuidString),
                                    "title": t.title,
                                    "running": t.running,
                                    "termFrame": NSStringFromRect(
                                        t.term?.frame ?? .zero)]
            if let vt = t.session?.vt {
                hb_vt_lock(vt)
                var r: Int32 = 0, c: Int32 = 0
                hb_vt_size(vt, &r, &c)
                var screen = ""
                for row in 0..<r {
                    if let s = hb_vt_get_text(vt, row, 0, row, c-1, false) {
                        screen += String(cString: s) + "\n"
                        free(s)
                    }
                }
                hb_vt_unlock(vt)
                d["rows"] = r; d["cols"] = c
                d["screen"] = screen
            }
            tabs.append(d)
        }
        let obj: [String: Any] = [
            "tabs": tabs, "sel": win.selTab,
            "maxStallMs": Int(win.maxRunloopStall * 1000),
            "winVisible": win.isVisible,
            "occlusion": win.occlusionState.rawValue,
            "appActive": NSApp.isActive,
            "pid": ProcessInfo.processInfo.processIdentifier,
            "bundleIdentifier": Bundle.main.bundleIdentifier ?? "",
            "bundlePath": Bundle.main.bundleURL.path,
        ]
        let d = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        return "OK " + (String(data: d, encoding: .utf8) ?? "{}")
    }

    /// 点击任意带 accessibilityIdentifier 的控件（含对话框按钮）。
    /// postkey <return|escape> —— 从任意线程 post 真实按键事件，用于驱动
    /// _shouldTerminate 嵌套循环里的 quit 确认 sheet（Return=默认钮，Esc=取消）。
    private func cmdPostKey(_ arg: String) -> String {
        let parts = arg.lowercased().split(separator: " ").map(String.init)
        guard let key = parts.first else { return "ERR unsupported key" }
        var number = 0
        if parts.count != 1 {
            guard parts.count == 3, parts[1] == "--window",
                  let value = Int(parts[2]), value > 0 else { return "ERR invalid window number" }
            number = value
        }
        let keys: [String: (UInt16, String)] = [
            "return": (36, "\r"), "enter": (36, "\r"), "escape": (53, "\u{1b}"), "esc": (53, "\u{1b}"),
            "up": (126, "\u{f700}"), "down": (125, "\u{f701}"),
            "left": (123, "\u{f702}"), "right": (124, "\u{f703}"), "space": (49, " "), "tab": (48, "\t"),
            "delete": (51, "\u{8}"), "backspace": (51, "\u{8}"),
            "h": (4,"h"), "a": (0,"a"), "r": (15,"r"), "b": (11,"b"), "o": (31,"o"),
            "1": (18, "1"), "2": (19, "2"), "3": (20, "3"), "4": (21, "4"), "5": (23, "5"),
            "6": (22, "6"), "7": (26, "7"), "8": (28, "8"), "9": (25, "9"), "0": (29, "0")]
        let shortcuts:[String:(UInt16,String,NSEvent.ModifierFlags)] = [
            "cmd+k":(40,"k",.command), "cmd+f":(3,"f",.command), "cmd+a":(0,"a",.command),
            "cmd+return":(36,"\r",.command), "cmd+enter":(36,"\r",.command),
            "shift+return":(36,"\r",.shift), "shift+enter":(36,"\r",.shift),
            "shift+tab":(48,"\t",.shift),
        ]
        guard let (code,chars,flags) = shortcuts[key] ?? keys[key].map({ ($0.0,$0.1,[]) }) else { return "ERR unsupported key" }
        for t in [NSEvent.EventType.keyDown, NSEvent.EventType.keyUp] {
            guard let e = NSEvent.keyEvent(
                with: t, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: number, context: nil,
                characters: chars, charactersIgnoringModifiers: chars,
                isARepeat: false, keyCode: code)
            else { return "ERR no-event" }
            NSApp.postEvent(e, atStart: false)
        }
        return "OK"
    }

    private func cmdClick(_ arg: String) -> String {
        if DialogRegistry.shared.press(arg) { return "OK" }
        guard let w = win else { return "ERR no window" }
        if clickIn(w.contentView, arg) { return "OK" }
        // 非 NSAlert 的 sheet（如主机表单）和独立窗口不在 contentView 下
        if let s = w.attachedSheet, clickIn(s.contentView, arg) { return "OK" }
        for ow in NSApp.windows where ow !== w {
            if clickIn(ow.contentView, arg) { return "OK" }
        }
        return "ERR no such control"
    }
    /// 在所有窗口（含非 NSAlert sheet，如主机表单）中按 id 找输入控件。
    private func fillInAllWindows(field id: String, text: String) -> Bool {
        for w in NSApp.windows {
            if fillIn(w.contentView, id, text) { return true }
            if let s = w.attachedSheet, fillIn(s.contentView, id, text) {
                return true
            }
        }
        return false
    }
    private func fillIn(_ v: NSView?, _ id: String, _ text: String) -> Bool {
        guard let v else { return false }
        for s in v.subviews {
            if let c = s as? NSControl, c.accessibilityIdentifier() == id {
                if let b = c as? NSButton {
                    b.state = (text == "1" || text == "true") ? .on : .off
                } else if let sw = c as? VSwitch {
                    sw.setOn(text == "1" || text == "true", notify:true)
                } else if let sw = c as? NSSwitch {
                    sw.state = (text == "1" || text == "true") ? .on : .off
                    sw.sendAction(sw.action, to: sw.target)
                } else {
                    c.stringValue = text
                    // 像真实输入一样触发 controlTextDidChange（表单校验）
                    NotificationCenter.default.post(
                        name: NSControl.textDidChangeNotification,
                        object: c)
                    // Filling text simulates editing, not Return. In particular
                    // the quickbar's action connects a host; firing it here made
                    // a search-only capture open an unintended SSH session.
                    if !(c is NSTextField), c.action != nil {
                        c.sendAction(c.action, to: c.target)
                    }
                }
                return true
            }
            if fillIn(s, id, text) { return true }
        }
        return false
    }
    private func clickIn(_ v: NSView?, _ id: String) -> Bool {
        guard let v else { return false }
        for s in v.subviews {
            if let c = s as? NSControl, c.accessibilityIdentifier() == id {
                if let sw = c as? VSwitch {
                    _ = sw.accessibilityPerformPress()
                } else if let sw = c as? NSSwitch {
                    // NSSwitch 非 NSButton：performClick 不切 state
                    sw.state = sw.state == .on ? .off : .on
                    sw.sendAction(sw.action, to: sw.target)
                } else if let b = c as? NSButton { b.performClick(nil) }
                else { c.sendAction(c.action, to: c.target) }
                return true
            }
            if clickIn(s, id) { return true }
        }
        return false
    }

    /// vault 中全部主机 → JSON
    private func cmdHosts() -> String {
        var arr: [[String: Any]] = []
        for o in Vault.shared.list("host") {
            var tags: [String] = []
            var sv: UnsafeMutablePointer<UnsafePointer<CChar>?>?
            let nt = hb_obj_get_strv(o, "tags", &sv)
            for i in 0..<nt { if let t = sv?[i] { tags.append(t.str) } }
            free(sv)
            var jumps: [String] = []
            let nj = hb_obj_get_strv(o, "jump", &sv)
            for i in 0..<nj { if let j = sv?[i] { jumps.append(j.str) } }
            free(sv)
            arr.append(["id": hb_obj_id(o).str,
                        "name": hb_obj_get_str(o, "name").str,
                        "proto": hb_obj_get_str(o, "proto").str,
                        "address": hb_obj_get_str(o, "address").str,
                        "port": hb_obj_get_int(o, "port", 22),
                        "user": hb_obj_get_str(o, "user").str,
                        "group": hb_obj_get_str(o, "group").str,
                        "os": hb_obj_get_str(o, "os").str,
                        "os_pretty": hb_obj_get_str(o, "os_pretty").str,
                        "auth": hb_obj_get_str(o, "auth").str,
                        "key_id": hb_obj_get_str(o, "key_id").str,
                        "identity_file": hb_obj_get_str(o, "identity_file").str,
                        "keepalive": hb_obj_get_int(o, "keepalive", -1),
                        "color": hb_obj_get_str(o, "color").str,
                        "domain": hb_obj_get_str(o, "domain").str,
                        "tunnel": hb_obj_get_str(o, "tunnel").str,
                        "via": hb_obj_get_str(o, "via").str,
                        "tags": tags, "jump": jumps])
            hb_obj_free(o)
        }
        let d = try? JSONSerialization.data(withJSONObject: arr)
        return "OK " + (d.flatMap { String(data: $0, encoding: .utf8) } ?? "[]")
    }

    /// 导入指定路径的 ssh config（测试用，非 ~/.ssh/config）。
    private func cmdImportCfg(_ arg: String) -> String {
        guard let hp = win?.contentView?.findPage(HostsPage.self) else {
            // 未在主机页 → 直接走 core
            var cfg = hb_sshcfg()
            guard hb_sshcfg_parse_file(arg, &cfg) == HB_OK,
                  let vv = Vault.shared.vault else { return "ERR parse" }
            var r = hb_import_result()
            let e = hb_hosts_import_sshcfg(vv, &cfg, &r)
            let n = Int(r.created) + Int(r.jumps_created)
            hb_import_result_free(&r); hb_sshcfg_free(&cfg)
            return e == HB_OK ? "OK \(n)" : "ERR import"
        }
        hp.importSSHConfig(path: arg)
        return "OK"
    }

    /// dev 连接：`connect <host-id|user@host:port>` → 新 SSH tab。
    private func cmdConnect(_ arg: String) -> String {
        guard let w = win else { return "ERR no window" }
        let isId = !arg.contains("@") && !arg.contains(":")
            && Vault.shared.get(arg) != nil
        if isId {
            let h = Vault.shared.get(arg)!
            let title = hb_obj_get_str(h, "name").str
            hb_obj_free(h)
            w.openSSH(hostId: arg, quickTarget: nil,
                      title: title.isEmpty ? arg : title)
        } else {
            w.openSSH(hostId: nil, quickTarget: arg, title: arg)
        }
        return "OK"
    }

    /// 选中的桌面页（或第一个 DesktopTab）。
    private func selDesktop() -> DesktopTab? {
        if let w = win {
            if let d = w.tabs[w.selTab] as? DesktopTab { return d }
            return w.tabs.compactMap { $0 as? DesktopTab }.first
        }
        return nil
    }
    /// 关闭任意系统/应用 modal（如崩溃恢复提示）：按默认按钮。
    private func page<T: NSView>(_ t: T.Type) -> T? {
        win?.contentView?.findPage(t)
    }
    /// `search <q>` → 过滤耗时(ms)
    private func cmdSearch(_ arg: String) -> String {
        guard let p = page(HostsPage.self) else { return "ERR no page" }
        let t0 = CFAbsoluteTimeGetCurrent()
        p.devSearch(arg)
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        return String(format: "OK %.1fms", ms)
    }
    /// `host-set <id> <field> <value>` — 直接写 host 字段（测试用）
    private func cmdHostSet(_ arg: String) -> String {
        let kv = arg.split(separator: " ", maxSplits: 2)
        guard kv.count == 3, let o = Vault.shared.get(String(kv[0]))
        else { return "ERR" }
        if ["keepalive", "port"].contains(kv[1]),
           let i = Int64(kv[2]) {
            hb_obj_set_int(o, String(kv[1]), i)
        } else if kv[1] == "tags" {
            let parts = String(kv[2]).split(separator: ",")
                .map { strdup(String($0)) }
            defer { parts.forEach { free($0) } }
            hb_obj_set_strv(o, "tags",
                            parts.map { UnsafePointer($0) }, parts.count)
        } else {
            hb_obj_set_str(o, String(kv[1]), String(kv[2]))
        }
        Vault.shared.put(o); hb_obj_free(o)
        page(HostsPage.self)?.reload()
        return "OK"
    }
    /// `fwd-add <kind> <baddr> <bport> <daddr> <dport> <via> [start] [auto]`
    /// → "OK <id>"；daddr/dport 用 "-" 表 dynamic 置空。
    private func cmdFwdAdd(_ arg: String) -> String {
        let kv = arg.split(separator: " ")
        guard kv.count >= 6, let bp = Int64(kv[2]),
              let o = Vault.shared.newObj("forward")
        else { return "ERR usage" }
        hb_obj_set_str(o, "kind", String(kv[0]))
        hb_obj_set_str(o, "bind_addr", String(kv[1]))
        hb_obj_set_int(o, "bind_port", bp)
        if kv[0] != "dynamic" {
            hb_obj_set_str(o, "dest_addr",
                           kv[3] == "-" ? "" : String(kv[3]))
            hb_obj_set_int(o, "dest_port", Int64(kv[4]) ?? 0)
        }
        if kv[5] != "-" {
            hb_obj_set_str(o, "via", String(kv[5]))
        }
        hb_obj_set_int(o, "order",
                       Int64(Date().timeIntervalSince1970))
        hb_obj_set_bool(o, "autostart", kv.count > 7 && kv[7] == "auto")
        let start = kv.count > 6 && kv[6] == "start"
        hb_obj_set_bool(o, "enabled", start)
        Vault.shared.put(o)
        let id = hb_obj_id(o).str
        hb_obj_free(o)
        if start { ForwardMgr.shared.start(id) }
        return "OK \(id)"
    }
    // ---- M6 sync dev ----
    private var lastSyncAuthResult = "(none)"
    var lastShareStart = "(none)"
    var lastShareJoin = "(none)"
    var lastShareList = "(none)"
    /// `sync-auth op|server|email|pw|totp|words|newpw|extra` —
    /// 对齐 linux app.sync-auth；结果异步落 lastSyncAuthResult。
    private func cmdSyncAuth(_ arg: String) -> String {
        let f = arg.components(separatedBy: "|")
        guard !f.isEmpty else { return "ERR bad-op" }
        let s = SyncService.shared
        func fld(_ i: Int) -> String? { i < f.count ? f[i] : nil }
        func devCb(_ r: SyncService.OpResult) {
            var t = "SYNC-AUTH-RESULT ok=\(r.ok ? 1 : 0) " +
                    "need_merge=\(r.needMerge ? 1 : 0) " +
                    "code=\(r.code ?? "-") msg=\(r.message ?? "-")"
            if let w = r.words { t += "\nSYNC-AUTH-WORDS \(w)" }
            if let sec = r.totpSecret {
                t += "\nSYNC-AUTH-TOTP secret=\(sec) " +
                     "uri=\(r.totpUri ?? "-")"
            }
            if let ds = r.devices {
                for d in ds {
                    t += "\nDEVICE id=\(d.id) name=\(d.name) " +
                         "platform=\(d.platform) current=\(d.current)"
                }
            }
            lastSyncAuthResult = t
            // dev 驱动：need_merge 自动确认合并（同 linux dev_auth_cb）
            if r.needMerge { s.confirmMerge(true) }
        }
        switch f[0] {
        case "login" where fld(3) != nil:
            s.login(server: f[1], email: f[2], password: f[3],
                    totp: fld(4), cb: devCb)
        case "register" where fld(3) != nil:
            s.register(server: f[1], email: f[2], password: f[3],
                       cb: devCb)
        case "recover" where fld(5) != nil && fld(6) != nil:
            s.recover(server: f[1], email: f[2], words: f[5],
                      newPassword: f[6], cb: devCb)
        case "rotate" where fld(3) != nil:
            s.rotateRecovery(password: f[3], cb: devCb)
        case "password" where fld(3) != nil && fld(6) != nil:
            s.changePassword(old: f[3], new: f[6], cb: devCb)
        case "logout":
            let ok = s.logout(fld(7) == "wipe")
            lastSyncAuthResult = "SYNC-AUTH-RESULT ok=\(ok ? 1 : 0) logout"
        case "totp-setup":
            s.totpSetup(cb: devCb)
        case "totp-enable" where fld(7) != nil:
            s.totpEnable(f[7], cb: devCb)
        case "totp-disable" where fld(7) != nil:
            s.totpDisable(f[7], cb: devCb)
        case "revoke" where fld(7) != nil:
            s.revoke(f[7], wipe: fld(4) == "wipe", cb: devCb)
        case "devices":
            s.devices(cb: devCb)
        case "kick":
            s.syncNow()
        default:
            return "ERR bad-op"
        }
        return "OK pending"
    }
    /// `mkobj type|k=v|k=v…` → 建 vault 对象返回 id（对齐 linux mkobj）。
    private func cmdMkobj(_ arg: String) -> String {
        let f = arg.components(separatedBy: "|")
        guard let type = f.first, !type.isEmpty,
              let o = Vault.shared.newObj(type)
        else { return "ERR usage" }
        defer { hb_obj_free(o) }
        for kv in f.dropFirst() {
            guard let eq = kv.firstIndex(of: "=") else { continue }
            let k = String(kv[kv.startIndex..<eq])
            var v = String(kv[kv.index(after: eq)...])
            if v.hasSuffix("#i") {
                v.removeLast(2)
                hb_obj_set_int(o, k, Int64(v) ?? 0)
            } else {
                hb_obj_set_str(o, k, v)
            }
        }
        Vault.shared.put(o)
        return "MKOBJ-RESULT id=\(hb_obj_id(o).str) type=\(type)"
    }
    /// `setfield id|k=v`（#i=int，对齐 linux setfield）。
    private func cmdSetfield(_ arg: String) -> String {
        let f = arg.components(separatedBy: "|")
        guard f.count == 2, let eq = f[1].firstIndex(of: "="),
              let o = Vault.shared.get(f[0])
        else { return "ERR" }
        defer { hb_obj_free(o) }
        let k = String(f[1][f[1].startIndex..<eq])
        var v = String(f[1][f[1].index(after: eq)...])
        if v.hasSuffix("#i") {
            v.removeLast(2)
            hb_obj_set_int(o, k, Int64(v) ?? 0)
        } else {
            hb_obj_set_str(o, k, v)
        }
        Vault.shared.put(o)
        return "SETFIELD-RESULT id=\(f[0]) ok=1"
    }
    /// `setsecret id|field|text`（text 以 @ 开头=读文件，对齐 linux）。
    private func cmdSetsecret(_ arg: String) -> String {
        let f = arg.components(separatedBy: "|")
        guard f.count == 3 else { return "ERR usage" }
        var text = f[2]
        if text.hasPrefix("@"),
           let d = FileManager.default.contents(
               atPath: String(text.dropFirst())),
           let s = String(data: d, encoding: .utf8) {
            text = s
        }
        Vault.shared.setSecret(f[0], f[1], text)
        return "SETSECRET-RESULT id=\(f[0]) field=\(f[1]) ok=1"
    }
    /// <id|显示行号> → 规则 id（行号按列表顺序）。
    private func fwdRuleId(_ s: String) -> String? {
        let objs = Vault.shared.list("forward")
        defer { objs.forEach { hb_obj_free($0) } }
        if let i = Int(s), i >= 0 && i < objs.count {
            return hb_obj_id(objs[i]).str
        }
        return objs.contains(where: { hb_obj_id($0).str == s }) ? s : nil
    }
    /// `kc-gen <type> <name> [pass-b64]`：生成密钥入 vault（同 KeychainPage 路径）
    private func cmdKcGen(_ arg: String) -> String {
        let kv = arg.split(separator: " ")
        guard kv.count >= 2 else { return "ERR usage" }
        let t: hb_key_type; var bits: Int32 = 0
        switch kv[0] {
        case "rsa": t = HB_KEY_RSA; bits = 3072
        case "ecdsa": t = HB_KEY_ECDSA_P256
        default: t = HB_KEY_ED25519
        }
        var pass = ""
        if kv.count > 2, let data = Data(base64Encoded: String(kv[2])) { pass = String(data: data, encoding: .utf8) ?? "" }
        guard let vault = Vault.shared.vault else { return "ERR vault" }
        switch KeyStorage.generate(vault: vault, type: t, bits: Int(bits), name: String(kv[1]), pass: pass) {
        case .success(let saved):
            page(KeychainPage.self)?.reload()
            return "OK \(saved.id)"
        case .failure: return "ERR key generation or persistence failed"
        }
    }
    /// `kc-import <path> [pass-b64]` uses the same atomic store as the UI.
    private func cmdKcImport(_ arg: String) -> String {
        let kv = arg.split(separator: " ")
        guard !kv.isEmpty, let vault = Vault.shared.vault else { return "ERR usage" }
        var pass = ""
        if kv.count > 1, let data = Data(base64Encoded: String(kv[1])) { pass = String(data: data, encoding: .utf8) ?? "" }
        switch KeyStorage.importKey(vault: vault, path: String(kv[0]), pass: pass) {
        case .success(let saved):
            page(KeychainPage.self)?.reload()
            return "OK \(saved.id)"
        case .failure: return "ERR key inspection or persistence failed"
        }
    }
    private func cmdKcList() -> String {
        var arr: [[String: Any]] = []
        for o in Vault.shared.list("key") {
            arr.append(["id": hb_obj_id(o).str,
                        "name": hb_obj_get_str(o, "name").str,
                        "type": hb_obj_get_str(o, "keytype").str,
                        "bits": hb_obj_get_int(o, "bits", 0),
                        "fp": hb_obj_get_str(o, "fingerprint").str,
                        "public": hb_obj_get_str(o, "public").str])
            hb_obj_free(o)
        }
        let d = try? JSONSerialization.data(withJSONObject: arr)
        return "OK " + (d.flatMap { String(data: $0, encoding: .utf8) }
                        ?? "[]")
    }
    /// `kc-del <id>`：走级联删除核心 API（无对话框）
    private func cmdKcDel(_ arg: String) -> String {
        guard let vv = Vault.shared.vault else { return "ERR" }
        var refs: UnsafeMutablePointer<hb_key_ref>?
        var n = 0
        let e = arg.withCString {
            hb_vault_delete_key_cascade(vv, $0, &refs, &n) }
        if let refs { hb_key_refs_free(refs, n) }
        page(KeychainPage.self)?.reload()
        page(HostsPage.self)?.reload()
        return e == HB_OK ? "OK refs=\(n)" : "ERR \(e.rawValue)"
    }
    /// `kc-sel <id>`：选中凭据行（供 kc-delete 按钮用）
    private func cmdKcSel(_ arg: String) -> String {
        guard let p = page(KeychainPage.self)
        else { return "ERR no page" }
        return p.devSelect(id: arg) ? "OK" : "ERR no item"
    }
    /// `host-sel <id>`：选中主机行（供双击/菜单用）
    private func cmdHostSel(_ arg: String) -> String {
        guard let p = page(HostsPage.self)
        else { return "ERR no page" }
        return p.devSelect(id: arg) ? "OK" : "ERR no host"
    }
    /// `host-group <id> <group>`：拖到分组（与 acceptDrop 同一路径）
    private func cmdHostGroup(_ arg: String) -> String {
        let kv = arg.split(separator: " ", maxSplits: 1)
        guard let p = page(HostsPage.self), kv.count == 2
        else { return "ERR" }
        return p.devSetGroup(id: String(kv[0]),
                             group: String(kv[1])) ? "OK" : "ERR no host"
    }
    /// `host-del <id>`：选中并请求删除（前置确认 + 非阻塞撤销）。
    private func cmdHostDel(_ arg: String) -> String {
        guard let p = page(HostsPage.self) else { return "ERR no page" }
        return p.devDelete(id: arg) ? "OK" : "ERR no host"
    }
    /// `mode card|list`
    /// 当前 tab 的 workspace（没有 → nil）
    private var selWs: Workspace? {
        guard let w = win, w.selTab >= 0, w.selTab < w.tabs.count
        else { return nil }
        return (w.tabs[w.selTab] as? WsTab)?.ws
    }
    /// 当前选中的 tab（find dev 命令对单 pane/工作区通用）
    private var selTab: TermTab? {
        guard let w = win, w.selTab >= 0, w.selTab < w.tabs.count
        else { return nil }
        return w.tabs[w.selTab]
    }
    private func cmdWsFocusPane(_ arg: String) -> String {
        guard let ws = selWs, let i = Int(arg) else { return "ERR" }
        ws.devFocusPane(i)
        return "OK"
    }
    /// `watch-test <sample-b64> [signals]` — 规则测试器同路径（buildCfg + test_text）。
    private func cmdWatchTest(_ arg: String) -> String {
        let kv = arg.split(separator: " ")
        guard let b64 = kv.first,
              let d = Data(base64Encoded: String(b64)),
              let s = String(data: d, encoding: .utf8)
        else { return "ERR usage" }
        let signals = kv.count > 1
            ? UInt32(kv[1]) ?? WatchCtl.defaultSignals
            : WatchCtl.defaultSignals
        let hostId = win?.focusedHostId ?? selTab?.wsHostId
        guard let cfg = WatchCtl.buildCfg(hostId: hostId,
                                          signals: signals)
        else { return "ERR cfg" }
        defer { WatchCtl.freeCfg(cfg) }
        var hit = hb_watch_hit()
        guard hb_watch_test_text(cfg, s, &hit) else { return "MISS" }
        defer { hb_watch_hit_clear(&hit) }
        return "HIT rule=\(hit.rule?.str ?? "?") " +
               "ok=\(hit.ok ? 1 : 0) code=\(hit.exit_code) " +
               "line=\(hit.line?.str ?? "") " +
               "cmd=\(hit.command?.str ?? "")"
    }
    /// `snippet-new <title-b64> <body-b64> [scope]` — 建 snippet 对象。
    private func cmdKnownImport(_ arg: String) -> String {
        guard let p = win?.vaultTab.knownRef
        else { return "ERR no-page" }
        p.importFile(path: arg)
        return "OK"
    }

    private func cmdSnippetNew(_ arg: String) -> String {
        let kv = arg.split(separator: " ")
        guard kv.count >= 2,
              let td = Data(base64Encoded: String(kv[0])),
              let bd = Data(base64Encoded: String(kv[1])),
              let title = String(data: td, encoding: .utf8),
              let body = String(data: bd, encoding: .utf8)
        else { return "ERR usage" }
        guard let o = hb_obj_new("snippet") else { return "ERR" }
        let sid = hb_obj_id(o).str
        hb_obj_set_str(o, "title", title)
        hb_obj_set_str(o, "body", body)
        hb_obj_set_str(o, "scope",
                       kv.count > 2 ? String(kv[2]) : "global")
        Vault.shared.put(o)
        return "OK \(sid)"
    }

    private func cmdMode(_ arg: String) -> String {
        guard let p = page(HostsPage.self) else { return "ERR no page" }
        p.devMode(list: arg.trimmingCharacters(in: .whitespaces) == "list")
        return "OK"
    }
    /// `scroll-test`：40 步滚动平均耗时（ms）
    private func cmdScrollTest() -> String {
        guard let p = page(HostsPage.self) else { return "ERR no page" }
        guard let ms = p.devScrollTest() else { return "ERR scroll did not advance" }
        return "OK \(String(format: "%.2f", ms))"
    }

    private func cmdScrollFrames(stationary: Bool) -> String {
        guard #available(macOS 14.0, *), scrollState != "running",
              let scroll = page(HostsPage.self)?.devHostScroll(),
              let screen = scroll.window?.screen else { return "ERR scroll unavailable" }
        scrollState = "running"
        ScrollSample(scroll: scroll, hz: screen.maximumFramesPerSecond, stationary: stationary) { [weak self] result in
            self?.scrollState = result
        }.start()
        return "OK"
    }
    private func cmdDismissModal() -> String {
        for w in NSApp.windows where w !== win && w.isVisible {
            if let cell = w.defaultButtonCell {
                cell.performClick(nil)
                return "OK clicked"
            }
        }
        NSApp.stopModal()
        return "OK"
    }
}
@available(macOS 14.0, *)
private final class ScrollSample: NSObject {
    private weak var scroll: NSScrollView?
    private let hz: Int
    private let finish: (String) -> Void
    private var link: CADisplayLink?
    private var startTime: CFTimeInterval?
    private var frames = 0
    private let stationary: Bool
    private var previous: CFTimeInterval?
    private var longest: CFTimeInterval = 0

    init(scroll: NSScrollView, hz: Int, stationary: Bool, finish: @escaping (String) -> Void) {
        self.scroll = scroll
        self.hz = hz
        self.stationary = stationary
        self.finish = finish
    }

    func start() {
        guard let scroll else { return finish("ERR no scroll view") }
        scroll.contentView.scroll(to: .zero)
        let link = scroll.displayLink(target: self, selector: #selector(tick))
        self.link = link
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, Float(hz)),
            maximum: Float(hz), preferred: Float(hz))
        link.add(to: .main, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            self?.stop("ERR display timeout")
        }
    }

    private func stop(_ result: String) {
        link?.invalidate()
        link = nil
        finish(result)
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let scroll, !scroll.isHiddenOrHasHiddenAncestor,
              scroll.window?.occlusionState.contains(.visible) == true else {
            return stop("ERR scroll hidden")
        }
        let clip = scroll.contentView
        if let previous { longest = max(longest, link.timestamp - previous) }
        previous = link.timestamp
        if let startTime, frames == 180 {
            let seconds = link.timestamp - startTime
            return stop(String(format: "OK %.4f fps %d frames %.6f seconds %d Hz %.0f pt max %.3f ms",
                               Double(frames) / seconds, frames, seconds, hz, clip.bounds.minY, longest * 1000))
        }
        if startTime == nil { startTime = link.timestamp }
        frames += 1
        if stationary { return }
        let before = clip.bounds.minY
        clip.scroll(to: NSPoint(x: 0, y: before + 48))
        scroll.reflectScrolledClipView(clip)
        guard clip.bounds.minY > before else { return stop("ERR scroll stalled") }
    }
}

// ================= M7 share dev =================
extension DevServer {
    /// dev_active_sess：当前 tab 焦点叶 session。
    private func devActiveLeaf() -> TermTab? {
        guard let w = win, w.selTab < w.tabs.count,
              let wst = w.tabs[w.selTab] as? WsTab else { return nil }
        return wst.ws.focusedLeaf
    }
    private func devShareTab() -> ShareTab? {
        guard let w = win, w.selTab < w.tabs.count else { return nil }
        return w.tabs[w.selTab] as? ShareTab
    }
    private func devShareId() -> String? {
        devActiveLeaf()?.session.flatMap {
            ShareService.shared.shareForSession($0) }
    }



    func cmdShareStart(_ arg: String) -> String {
        guard let s = devActiveLeaf()?.session
        else { return "SHARE-START-FAIL no-session" }
        let mode = Int(arg) == 1
            ? HB_SHARE_COLLAB : HB_SHARE_VIEW
        ShareService.shared.start(sess: s, title: "dev-share",
                                  host: "dev-host", mode: mode) {
            [weak self] sid, err in
            guard let self else { return }
            if let err {
                self.lastShareStart = "SHARE-START-FAIL \(err)"
            } else {
                let svc = ShareService.shared
                self.lastShareStart =
                    "SHARE-START-OK id=\(sid ?? "-") " +
                    "link=\(sid.flatMap { svc.link($0) } ?? "-") " +
                    "code=\(sid.flatMap { svc.code($0) } ?? "-")"
            }
        }
        return "OK pending"
    }

    func cmdShareStop() -> String {
        guard let sid = devShareId() else {
            return "SHARE-STOPPED none" }
        ShareService.shared.stop(sid)
        return "SHARE-STOPPED"
    }

    func cmdShareMode(_ arg: String) -> String {
        guard let sid = devShareId() else { return "SHARE-MODE-SET none" }
        ShareService.shared.setMode(sid,
            Int(arg) == 1 ? HB_SHARE_COLLAB
                          : HB_SHARE_VIEW)
        return "SHARE-MODE-SET"
    }

    func cmdShareRegen() -> String {
        let svc = ShareService.shared
        guard let sid = devShareId() else { return "SHARE-REGEN none" }
        svc.regen(sid)
        return "SHARE-REGEN code=\(svc.code(sid) ?? "-") " +
               "link=\(svc.link(sid) ?? "-")"
    }

    func cmdShareKick(_ arg: String) -> String {
        guard let sid = devShareId(), let pid = UInt32(arg)
        else { return "SHARE-KICKED none" }
        ShareService.shared.kick(sid, pid)
        return "SHARE-KICKED"
    }

    func cmdShareInfo() -> String {
        let svc = ShareService.shared
        guard let sid = devShareId() else { return "SHARE-INFO none" }
        return "SHARE-INFO id=\(sid) mode=\(svc.mode(sid)) " +
               "count=\(svc.count(sid)) link=\(svc.link(sid) ?? "-") " +
               "code=\(svc.code(sid) ?? "-")"
    }

    func cmdShareList() -> String {
        ShareService.shared.list { [weak self] items, err in
            guard let self else { return }
            if let err {
                self.lastShareList = "SHARE-LIST-FAIL \(err)"
                return
            }
            var t = "SHARE-LIST n=\(items?.count ?? 0)"
            for i in items ?? [] {
                t += "\nSHARE-ITEM id=\(i.shareId) dev=\(i.ownerDevice)"
            }
            self.lastShareList = t
        }
        return "OK pending"
    }

    func cmdShareJoin(_ arg: String) -> String {
        let f = arg.split(separator: " ", maxSplits: 3)
            .map { String($0) }
        let done: (ShareService.PeerCtx?, String?) -> Void = {
            [weak self] ctx, err in
            guard let self else { return }
            if let err {
                self.lastShareJoin = "SHARE-JOIN-FAIL \(err)"
                return
            }
            if let ctx {
                self.win?.openViewer(
                    ctx, title: ctx.peerTitle ?? L("共享会话"))
            }
            self.lastShareJoin = "SHARE-JOIN-OK"
        }
        if f.count == 2 && f[0] == "member" {
            // 对齐 dev_share_member_list：先 list 拿 meta 再 join
            let sid = f[1]
            ShareService.shared.list { items, err in
                guard err == nil, let items,
                      let it = items.first(where: {
                          $0.shareId == sid })
                else {
                    done(nil, "share-not-found"); return
                }
                ShareService.shared.joinMember(it.shareId, it.metaB64,
                                               done)
            }
            return "OK pending"
        }
        if f.count >= 3 && f[0] == "guest" {
            ShareService.shared.joinGuest(f[1], f[2], done)
            return "OK pending"
        }
        return "ERR usage: share-join member <sid>|guest <link> <code>"
    }

    func cmdShareInput(_ arg: String) -> String {
        guard let st = devShareTab(), let ctx = st.ctx,
              let eng = ctx.eng
        else { return "SHARE-INPUT not-a-viewer" }
        guard let d = Data(base64Encoded: arg)
        else { return "ERR b64" }
        let e = String(decoding: d, as: UTF8.self).withCString {
            hb_share_peer_input(eng, $0, strlen($0)) }
        return "SHARE-INPUT \(e == HB_OK ? "ok" : "rejected")"
    }

    func cmdShareScreen(_ arg: String) -> String {
        guard let st = devShareTab() else {
            return "SHARE-SCREEN not-a-viewer" }
        try? st.screenText().write(toFile: arg, atomically: true,
                                   encoding: .utf8)
        return "SHARE-SCREEN-WROTE"
    }

    func cmdShareState() -> String {
        guard let st = devShareTab() else {
            return "SHARE-STATE not-a-viewer" }
        return "SHARE-STATE ended=\(st.ended ? 1 : 0) " +
               "label=\(st.ended ? st.endText : "-")"
    }

    func cmdShareDialog() -> String {
        guard let leaf = devActiveLeaf(), let s = leaf.session
        else { return "ERR no-session" }
        ShareDialog.present(sess: s, title: leaf.shareTitle,
                            host: leaf.shareHost, in: win)
        return "OK"
    }
}

// Capture-only initial directory: configure the real native panel before its
// XPC browser opens. Normal DEBUG runs and all release builds are unaffected.
private extension NSSavePanel {
    func hb_captureDirectory() {
        if let path = ProcessInfo.processInfo.environment["HARBOR_CAPTURE_PANEL_DIR"] {
            directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        }
    }
    @objc dynamic func hb_captureRunModal() -> NSApplication.ModalResponse {
        hb_captureDirectory()
        return hb_captureRunModal()
    }
    @objc(hb_captureBeginWithCompletionHandler:)
    dynamic func hb_captureBegin(_ completion: @escaping (NSApplication.ModalResponse) -> Void) {
        hb_captureDirectory()
        hb_captureBegin(completion)
    }
    @objc(hb_captureBeginSheetModalForWindow:completionHandler:)
    dynamic func hb_captureBeginSheet(_ window: NSWindow,
                                      _ completion: @escaping (NSApplication.ModalResponse) -> Void) {
        hb_captureDirectory()
        hb_captureBeginSheet(window, completion)
    }
}
#endif

