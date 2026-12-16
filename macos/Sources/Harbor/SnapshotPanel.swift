import AppKit
import HarborKit

@MainActor final class SnapshotPanel: NSObject {
    struct Member {
        let name, directory: String
        let host: String?
        let endpoint: String
        let valid: () -> Bool
        let focus: () -> Void
    }
    let source: Member, targets: [Member]
    let window: NSWindow
    let destination = NSPopUpButton()
    let from = NSTextField(), to = NSTextField()
    let task = NSPopUpButton()
    let tasks: [(String,String)]
    let pasteboard: NSPasteboard
    let mode = NSPopUpButton()
    let delta = NSButton(checkboxWithTitle:L("分块传输（在远端临时运行 Python 3）"),target:nil,action:nil)
    let status: (String) -> Void
    var connections: [SnapshotConnection] = []
    var reassign: ((Int) throws -> Void)?
    var makeStore: () async throws -> SnapshotStore = {
        let directory = Vault.shared.dataDir.appendingPathComponent("workspace-snapshots")
        return try await Task.detached { try SnapshotStore(directory) }.value
    }

    init(source: Member, targets: [Member], window: NSWindow, tasks: [(String,String)], pasteboard: NSPasteboard, status: @escaping (String)->Void) {
        self.source = source
        self.targets = targets
        self.window = window
        self.tasks = tasks
        self.pasteboard = pasteboard
        self.status = status
    }

    func present() {
        guard !targets.isEmpty else { status(L("请先绑定接替成员的终端")); return }
        let dialog = HModal(title:reassign == nil ? L("交接工作区") : L("转交任务"),width:540)
        if reassign != nil, let work=tasks.first {
            dialog.addBody(vWrappedLabel(source.name+" · "+work.0,font:.systemFont(ofSize:13),token:"text"))
        }
        for (i,member) in targets.enumerated() { destination.addItem(withTitle:"\(i+1) · "+member.name) }
        destination.target = self
        destination.action = #selector(selectTarget)
        from.stringValue = source.directory
        mode.addItems(withTitles:[L("独立目录 · 预览差异"),L("共享目录 / NFS"),L("仅任务交接"),L("回滚上次交接")])
        if reassign != nil { mode.removeItem(at:3) }
        mode.setAccessibilityIdentifier("snapshot-mode")
        destination.setAccessibilityIdentifier("snapshot-destination")
        mode.target = self
        mode.action = #selector(updatePaths)
        task.addItem(withTitle:L("不复制任务"))
        for (i,work) in tasks.enumerated() { task.addItem(withTitle:"\(i+1) · "+work.0) }
        selectTarget()
        dialog.addBody(formLabeledGroup(L("接替成员"),input:formField(destination)))
        dialog.addBody(formLabeledGroup(L("交接方式"),input:formField(mode)))
        dialog.addBody(formLabeledGroup(L("复制任务文本"),input:formField(task)))
        dialog.addBody(formLabeledGroup(source.name,input:formField(from)))
        dialog.addBody(formLabeledGroup(L("目标目录"),input:formField(to)))
        if source.host != nil || targets.contains(where:{ $0.host != nil }) {
            dialog.addBody(delta)
        }
        dialog.addBody(vWrappedLabel(L("独立目录需要已存在的绝对路径。请暂停两端写入。快照会在本机保存文件内容。"),font:.systemFont(ofSize:12),token:"text2"))
        dialog.addFootBtn(L("取消"),accept:false)
        dialog.addFootBtn(reassign == nil ? L("继续") : L("转交任务"),style:.primary,accept:true,id:"snapshot-continue")
        dialog.present(kind:"workspace-handoff",in:window) { [self] accepted in
            guard accepted else { return }
            let target = targets[destination.indexOfSelectedItem]
            guard source.valid(), target.valid() else { status(L("连接已断开")); return }
            if mode.indexOfSelectedItem == 1 || mode.indexOfSelectedItem == 2 { finish(target); return }
            Task { await self.prepare(target) }
        }
    }

    private func finish(_ member: Member) {
        guard source.valid(),member.valid() else { status(L("连接已断开")); return }
        do { try reassign?(destination.indexOfSelectedItem) }
        catch { status(L("任务已变化，未转交")); return }
        let index = task.indexOfSelectedItem
        if index > 0 {
            pasteboard.clearContents()
            if !pasteboard.setString(tasks[index-1].1,forType:.string) { status(L("复制失败")) }
        }
        member.focus()
    }

    @objc private func selectTarget() {
        let member = targets[destination.indexOfSelectedItem]
        to.stringValue = member.directory
        mode.selectItem(at:reassign != nil ? 2 : (member.host == source.host && !member.directory.isEmpty && member.directory == source.directory ? 1 : 0))
        updatePaths()
    }
    @objc private func updatePaths() {
        from.isEnabled = [0,3].contains(mode.indexOfSelectedItem)
        to.isEnabled = from.isEnabled
        task.isEnabled = mode.indexOfSelectedItem != 3
        delta.isEnabled = from.isEnabled && (source.host != nil || targets[destination.indexOfSelectedItem].host != nil)
        if mode.indexOfSelectedItem == 2 && !tasks.isEmpty && task.indexOfSelectedItem == 0 { task.selectItem(at:1) }
    }

    private func endpoint(_ member: Member, _ path: String) async throws -> SnapshotEndpoint {
        guard member.valid() else { throw SnapshotFailure.disconnected }
        if let host = member.host {
            let link = SnapshotConnection(host:host,endpoint:member.endpoint,window:window)
            connections.append(link)
            let session = try await link.open()
            let endpoint = try SnapshotEndpoint(root:path,host:host+"#"+member.endpoint,session:session,active:member.valid)
            endpoint.useDelta = delta.isEnabled && delta.state == .on
            return endpoint
        }
        return try SnapshotEndpoint(root:path,active:member.valid)
    }

