import AppKit
import CHarbor
import HarborKit

private final class FileDropOverlay:NSView {
    private let left = NSView(),right = NSView()
    private let leftText = NSTextField(wrappingLabelWithString:"")
    private let rightText = NSTextField(wrappingLabelWithString:"")
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    init() {
        super.init(frame:.zero); wantsLayer = true
        layer?.hbBgResolver = { Theme.c("content").color.withAlphaComponent(0.84).cgColor }
        for (panel,label) in [(left,leftText),(right,rightText)] {
            panel.wantsLayer = true; panel.layer?.cornerRadius = 12; panel.layer?.borderWidth = 2
            label.font = .systemFont(ofSize:13,weight:.medium); label.hbText = "text"; label.alignment = .center
            addSubview(panel); label.translatesAutoresizingMaskIntoConstraints = false; panel.addSubview(label)
            NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo:panel.leadingAnchor,constant:16),
                label.trailingAnchor.constraint(equalTo:panel.trailingAnchor,constant:-16),label.centerYAnchor.constraint(equalTo:panel.centerYAnchor)])
        }
        setAccessibilityIdentifier("ssh-file-drop-overlay")
    }
    required init?(coder:NSCoder) { nil }
    override func layout() {
        super.layout(); let frame = bounds.insetBy(dx:14,dy:14)
        if right.isHidden { left.frame = frame }
        else {
            let divider = bounds.minX + bounds.width * FileDropConfiguration.uploadFraction
            left.frame = NSRect(x:frame.minX,y:frame.minY,width:max(0,divider-5-frame.minX),height:frame.height)
            right.frame = NSRect(x:divider+5,y:frame.minY,width:max(0,frame.maxX-divider-5),height:frame.height)
        }
    }
    func update(config:FileDropConfiguration,action:FileDropConfiguration.Action,directory:String,files:String) {
        right.isHidden = config.mode != .zones
        leftText.stringValue = (config.mode == .zones || action == .upload ? L("上传到远端目录")+"\n"+directory : L("仅插入文件名"))+"\n\n"+files
        rightText.stringValue = action == .localPath ? L("插入本地完整路径") : L("仅插入文件名")
        rightText.toolTip = action == .localPath ? nil : L("按住 ⌥ 插入本地完整路径")
        let activeLeft = config.mode != .zones || action == .upload
        for (panel,active) in [(left,activeLeft),(right,!activeLeft)] {
            panel.layer?.hbBorder = active ? "blue" : "line"
            panel.layer?.hbBgResolver = { Theme.c(active ? "blue" : "subtle").color.withAlphaComponent(active ? 0.14 : 0.8).cgColor }
        }
        needsLayout = true
    }
}

