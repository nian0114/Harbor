import AppKit
import HarborKit

private final class RunDecisionPicker:NSPopUpButton {
    var changed:(()->Void)?
    init() { super.init(frame:.zero,pullsDown:false);target=self;action=#selector(selected) }
    required init?(coder:NSCoder) { nil }
    @objc private func selected() { changed?() }
}

/// Displays the actual board, never design/demo results. Owner actions do not
/// start a CLI, supply member votes or authorize input into an unknown PTY.
final class CollaborationRunControls {
    let view=VFlippedStack()
    private let board:CollaborationBoard,workID:UUID,active:()->Bool,changed:()->Void
    private let status=vWrappedLabel("",font:.systemFont(ofSize:12),token:"text2")
    private let decide=HBtn(L("人工判定…"),style:.gray),invite=HBtn(L("邀请按需成员…"),style:.gray),history=HBtn(L("人工操作记录…"),style:.gray)
    init(board:CollaborationBoard,workID:UUID,active:@escaping ()->Bool,changed:@escaping ()->Void) {
        self.board=board;self.workID=workID;self.active=active;self.changed=changed
        view.orientation = .vertical;view.alignment = .leading;view.spacing=6
        status.setAccessibilityIdentifier("collaboration-run-status");decide.setAccessibilityIdentifier("collaboration-run-decision")
        invite.setAccessibilityIdentifier("collaboration-run-invite");history.setAccessibilityIdentifier("collaboration-run-history")
        for child in [status,decide,invite,history] {
            view.addArrangedSubview(child);child.translatesAutoresizingMaskIntoConstraints=false;child.widthAnchor.constraint(equalTo:view.widthAnchor).isActive=true
            if child is NSButton { child.heightAnchor.constraint(equalToConstant:28).isActive=true }
        }
        decide.onTap={ [weak self] in self?.presentDecision(inviting:false) };invite.onTap={ [weak self] in self?.presentDecision(inviting:true) }
        history.onTap={ [weak self] in self?.presentHistory() };update()
    }
    func update() {
        let snapshot=board.snapshot
        guard let work=snapshot.engine.graph.work(workID),let run=snapshot.engine.runs[workID],active() else {
            decide.isEnabled=false;invite.isEnabled=false;history.isEnabled=false;return
        }
        var text=String(format:L("运行状态：%@ · 第 %d 轮"),run.phase.localizedTitle,run.round)
        if let reason=run.humanReason { text += "\n"+reason.localizedTitle }
        if run.manualIntervention { text += "\n"+L("已请求按需介入；等待可用成员参与") }
        if status.stringValue != text { status.stringValue=text }
        decide.isEnabled=run.phase != .passed;invite.isHidden=work.kind != .review
        invite.isEnabled=run.phase != .passed && run.humanReason != .blocker &&
            !run.manualIntervention && work.assignments.contains { $0.duty == .onDemand }
        history.isEnabled=snapshot.ownerActions?.contains { $0.workID==workID } ?? false
    }
    private func presentDecision(inviting:Bool) {
        guard active(),let window=view.window as? MainWindow else { return }
        let snapshot=board.snapshot
        guard let work=snapshot.engine.graph.work(workID),let run=snapshot.engine.runs[workID],run.phase != .passed else { return }
        let modal=HModal(title:inviting ? L("邀请按需成员") : L("人工判定"),width:560),requestID=UUID()
        modal.addBody(vWrappedLabel(work.name,font:.systemFont(ofSize:14,weight:.semibold),token:"text"))
        if run.humanReason == .blocker {
            let evidence = (run.results + run.verdicts).filter(\.blocker).map { result in
                let member = snapshot.engine.graph.members.first { $0.id == result.memberID }
                let message = snapshot.messages.first {
                    $0.id == result.messageID && $0.workID == work.id && $0.round == run.round &&
                        $0.sender == result.memberID && !$0.stale
                }
                let header = [member?.name ?? result.memberID.uuidString, message?.summary].compactMap { $0 }
                return ([header.joined(separator:" · ")] + result.evidence).joined(separator:"\n")
            }
            let text = NSTextView(), scroll = NSScrollView()
            text.isEditable=false; text.isRichText=false
            text.font = .systemFont(ofSize:12); text.textColor=Theme.dyn("text"); text.backgroundColor=Theme.dyn("inputBg")
            text.isHorizontallyResizable=false; text.isVerticallyResizable=true
            text.textContainer?.widthTracksTextView=true; text.autoresizingMask=[.width]
            text.frame = .init(x:0,y:0,width:500,height:88)
            text.setAccessibilityIdentifier("collaboration-blocker-evidence")
            text.string=evidence.joined(separator:"\n\n")
            scroll.documentView=text; scroll.hasVerticalScroller=true; scroll.scrollerStyle = .overlay
            scroll.verticalScroller=CollaborationScroller(); scroll.heightAnchor.constraint(equalToConstant:88).isActive=true
            modal.addBody(vWrappedLabel(CollaborationEngine.HumanReason.blocker.localizedTitle,font:.systemFont(ofSize:12),token:"text2"))
            modal.addBody(scroll)
        }
        modal.addBody(vWrappedLabel(L("人工操作会更新工作状态并保留原因；不会代替成员提交结果或向终端输入。"),font:.systemFont(ofSize:12),token:"text2"))
        let choice=RunDecisionPicker();choice.addItems(withTitles:[L("通过当前工作"),L("退回指定工作")]);choice.setAccessibilityIdentifier("collaboration-decision-kind")
        let targets=snapshot.engine.graph.works,target=RunDecisionPicker()
        let numbered=Set(targets.map(\.name)).count != targets.count
        for (index,item) in targets.enumerated() {
            target.addItem(withTitle:numbered ? "\(index+1). \(item.name)" : item.name)
            target.lastItem?.representedObject=item.id
        }
        target.setAccessibilityIdentifier("collaboration-decision-target")
        target.selectItem(at:targets.firstIndex { $0.id==work.reworkTarget } ?? 0)
        let targetRow=formLabeledGroup(L("退回工作"),input:formField(target));targetRow.isHidden=true
        if !inviting { modal.addBody(formField(choice));modal.addBody(targetRow) }
        let share=NSButton(checkboxWithTitle:L("向本轮返工成员共享原因（可能发送给模型）"),target:nil,action:nil)
        share.setAccessibilityIdentifier("collaboration-share-repair")
        share.isHidden=true
        target.changed={ [weak share] in share?.state = .off }
        choice.changed={ [weak modal,weak targetRow,weak choice,weak share] in
            let hidden=choice?.indexOfSelectedItem != 1
            targetRow?.isHidden=hidden
            share?.isHidden=hidden
            share?.state = .off
            modal?.refitToContent()
        }
        let reason=NSTextView(),scroll=NSScrollView();reason.isRichText=false;FormEditorTypography.apply(to:reason);reason.textColor=Theme.dyn("text");reason.backgroundColor=Theme.dyn("inputBg")
        reason.setAccessibilityIdentifier("collaboration-decision-reason");reason.textContainer?.widthTracksTextView=true
        reason.isHorizontallyResizable=false;reason.isVerticallyResizable=true;reason.autoresizingMask=[.width];reason.frame = .init(x:0,y:0,width:500,height:90)
        scroll.documentView=reason;scroll.hasVerticalScroller=true;scroll.scrollerStyle = .overlay;scroll.verticalScroller=CollaborationScroller();scroll.heightAnchor.constraint(equalToConstant:90).isActive=true
        modal.addBody(formLabeledGroup(L("判定或邀请原因（必填）"),input:scroll))
        if !inviting { modal.addBody(share) }
        let errorLabel=vWrappedLabel("",font:.systemFont(ofSize:12),token:"red");modal.addBody(errorLabel)
        modal.addFootBtn(L("取消"),accept:false);modal.addFootBtn(L("应用"),style:.primary,accept:true,id:"collaboration-decision-apply")
        modal.permitsDismissal={ [weak self,weak modal] accepted in
            guard accepted else { return true }
            guard let self,self.active() else { errorLabel.stringValue=L("工作或运行状态已变化，请关闭后重新判定。");modal?.refitToContent();return false }
            guard !reason.string.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,reason.string.utf8.count<=4096 else {
                errorLabel.stringValue=L("请填写原因，最多 4096 字节。");modal?.refitToContent();return false
            }
            do {
                let repair = !inviting && choice.indexOfSelectedItem==1
                let selected = repair ? target.selectedItem?.representedObject as? UUID : nil
                let recipient = selected.flatMap { snapshot.engine.graph.work($0) }
                _=try self.board.workAction(id:requestID,kind:inviting ? .invite : repair ? .repair : .approve,work:work,run:run,
                                           target:selected,reason:reason.string,shareWith:share.state == .on ? recipient : nil,at:Date())
                self.update();self.changed();return true
            } catch CollaborationError.staleRound { errorLabel.stringValue=L("工作或运行状态已变化，请关闭后重新判定。") }
            catch { errorLabel.stringValue=L("操作未保存，请检查原因、目标与本地存储后重试。") }
            modal?.refitToContent();return false
        }
        modal.present(kind:"collaboration-owner-decision",in:window) { [weak self] _ in reason.string="";self?.update() }
    }
    private func presentHistory() {
        guard active(),let window=view.window as? MainWindow else { return }
        let records=(board.snapshot.ownerActions ?? []).filter { $0.workID==workID }
        let modal=HModal(title:L("人工操作记录"),width:620),text=NSTextView(),scroll=NSScrollView()
        let date=DateFormatter();date.dateStyle = .medium;date.timeStyle = .medium
        text.isEditable=false;text.isRichText=false;text.font = .systemFont(ofSize:12);text.textColor=Theme.dyn("text");text.backgroundColor=Theme.dyn("inputBg")
        text.isHorizontallyResizable=false;text.isVerticallyResizable=true;text.textContainer?.widthTracksTextView=true;text.autoresizingMask=[.width];text.frame = .init(x:0,y:0,width:560,height:280)
        text.setAccessibilityIdentifier("collaboration-owner-history")
        text.string=records.suffix(50).reversed().map { action in
            let header=String(format:L("%@ · %@ · 第 %d 轮"),date.string(from:action.createdAt),action.kind.localizedTitle,action.round)
            let shared=action.sharedWithRepairTeam == true ? " · "+L("已授权共享返工原因") : ""
            return header+shared+"\n"+action.workName+(action.targetName.map { " → "+$0 } ?? "")+"\n"+action.reason
        }.joined(separator:"\n\n")
        scroll.documentView=text;scroll.hasVerticalScroller=true;scroll.scrollerStyle = .overlay;scroll.verticalScroller=CollaborationScroller();scroll.heightAnchor.constraint(equalToConstant:280).isActive=true
        modal.addBody(vWrappedLabel(String(format:L("显示最近 %d 条人工操作（共 %d 条）"),min(50,records.count),records.count),font:.systemFont(ofSize:12),token:"text2"));modal.addBody(scroll)
        modal.addFootBtn(L("关闭"),accept:false);modal.present(kind:"collaboration-owner-history",in:window) { _ in }
    }
}
