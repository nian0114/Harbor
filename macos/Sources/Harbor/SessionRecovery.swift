import AppKit
import HarborKit

/// Only layout/metadata changes use this channel; terminal output never does.
enum SessionLayoutEvents {
    static let notification = Notification.Name("hb.session.layout.changed")
    static func changed() { NotificationCenter.default.post(name:notification,object:nil) }
}

/// Main-thread capture plus FIFO background writes. Pending recovery is stored
/// separately so new work and even a clean quit cannot overwrite an undecided
/// crash layout.
final class SessionRecoveryCoordinator {
    private weak var app: App?
    let store: SessionLayoutStore
    private let writes = DispatchQueue(label:"harbor.session-layout")
    private var observers: [NSObjectProtocol] = []
    private var checkpoint: DispatchWorkItem?
    private(set) var pending: [SessionLayout.Window] = []
    private var finished = false
    private var installing = false
    private var bannerState=""
    private(set) var lastWriteError: Error?
    init(app:App,directory:URL) { self.app = app; store = SessionLayoutStore(directory:directory) }
    deinit { observers.forEach(NotificationCenter.default.removeObserver); checkpoint?.cancel() }
    func start() throws {
        let launch = try store.beginRecoverableRun(),previous = launch.previous
        if launch.rejectedFile != nil,let view = app?.mainWindows.first?.content {
            terminalInputFeedback(L("上次会话布局无法读取，已保留原文件并重建恢复记录"),in:view)
        }
        if let previous {
            pending = previous.pendingRecoveryWindows ?? []
            if !previous.cleanExit {
                // Merge without discarding unresolved layouts from an earlier run.
                for window in previous.windows {
                    if let i = pending.firstIndex(where:{ $0.id == window.id }) {
                        let known = Set(pending[i].tabs.map(\.id))
                        pending[i].tabs += window.tabs.filter { !known.contains($0.id) }
                    } else { pending.append(window) }
                }
            } else if app?.exitPolicy == "restore" || (app?.exitPolicy != "clean" && previous.restoreOnLaunch) {
                let failed = install(previous.windows,activateLocal:true)
                pending += failed.filter { failure in !pending.contains(where:{ $0.id == failure.id }) }
            }
        }
        for name in [SessionLayoutEvents.notification,Session.directoryChanged] {
            observers.append(NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in self?.schedule() })
        }
        updateBanner(); schedule()
    }
    var pendingTabCount: Int { pending.reduce(0) { $0+$1.tabs.count } }
    func snapshot(cleanExit:Bool = false,restoreOnLaunch:Bool = false) -> SessionLayout {
        let windows = app?.mainWindows.map { window -> SessionLayout.Window in
            let f = window.frameBeforeFullScreen ?? window.frame
            let selected = window.tabs.indices.contains(window.selTab) ? window.tabs[window.selTab] : nil
            let tabs = window.tabs.compactMap(SessionRestoration.capture)
            // Empty tabs and other transient views have no record to select on restore.
            let selectedID = tabs.first { $0.id == selected?.id }?.id
            let panes = window.sftpTab.sftp.panes
            var record = SessionLayout.Window(id:window.sessionLayoutID,x:f.minX,y:f.minY,width:f.width,height:f.height,
                selectedTabID:selectedID,
                selectedPinnedPage:selected === window.sftpTab ? "sftp" : selected?.closable == false ? "vault" : nil,
                tabs:tabs,detached:window.permitsRemoteImmersion,
                sftpLeft:panes.first?.layoutLocation,sftpRight:panes.count > 1 ? panes[1].layoutLocation : nil)
            // A checkpoint can run between serialized AppKit Space transitions.
            if window.enteredFullScreen || enteringFullScreen === window || fullScreenQueue.contains(record.id) {
                record.fullScreen = true
            }
            return record
        } ?? []
        return SessionLayout(cleanExit:cleanExit,restoreOnLaunch:restoreOnLaunch,windows:windows,
            pendingRecoveryWindows:pending.isEmpty ? nil : pending)
    }
    func schedule() {
        guard !finished,!installing else { return }
        updateBanner()
        checkpoint?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.persist() }
        checkpoint = work; DispatchQueue.main.asyncAfter(deadline:.now()+0.5,execute:work)
    }
    private func persist() {
        guard !finished else { return }
        let value = snapshot()
        writes.async { [weak self] in
            guard let self else { return }
            do { try self.store.write(value) }
            catch { DispatchQueue.main.async { [weak self] in self?.report(error) } }
        }
    }
    private func report(_ error:Error) {
        guard lastWriteError == nil else { return }; lastWriteError = error
        if let view = app?.mainWindows.first?.content {
            terminalInputFeedback(L("会话布局保存失败，请检查本地数据目录"),in:view)
        }
    }
    /// Must precede session disposal. Sync waits only on file I/O, never AppKit.
    @discardableResult func finish(restoreOnLaunch:Bool) -> Bool {
        guard !finished else { return lastWriteError == nil }
        checkpoint?.cancel(); checkpoint = nil
        let value = snapshot(cleanExit:true,restoreOnLaunch:restoreOnLaunch)
        finished = true
        do { try writes.sync { try store.write(value) }; return true }
        catch { report(error); return false }
    }
    func windowClosed(_ window:MainWindow) {
        DispatchQueue.main.async { [weak self] in self?.updateBanner(); self?.schedule() }
    }
    func ignore() { pending = []; updateBanner(); schedule() }
    func recover() {
        pending = install(pending,activateLocal:false)
        updateBanner(); schedule()
    }
    /// Return unresolved records, retaining missing hosts for a later retry.
    // AppKit can ignore a second space transition while the first is animating.
    private var fullScreenQueue: [UUID] = []
    private weak var enteringFullScreen: MainWindow?
    private func restoreNextFullScreen() {
        guard !finished, enteringFullScreen == nil else { return }
        while !fullScreenQueue.isEmpty {
            let id = fullScreenQueue.removeFirst()
            guard let target = app?.mainWindows.first(where: { $0.sessionLayoutID == id }),
                  target.isVisible, !target.styleMask.contains(.fullScreen),
                  target.frameBeforeFullScreen == nil else { continue }
            enteringFullScreen = target
            target.onRestoredFullScreen = { [weak self] in
                self?.enteringFullScreen = nil
                DispatchQueue.main.async { [weak self] in self?.restoreNextFullScreen() }
            }
            target.toggleFullScreen(nil)
            return
        }
    }

    @discardableResult private func install(_ saved:[SessionLayout.Window],activateLocal:Bool) -> [SessionLayout.Window] {
        guard let app else { return saved }
        installing = true
        defer {
            installing=false
            if !fullScreenQueue.isEmpty {
                DispatchQueue.main.async { [weak self] in self?.restoreNextFullScreen() }
            }
            if activateLocal,let window=app.mainWindows.first(where:{ $0.isKeyWindow }) ?? app.mainWindows.first,
               window.tabs.indices.contains(window.selTab) { SessionRestoration.activateFocusedWithoutInteraction(window.tabs[window.selTab]) }
        }
        var unresolved: [SessionLayout.Window] = []
        var used = Set<ObjectIdentifier>()
        for record in saved {
            let existing = app.mainWindows.first { $0.sessionLayoutID == record.id }
            let target = existing ?? (app.mainWindows.first(where:{ !used.contains(ObjectIdentifier($0)) && $0.tabs.allSatisfy { !$0.closable } }) ?? app.newSessionWindow())
            used.insert(ObjectIdentifier(target))
            target.suspendsRestoredActivation = true
            target.sessionLayoutID = record.id; target.permitsRemoteImmersion = record.detached
            let fallback = NSScreen.main
            let screens = [fallback].compactMap { $0 } + NSScreen.screens.filter { $0 !== fallback }
            let frame = record.restoredFrame(minimum:target.minSize,visibleFrames:screens.map(\.visibleFrame))
            if !target.styleMask.contains(.fullScreen) { target.setFrame(frame,display:false) }
            var failed = record; failed.tabs = []
            for (index,tab) in record.tabs.enumerated() {
                if app.mainWindows.contains(where:{ $0.tabs.contains(where:{ $0.id == tab.id }) }) { continue }
                do { try target.installRestoredTab(tab,at:index+2) } catch { failed.tabs.append(tab) }
            }
            let panes = target.sftpTab.sftp.panes
            if let location = record.sftpLeft,let pane = panes.first { pane.restoreLocation(location) }
            if let location = record.sftpRight,panes.count > 1 { panes[1].restoreLocation(location) }
            if let id = record.selectedTabID,let index = target.tabs.firstIndex(where:{ $0.id == id }) { target.select(index) }
            else { target.select(record.selectedPinnedPage == "sftp" ? 1 : 0) }
            target.suspendsRestoredActivation = false
            if record.fullScreen == true, existing == nil {
                fullScreenQueue.append(record.id)
            }
            if activateLocal,target.tabs.indices.contains(target.selTab) {
                // Local processes cannot cause password/Touch ID cascades.
                let tab = target.tabs[target.selTab]
                let leaves = (tab as? WsTab)?.collaboration?.view.isHidden == false ? [] : (tab as? WsTab)?.ws.leavesList ?? [tab]
                for leaf in leaves where leaf.restorationSource?.kind == .local { leaf.activateRestoredSession() }
            }
            if !failed.tabs.isEmpty {
                if !failed.tabs.contains(where:{ $0.id == failed.selectedTabID }) { failed.selectedTabID = nil }
                unresolved.append(failed)
            }
        }
        return unresolved
    }
    private func updateBanner() {
        guard let app else { return }
        let waiting=app.mainWindows.map { ($0,SessionRestoration.pendingLeaves(in:$0)) }
        let state=pending.flatMap { $0.tabs.map { $0.id.uuidString } }.joined(separator:",")+"/"+waiting.map { $0.0.sessionLayoutID.uuidString+":"+$0.1.map { $0.wsLeafId.uuidString }.joined(separator:",") }.joined(separator:";")
        guard state != bannerState else { return }; bannerState=state
        guard pendingTabCount > 0,let window = app.mainWindows.first else {
            for (window,leaves) in waiting {
                guard !leaves.isEmpty else { window.setRecoveryBanner(nil); continue }
                let message = leaves.count == 1 ? L("1 个恢复会话待连接") : String(format:L("%d 个恢复会话待连接"),leaves.count)
                let banner = SessionRecoveryBar.pending(message:message, count:leaves.count) { [weak self,weak window] in
                    guard let window else { return }
                    if SessionRestoration.connectAllWithoutInteraction(in:window) == 0 { terminalInputFeedback(L("其他会话需要单独认证或启动"),in:window.content) }
                    self?.updateBanner()
                }
                window.setRecoveryBanner(banner)
            }
            return
        }
        let message = pendingTabCount == 1 ? L("Harbor 上次异常退出 · 是否恢复之前的 1 个标签页与分屏布局？")
            : String(format:L("Harbor 上次异常退出 · 是否恢复之前的 %d 个标签页与分屏布局？"),pendingTabCount)
        for (other,_) in waiting where other !== window { other.setRecoveryBanner(nil) }
        window.showCrashRecovery(message:message,
            recover:{ [weak self] in self?.recover() },
            ignore:{ [weak self] in self?.ignore() })
    }
}