final class SSHFileDropController {
    private weak var leaf:SSHTab?
    private var overlay:FileDropOverlay?
    private var config = FileDropConfiguration()
    private var files = ""
    private(set) var job:SessionUploadJob?
    private(set) var progressPill:NSView?
    private var progressLabel:NSTextField?
    private var progress:NSProgressIndicator?
    private var cancelButton:HBtn?,insertButton:HBtn?
    private var inputIdentity:UUID?
    private var inputGeneration:UInt64?
    private var handledCompletion = false
    init(leaf:SSHTab) { self.leaf = leaf }
    func hover(_ urls:[URL],point:NSPoint,option:Bool) -> Bool {
        guard let leaf,let term = leaf.term,!term.isHiddenOrHasHiddenAncestor,leaf.session?.alive == true else { exit(); return false }
        if overlay == nil {
            config = .init(setting:Vault.shared.setting)
            files = urls.prefix(3).map { url in
                let values = try? url.resourceValues(forKeys:[.fileSizeKey,.isDirectoryKey])
                let size = values?.isDirectory == true ? L("文件夹") : ByteCountFormatter.string(fromByteCount:Int64(values?.fileSize ?? 0),countStyle:.file)
                return url.lastPathComponent+" · "+size
            }.joined(separator:"\n")
            if urls.count > 3 { files += "\n"+String(format:L("共 %d 项"),urls.count) }
            let overlay = FileDropOverlay(); overlay.translatesAutoresizingMaskIntoConstraints = false; term.addSubview(overlay)
            NSLayoutConstraint.activate([overlay.leadingAnchor.constraint(equalTo:term.leadingAnchor),overlay.trailingAnchor.constraint(equalTo:term.trailingAnchor),overlay.topAnchor.constraint(equalTo:term.topAnchor),overlay.bottomAnchor.constraint(equalTo:term.bottomAnchor)])
            self.overlay = overlay
        }
        let action = config.action(relativeX:Double(point.x/max(term.bounds.width,1)),option:option)
        overlay?.update(config:config,action:action,directory:leaf.session?.currentDirectory ?? "~",files:files)
        return true
    }
    func exit() { overlay?.removeFromSuperview(); overlay = nil }
    @discardableResult func drop(_ urls:[URL],point:NSPoint,option:Bool) -> Bool {
        guard hover(urls,point:point,option:option),let leaf,let term = leaf.term else { return false }
        let action = config.action(relativeX:Double(point.x/max(term.bounds.width,1)),option:option)
        exit()
        if action != .upload {
            guard let text = TerminalFileDrop.text(paths:urls.map { action == .filename ? $0.lastPathComponent : $0.path }) else { return false }
            term.pasteDroppedText(text); return true
        }
        guard job?.finished != false else { terminalInputFeedback(L("上传正在进行，请等待或取消当前任务"),in:leaf.view); return false }
        let endpoint = leaf.conn.verifiedEndpointIdentity
        guard !endpoint.isEmpty else { terminalInputFeedback(L("原连接已变化，未上传文件"),in:leaf.view); return false }
        job?.dispose(); progressPill?.removeFromSuperview()
        let job = SessionUploadJob(target:.init(hostID:leaf.conn.hostId,quickTarget:leaf.conn.quickTarget,endpoint:endpoint),urls:urls,
            directory:leaf.session?.currentDirectory,window:leaf.view.window)
        self.job = job; inputIdentity = leaf.session?.inputIdentity; handledCompletion = false
        inputGeneration = config.automaticPaths && hb_session_input_empty(leaf.session?.sess)
            ? hb_session_input_generation(leaf.session?.sess) : nil
        installProgress(in:leaf.view)
        job.onChange = { [weak self] in self?.refresh() }; job.start(); return true
    }
    private func installProgress(in view:NSView) {
        let label = vWrappedLabel("",font:.systemFont(ofSize:11.5),token:"text")
        label.maximumNumberOfLines = 2; label.lineBreakMode = .byTruncatingMiddle
        let progress = NSProgressIndicator(); progress.style = .bar; progress.isIndeterminate = true; progress.startAnimation(nil)
        let cancel = HBtn(L("取消"),style:.gray,sm:true)
        cancel.onTap = { [weak self] in
            guard let self else { return }
            if self.job?.finished == true { self.clearProgress() } else { self.job?.cancel() }
        }
        let insert = HBtn(L("插入远端路径"),style:.primary,sm:true); insert.isHidden = true
        insert.onTap = { [weak self] in self?.insertPaths(automatic:false) }
        insert.setAccessibilityIdentifier("ssh-upload-insert-paths"); cancel.setAccessibilityIdentifier("ssh-upload-cancel")
        let row = NSStackView(views:[label,insert,cancel]); row.spacing = 8
        let stack = NSStackView(views:[row,progress]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
        stack.edgeInsets = .init(top:10,left:12,bottom:10,right:12); stack.wantsLayer = true; stack.layer?.hbBg = "subtle"; stack.layer?.cornerRadius = 10
        stack.setAccessibilityIdentifier("session-transfer-progress"); stack.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:12),stack.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-12),stack.bottomAnchor.constraint(equalTo:view.bottomAnchor,constant:-12),
            row.widthAnchor.constraint(equalTo:stack.widthAnchor,constant:-24),progress.widthAnchor.constraint(equalTo:row.widthAnchor),progress.heightAnchor.constraint(equalToConstant:4)])
        progressPill = stack; progressLabel = label; self.progress = progress; cancelButton = cancel; insertButton = insert
    }
    private func refresh() {
        guard let job else { return }
        if job.finished {
            progress?.stopAnimation(nil); progress?.isIndeterminate = false; progress?.doubleValue = job.state == .done ? 100 : 0
            progressLabel?.stringValue = job.state == .done ? String(format:L("已上传 %d 项至 %@"),job.paths.count,job.resolvedDirectory ?? "~") : job.state == .cancelled ? L("上传已取消") : (job.error ?? L("文件传输失败"))
            cancelButton?.titleText = L("关闭"); insertButton?.isHidden = job.paths.isEmpty
            if !handledCompletion {
                handledCompletion = true
                if job.state == .done { insertPaths(automatic:true) }
            }
        } else {
            let bytes = ByteCountFormatter.string(fromByteCount:Int64(clamping:job.done),countStyle:.file)
            progressLabel?.stringValue = job.state == .connecting ? L("正在连接文件传输…") : String(format:L("正在上传至 %@ · %@"),job.resolvedDirectory ?? "~",bytes)
            if job.total > 0 { progress?.isIndeterminate = false; progress?.doubleValue = Double(job.done)/Double(job.total)*100 }
        }
    }
    func insertPaths(automatic:Bool) {
        guard let leaf,let job,!job.paths.isEmpty,leaf.session?.inputIdentity == inputIdentity,
              leaf.conn.verifiedEndpointIdentity == job.target.endpoint,let session = leaf.session else {
            if !automatic,let leaf { terminalInputFeedback(L("终端正忙或连接已变化，请稍后插入路径"),in:leaf.view) }; return
        }
        if automatic {
            guard let inputGeneration, FileDropConfiguration(setting:Vault.shared.setting).automaticPaths,
                  hb_session_input_generation(session.sess) == inputGeneration,
                  hb_session_input_empty(session.sess) else { return }
        } else {
            guard let prefix = hb_session_input_prefix(session.sess) else {
                terminalInputFeedback(L("终端正忙或连接已变化，请稍后插入路径"),in:leaf.view)
                return
            }
            free(prefix)
        }
        guard let text = TerminalFileDrop.text(paths:job.paths) else { return }
        leaf.term?.pasteDroppedText(text,focus:!automatic,mirror:!automatic)
    }
    private func clearProgress() {
        job?.dispose(); job = nil; progressPill?.removeFromSuperview(); progressPill = nil
        progressLabel = nil; progress = nil; cancelButton = nil; insertButton = nil
    }
    func invalidate() { exit(); clearProgress() }
    deinit { invalidate() }
}