    func presentRecovery() async {
        let receiver = source
        do {
            let store = try await makeStore()
            let host = receiver.host.map { $0+"#"+receiver.endpoint } ?? ""
            let records = try SnapshotHandoff.recoveries(store:store,host:host)
            guard receiver.valid() else { throw SnapshotFailure.disconnected }
            guard !records.isEmpty else { status(L("没有可恢复的交接记录")); return }
            let dialog = HModal(title:L("恢复工作区"),width:540)
            destination.setAccessibilityIdentifier("snapshot-history")
            for (index,record) in records.enumerated() {
                let time = record.date.formatted(date:.numeric,time:.standard)
                destination.addItem(withTitle:"\(index+1) · "+time+" · "+record.origin+" → "+record.root)
            }
            dialog.addBody(formLabeledGroup(receiver.name,input:formField(destination)))
            dialog.addFootBtn(L("取消"),accept:false)
            dialog.addFootBtn(L("继续"),style:.primary,accept:true,id:"snapshot-continue")
            dialog.present(kind:"workspace-recovery",in:window) { [self] accepted in
                guard accepted, records.indices.contains(destination.indexOfSelectedItem) else { return }
                let record = records[destination.indexOfSelectedItem]
                status(L("正在校验工作区…"))
                Task {
                    do {
                        let target = try await self.endpoint(receiver,record.root)
                        let job = SnapshotHandoff(recovery:record,target:target,store:store)
                        let plan = try await job.preview()
                        guard receiver.valid() else { throw SnapshotFailure.disconnected }
                        self.preview(job,plan,receiver,true)
                    } catch { self.report(error) }
                }
            }
        } catch { report(error) }
    }

    private func prepare(_ member: Member) async {
        status(L("正在校验工作区…"))
        do {
            let store = try await makeStore()
            let left = try await endpoint(source,from.stringValue)
            let right = try await endpoint(member,to.stringValue)
            let job = SnapshotHandoff(source:left,target:right,store:store,sourceName:source.name)
            let undo = mode.indexOfSelectedItem == 3
            let plan = try await job.preview(undo:undo)
            guard source.valid(), member.valid() else { throw SnapshotFailure.disconnected }
            preview(job,plan,member,undo)
        } catch { report(error) }
    }

    private func report(_ error: Error) {
        switch error {
        case SnapshotFailure.changed: status(L("文件已变化，请重新预览"))
        case SnapshotFailure.resumeMismatch: status(L("续传内容不一致，已保留远端断点和目标文件"))
        case SnapshotFailure.unsafePath: status(L("请检查目录、符号链接和重名文件"))
        case SnapshotFailure.conflict: status(L("目录结构冲突，请检查所选文件"))
        case SnapshotFailure.disconnected: status(L("连接已断开"))
        default: status(L("交接未完成，请检查权限、快照和连接"))
        }
    }

    func preview(_ job: SnapshotHandoff,_ original: SnapshotPlan,_ member: Member,_ undo: Bool) {
        let modal = HModal(title:undo ? L("回滚上次交接") : L("工作区差异"),width:640)
        let stack = VFlippedStack()
        stack.orientation = .vertical
        stack.alignment = .leading
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.documentView = stack
        scroll.heightAnchor.constraint(equalToConstant:132).isActive = true
        let review = SnapshotReview(plan:original,store:job.store)
        let paths = original.paths
        for path in paths {
            let conflict = original.conflicts.contains(path)
            let action = conflict ? (original.source[path] == nil ? L("冲突 · 删除目标") : L("冲突 · 使用来源")) : original.merged.contains(path) ? L("合并") :
                original.proposed[path] == nil ? L("删除") : original.target[path] == nil ? L("新增") : L("修改")
            let check = NSButton(checkboxWithTitle:action+"   "+path,target:nil,action:nil)
            check.state = conflict ? .off : .on
            check.isEnabled = !undo
            check.toolTip = path
            review.checks[path] = check
            let inspect = HBtn(L("查看差异"),style:.ghost,sm:true)
            inspect.onTap = { [weak review] in review?.show(path) }
            stack.addArrangedSubview(NSStackView(views:[inspect,check]))
        }
        stack.setFrameSize(stack.fittingSize)
        let origin = job.recovery?.origin ?? source.name
        modal.addBody(vWrappedLabel(origin+"  →  "+member.name+"\n"+job.target.root,font:.systemFont(ofSize:13),token:"text"))
        if let first = paths.first {
            modal.addBody(scroll)
            modal.addBody(review.title)
            modal.addBody(review.controls)
            modal.addBody(review.scroll)
            review.show(first)
        } else { modal.addBody(vWrappedLabel(L("没有文件差异"),font:.systemFont(ofSize:13),token:"text2")) }
        modal.addFootBtn(L("取消"),accept:false)
        modal.addFootBtn(L("应用"),style:.primary,accept:true,id:"snapshot-apply")
        modal.present(kind:"workspace-snapshot",in:window) { [self] accepted in
            guard accepted else { status(""); return }
            status(L("正在应用快照…"))
            Task {
                do {
                    let plan = try review.selection()
                    try await job.apply(plan)
                    self.status(L("工作区已校验"))
                    if !undo { self.finish(member) }
                } catch { self.report(error) }
            }
        }
    }
}