final class SessionRecoveryBar: TabNoticeBar {
    enum Kind { case crash, pending }
    let kind: Kind
    private let label = NSTextField(labelWithString:"")
    private var hasEntered = false
    private let primary: FocusVisibleButton
    private let performPrimary: () -> Void
    private let ignore: (() -> Void)?

    static func pending(message:String, count:Int, connect:@escaping () -> Void) -> SessionRecoveryBar {
        let bar = SessionRecoveryBar(kind:.pending, message:message, primaryTitle:L("全部连接") + " (\(count))", action:connect)
        bar.setAccessibilityIdentifier("session-restore-status")
        bar.primary.setAccessibilityIdentifier("session-restore-connect-all")
        bar.primary.toolTip = L("仅自动连接无需交互认证的会话，其他会话请单独连接或启动。")
        return bar
    }

    convenience init(message:String, recover:@escaping () -> Void, ignore:@escaping () -> Void) {
        self.init(kind:.crash, message:message, primaryTitle:L("恢复上次会话"), action:recover, ignore:ignore)
        setAccessibilityIdentifier("session-recovery-banner")
        primary.setAccessibilityIdentifier("session-recover")
    }

    private init(kind:Kind, message:String, primaryTitle:String, action:@escaping () -> Void, ignore:(() -> Void)? = nil) {
        self.kind = kind
        switch kind {
        case .crash: primary = HBtn(primaryTitle,style:.primary,sm:true,icon:"refresh")
        case .pending: primary = TBtn(primaryTitle)
        }
        performPrimary = action
        self.ignore = ignore
        super.init(frame:.zero)
        wantsLayer = true
        let line = NSView()
        line.wantsLayer = true
        updateMessage(message)
        let icon: NSView
        switch kind {
        case .crash:
            layer?.hbBgResolver = {
                ControlColorMotion.interpolate(Theme.c("card").color,Theme.amber.color,fraction:0.14,space:.sRGB).cgColor
            }
            line.layer?.hbBgResolver = {
                ControlColorMotion.interpolate(Theme.line.color,Theme.amber.color,fraction:0.42,space:.sRGB).cgColor
            }
            label.hbText = "text"
            let tile = NSView()
            tile.wantsLayer = true; tile.layer?.cornerRadius = 7
            let glyph = NSImageView(image:hbIcon("info",size:14,tint:Theme.dyn("amber")))
            glyph.frame = NSRect(x:5,y:5,width:14,height:14)
            tile.addSubview(glyph)
            tile.layer?.hbBgResolver = { [weak glyph] in
                glyph?.needsDisplay = true
                return Theme.amber.withAlpha(0.22).color.cgColor
            }
            NSLayoutConstraint.activate([tile.widthAnchor.constraint(equalToConstant:24),tile.heightAnchor.constraint(equalToConstant:24)])
            icon = tile
        case .pending:
            layer?.hbBgResolver = { Theme.RGBA(0x131c2b).color.blended(withFraction:0.16, of:Theme.blue.color)?.cgColor }
            line.layer?.hbBgResolver = { Theme.RGBA(0x1f2e45).color.blended(withFraction:0.36, of:Theme.blue.color)?.cgColor }
            let ink = Theme.RGBA(0xcfe4ff).color
            label.textColor = ink
            icon = NSImageView(image:hbIcon("clock",size:14,tint:ink))
        }
        primary.target = self
        primary.action = #selector(runPrimary)
        var actions = [primary]
        if ignore != nil {
            let dismiss = HBtn(L("忽略"),style:.gray,sm:true)
            dismiss.target = self
            dismiss.action = #selector(runIgnore)
            dismiss.setAccessibilityIdentifier("session-recovery-ignore")
            actions.append(dismiss)
        }
        installRow(message:label, icon:icon, trailing:actions, line:line, style:kind == .crash ? .crashWarning : .standard)
    }
    required init?(coder:NSCoder) { nil }
    func updateMessage(_ message:String) {
        label.stringValue = message
        label.toolTip = message
    }
    func enterIfVisible() {
        guard kind == .crash, !hasEntered, window?.isVisible == true, !isHiddenOrHasHiddenAncestor else { return }
        hasEntered = true
        ViewEntrance.show(self,duration:0.2,offset:8,fromOpacity:0)
    }
    @objc private func runPrimary() { performPrimary() }
    @objc private func runIgnore() { ignore?() }
}
