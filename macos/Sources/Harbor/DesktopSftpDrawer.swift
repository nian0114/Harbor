import AppKit
import CHarbor
import HarborKit

final class DesktopSftpDrawer:NSView {
    let browser:SftpView
    private var disposed = false
    let target:SessionUploadJob.Target
    private let directoryField = NSTextField()
    private let downloadLabel = NSTextField(wrappingLabelWithString:"")
    private let saveDirectory:(String)->Bool
    private(set) var downloadDirectory:URL
    var onClose:(()->Void)?
    init(target:SessionUploadJob.Target,directory:String,downloadDirectory:URL? = nil,notifications:NotifyCenter? = nil,saveDirectory:@escaping (String)->Bool) {
        self.target = target; self.saveDirectory = saveDirectory
        browser = SftpView(notifications:notifications,singleRemote:true,transient:true)
        self.downloadDirectory = downloadDirectory ?? FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser
        super.init(frame:.zero)
        wantsLayer = true; layer?.hbBg = "content"; layer?.borderWidth = 1; layer?.hbBorder = "line"
        setAccessibilityIdentifier("desktop-sftp-drawer")
        let title = vWrappedLabel(L("远端桌面文件"),font:.systemFont(ofSize:13,weight:.semibold),token:"text")
        let close = HBtn(L("关闭"),style:.gray,sm:true); close.onTap = { [weak self] in self?.onClose?() }
        let header = NSStackView(views:[title,NSView(),close]); header.spacing = 10
        directoryField.stringValue = directory; directoryField.setAccessibilityIdentifier("desktop-files-directory")
        directoryField.placeholderString = "~/Desktop"
        directoryField.lineBreakMode = .byTruncatingMiddle
        directoryField.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        directoryField.target = self; directoryField.action = #selector(go)
        let go = HBtn(L("前往"),style:.gray,sm:true); go.onTap = { [weak self] in self?.navigate() }
        let save = HBtn(L("保存默认"),style:.gray,sm:true); save.setAccessibilityIdentifier("desktop-files-save-default"); save.onTap = { [weak self] in self?.save() }
        let path = NSStackView(views:[directoryField,go,save]); path.spacing = 8
        let download = HBtn(L("下载选中项"),style:.primary,sm:true)
        download.setAccessibilityIdentifier("desktop-files-download")
        download.onTap = { [weak self] in self?.downloadSelection() }
        let folder = HBtn(L("下载目录…"),style:.gray,sm:true); folder.onTap = { [weak self] in self?.chooseDownloadDirectory() }
        for button in [close,go,save,download,folder] { button.constrainToContent() }
        let actions = NSStackView(views:[download,folder,NSView()]); actions.spacing = 8
        downloadLabel.font = .systemFont(ofSize:11); downloadLabel.hbText = "text3"; updateDownloadLabel()
        let chrome = NSStackView(views:[header,path,actions,downloadLabel]); chrome.orientation = .vertical; chrome.alignment = .leading; chrome.spacing = 9
        chrome.translatesAutoresizingMaskIntoConstraints = false; browser.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chrome); addSubview(browser)
        for row in [header,path,actions] { row.widthAnchor.constraint(equalTo:chrome.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([
            chrome.leadingAnchor.constraint(equalTo:leadingAnchor,constant:14),chrome.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-14),chrome.topAnchor.constraint(equalTo:topAnchor,constant:12),
            downloadLabel.widthAnchor.constraint(equalTo:chrome.widthAnchor),browser.leadingAnchor.constraint(equalTo:leadingAnchor),browser.trailingAnchor.constraint(equalTo:trailingAnchor),browser.topAnchor.constraint(equalTo:chrome.bottomAnchor,constant:12),browser.bottomAnchor.constraint(equalTo:bottomAnchor)])
    }
    required init?(coder:NSCoder) { nil }
    private var remote:SftpPane { browser.panes[1] }
    func connect() {
        guard remote.state == .select,let hostID = target.hostID else { return }
        browser.panes[0].preferredInitialPath = downloadDirectory.path; browser.panes[0].pick(nil)
        remote.expectedEndpointIdentity = target.endpoint
        remote.preferredInitialPath = directoryField.stringValue
        remote.pick(hostID)
    }
    @objc private func go() { navigate() }
    func navigate() {
        let value = directoryField.stringValue
        guard SftpKit.remotePath(value,home:"/") != nil else { browser.toast(L("请输入绝对路径或 ~/ 开头的目录")); return }
        remote.preferredInitialPath = value
        // Reuse the verified session and resolve its account home, without
        // interpreting a shell expression or changing the terminal's CWD.
        guard let fs = remote.fs,remote.state == .browse else { return }
        fs.realpath(nil) { [weak self,weak fs] result in
            guard let self,let fs,self.remote.fs === fs,result.ok,let home = result.path,let path = SftpKit.remotePath(value,home:home) else { return }
            self.remote.browseTo(path,nav:true)
        }
    }
    private func save() {
        let value = directoryField.stringValue
        guard SftpKit.remotePath(value,home:"/") != nil else { browser.toast(L("请输入绝对路径或 ~/ 开头的目录")); return }
        if saveDirectory(value) { browser.toast(L("默认文件目录已保存")); navigate() }
        else { browser.toast(L("无法保存默认文件目录"),kind:.err) }
    }
    func downloadSelection() {
        let entries = remote.selItems()
        guard !entries.isEmpty else { browser.toast(L("请先选择远端文件")); return }
        guard browser.panes[0].state == .browse else { browser.toast(L("下载目录尚未就绪")); return }
        browser.xferEnqueue(sp:remote,items:entries,dp:browser.panes[0])
    }
    private func updateDownloadLabel() { downloadLabel.stringValue = String(format:L("下载至：%@"),downloadDirectory.path) }
    private func chooseDownloadDirectory() {
        guard let window else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.directoryURL = downloadDirectory
        panel.beginSheetModal(for:window) { [weak self] result in
            guard result == .OK,let self,let url = panel.url else { return }
            self.downloadDirectory = url; self.updateDownloadLabel()
            self.browser.panes[0].preferredInitialPath = url.path
            if self.browser.panes[0].fs != nil { self.browser.panes[0].browseTo(url.path,nav:false) }
        }
    }
    func dispose() { guard !disposed else { return }; disposed = true; browser.teardown(recordResults:true) }
    deinit { dispose() }
}

