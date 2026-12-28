import AppKit
import CHarbor
import HarborKit

struct SSHDropPlan {
    let action: FileDropConfiguration.Action
    let primary: FileDropZone
    let alternate: FileDropZone?
    let insertion: String?

    init?(config:FileDropConfiguration, urls:[URL], relativeX:Double, option:Bool, host:String, directory:String?) {
        guard let first = urls.first else { return nil }
        let dual = config.mode == .zones
        action = config.action(relativeX:relativeX,option:option)
        let path = SftpKit.pathJoin(directory ?? "~",first.lastPathComponent)
        let upload = FileDropZone(icon:"folder",title:L("上传到远端目录"),target:"→ " + host + ":" + path,
            hint:dual ? L("通过 SFTP 上传，完成后可插入远端路径") : L("按住 ⌥ 切换操作"))
        // In dual mode Option updates the insertion preview even on the upload side.
        let full = dual && option
        let text = TerminalFileDrop.text(paths:urls.map { full ? $0.path : $0.lastPathComponent })
        if action != .upload && text == nil { return nil }
        insertion = action == .upload ? nil : text
        let insert = FileDropZone(icon:"keyboard",title:full ? L("插入本地完整路径") : L("仅插入文件名"),
            target:text ?? "",hint:dual ? L("不上传文件，按住 ⌥ 插入本地完整路径") : L("按住 ⌥ 切换操作"))
        primary = dual || action == .upload ? upload : insert
        alternate = dual ? insert : nil
    }
}

final class SSHFileDropController {
    private weak var leaf:SSHTab?
    private var overlay:FileDropPreview?
    private var config = FileDropConfiguration()
    private(set) var job:SessionUploadJob?
    private(set) var progressPill:DropTransferPill?
    private var insertButton:HBtn?
    private var inputIdentity:UUID?
    private var inputGeneration:UInt64?
    private var handledCompletion = false
    init(leaf:SSHTab) { self.leaf = leaf }
    private func plan(_ urls:[URL],point:NSPoint,option:Bool) -> SSHDropPlan? {
        guard let leaf,let term = leaf.term,!term.isHiddenOrHasHiddenAncestor,leaf.session?.alive == true else { return nil }
        if overlay == nil { config = .init(setting:Vault.shared.setting) }
        return SSHDropPlan(config:config,urls:urls,relativeX:Double(point.x/max(term.bounds.width,1)),
                           option:option,host:leaf.title,directory:leaf.session?.currentDirectory)
    }
    func hover(_ urls:[URL],point:NSPoint,option:Bool) -> Bool {
        guard let plan = plan(urls,point:point,option:option),let term = leaf?.term else { exit(); return false }
        let preview = overlay ?? FileDropPreview(identifier:"ssh-file-drop-overlay")
        overlay = preview
        preview.show(in:term,urls:urls,detail:plan.alternate == nil ? "SSH" : L("SSH 双区落点"),
                     zone:plan.primary,alternate:plan.alternate,alternateActive:plan.alternate != nil && plan.action != .upload)
        return true
    }
    func exit() { overlay?.dismiss(); overlay = nil }
    @discardableResult func drop(_ urls:[URL],point:NSPoint,option:Bool) -> Bool {
        let decision = plan(urls,point:point,option:option)
        exit()
        guard let decision,let leaf,let term = leaf.term else { return false }
        if let text = decision.insertion { term.pasteDroppedText(text); return true }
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
        let insert = HBtn(L("插入远端路径"),style:.primary,sm:true); insert.isHidden = true
        insert.onTap = { [weak self] in self?.insertPaths(automatic:false) }
        insert.setAccessibilityIdentifier("ssh-upload-insert-paths")
        let pill = DropTransferPill(in:view,extraAction:insert)
        pill.button.setAccessibilityIdentifier("ssh-upload-cancel")
        pill.button.onTap = { [weak self] in
            guard let self else { return }
            if self.job?.finished == true { self.clearProgress() } else { self.job?.cancel() }
        }
        progressPill = pill; insertButton = insert
    }
    private func refresh() {
        guard let job else { return }
        progressPill?.update(upload:job)
        guard job.finished,!handledCompletion else { return }
        handledCompletion = true; insertButton?.isHidden = job.paths.isEmpty
        if job.state == .done { insertPaths(automatic:true) }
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
        insertButton = nil
    }
    func invalidate() { exit(); clearProgress() }
    deinit { invalidate() }
}