final class DesktopFileTransferController {
    struct Context { let target:SessionUploadJob.Target,directory:String }
    private let surface:()->NSView?
    private let context:()->Context?
    private let unavailable:()->Void
    private let saveDirectory:(String)->Bool
    private let restoreFocus:()->Void
    private var escapeMonitor:Any?
    private(set) var drawer:DesktopSftpDrawer?
    private(set) var job:SessionUploadJob?
    private var pill:NSView?,label:NSTextField?,bar:NSProgressIndicator?,cancel:HBtn?
    init(surface:@escaping ()->NSView?,context:@escaping ()->Context?,unavailable:@escaping ()->Void,saveDirectory:@escaping (String)->Bool,restoreFocus:@escaping ()->Void = {}) {
        self.restoreFocus = restoreFocus
        self.surface = surface; self.context = context; self.unavailable = unavailable; self.saveDirectory = saveDirectory
    }
    @discardableResult func drop(_ urls:[URL]) -> Bool {
        guard let context = context(),let surface = surface() else { invalidate(); unavailable(); return false }
        guard job?.finished != false else { terminalInputFeedback(L("上传正在进行，请等待或取消当前任务"),in:surface); return false }
        job?.dispose(); pill?.removeFromSuperview()
        let job = SessionUploadJob(target:context.target,urls:urls,directory:context.directory,window:surface.window)
        self.job = job
        let label = vWrappedLabel("",font:.systemFont(ofSize:11.5),token:"text")
        label.maximumNumberOfLines = 2
        let cancel = HBtn(L("取消"),style:.gray,sm:true)
        cancel.onTap = { [weak self] in
            if self?.job?.finished == true { self?.pill?.removeFromSuperview(); self?.pill = nil }
            else { self?.job?.cancel() }
        }
        let row = NSStackView(views:[label,NSView(),cancel]); row.spacing = 8
        let bar = NSProgressIndicator(); bar.style = .bar; bar.isIndeterminate = true; bar.startAnimation(nil)
        let pill = NSStackView(views:[row,bar]); pill.orientation = .vertical; pill.alignment = .leading; pill.spacing = 6
        pill.edgeInsets = .init(top:10,left:12,bottom:10,right:12); pill.wantsLayer = true; pill.layer?.hbBg = "subtle"; pill.layer?.cornerRadius = 10
        pill.setAccessibilityIdentifier("session-transfer-progress"); pill.translatesAutoresizingMaskIntoConstraints = false; surface.addSubview(pill)
        NSLayoutConstraint.activate([pill.leadingAnchor.constraint(equalTo:surface.leadingAnchor,constant:12),pill.trailingAnchor.constraint(equalTo:surface.trailingAnchor,constant:-12),pill.bottomAnchor.constraint(equalTo:surface.bottomAnchor,constant:-12),row.widthAnchor.constraint(equalTo:pill.widthAnchor,constant:-24),bar.widthAnchor.constraint(equalTo:row.widthAnchor),bar.heightAnchor.constraint(equalToConstant:4)])
        self.pill = pill; self.label = label; self.bar = bar; self.cancel = cancel
        job.onChange = { [weak self] in self?.refresh() }; job.start(); return true
    }
    private func refresh() {
        guard let job else { return }
        if job.finished {
            if let drawer, drawer.target.hostID == job.target.hostID,
               drawer.target.endpoint == job.target.endpoint, !job.paths.isEmpty {
                drawer.browser.panes[1].refreshAfterTransfer()
            }
            bar?.stopAnimation(nil); bar?.isIndeterminate = false; bar?.doubleValue = job.state == .done ? 100 : 0
            label?.stringValue = job.state == .done ? String(format:L("已上传 %d 项至 %@"),job.paths.count,job.resolvedDirectory ?? "~") : job.state == .cancelled ? L("上传已取消") : (job.error ?? L("文件传输失败"))
            cancel?.titleText = L("关闭")
        } else {
            label?.stringValue = job.state == .connecting ? L("正在连接文件传输…") : String(format:L("正在上传至 %@ · %@"),job.resolvedDirectory ?? "~",ByteCountFormatter.string(fromByteCount:Int64(clamping:job.done),countStyle:.file))
            if job.total > 0 { bar?.isIndeterminate = false; bar?.doubleValue = Double(job.done)/Double(job.total)*100 }
        }
    }
    func showDrawer() {
        guard let context = context(),let surface = surface() else { invalidate(); unavailable(); return }
        if drawer?.target.endpoint != context.target.endpoint || drawer?.target.hostID != context.target.hostID { drawer?.dispose(); drawer?.removeFromSuperview(); drawer = nil }
        let drawer = drawer ?? DesktopSftpDrawer(target:context.target,directory:context.directory,saveDirectory:saveDirectory)
        self.drawer = drawer
        if drawer.superview == nil {
            drawer.translatesAutoresizingMaskIntoConstraints = false; surface.addSubview(drawer)
            let preferred = drawer.widthAnchor.constraint(equalToConstant:620)
            preferred.priority = NSLayoutConstraint.Priority(490)
            NSLayoutConstraint.activate([
                drawer.trailingAnchor.constraint(equalTo:surface.trailingAnchor),
                drawer.topAnchor.constraint(equalTo:surface.topAnchor,constant:48),
                drawer.bottomAnchor.constraint(equalTo:surface.bottomAnchor),
                drawer.widthAnchor.constraint(lessThanOrEqualTo:surface.widthAnchor,multiplier:0.68),
                drawer.widthAnchor.constraint(lessThanOrEqualToConstant:620),preferred
            ])
        }
        drawer.onClose = { [weak self] in self?.hideDrawer() }
        if escapeMonitor == nil {
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
                guard let self,let drawer = self.drawer,drawer.superview != nil,let window = drawer.window,
                      event.window === window,window.attachedSheet == nil,event.keyCode == 53,
                      event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty else { return event }
                if !drawer.browser.dismissMenu() { self.hideDrawer() }
                return nil
            }
        }
        drawer.connect()
    }
    func hideDrawer(restoreFocus:Bool = true) {
        drawer?.removeFromSuperview()
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }
        if restoreFocus { self.restoreFocus() }
    }
    func invalidate() {
        hideDrawer(restoreFocus:false)
        job?.dispose(); job = nil; pill?.removeFromSuperview(); pill = nil
        drawer?.dispose(); drawer?.removeFromSuperview(); drawer = nil
        label = nil; bar = nil; cancel = nil
    }
    deinit { invalidate() }
}
