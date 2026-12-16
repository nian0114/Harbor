import AppKit
import CHarbor
import HarborKit

private final class CollaborationSurface:NSView {
    var onCancel:(()->Void)?
    override func cancelOperation(_ sender:Any?) { onCancel?() }
}
private final class CollaborationInspectorStack:NSStackView {
    override var isFlipped:Bool { true }
}
private final class CollaborationEditDelegate:NSObject,NSTextFieldDelegate,NSTextViewDelegate {
    let finish:(String)->Void
    init(_ finish:@escaping (String)->Void) { self.finish=finish }
    func controlTextDidEndEditing(_ notification:Notification) { if let field=notification.object as? NSTextField { finish(field.stringValue) } }
    func textDidEndEditing(_ notification:Notification) { if let text=notification.object as? NSTextView { finish(text.string) } }
}
final class CollaborationScroller:NSScroller {
    override class var isCompatibleWithOverlayScrollers:Bool { true }
    override func drawKnobSlot(in slotRect:NSRect,highlight flag:Bool) {}
    override func drawKnob() {
        let rect=rect(for:.knob),horizontal=bounds.width>bounds.height
        Theme.color("text3").withAlphaComponent(0.45).setFill()
        NSBezierPath(roundedRect:rect.insetBy(dx:horizontal ? 1 : 5,dy:horizontal ? 5 : 1),xRadius:3,yRadius:3).fill()
    }
}

/// Design overlay keeps the original PTYs/views attached beneath it. The board
/// is the durable source; an edit enters Undo only after its write succeeds.
final class CollaborationWorkspace:NSObject {
    typealias Graph=CollaborationGraph
    weak var owner:WsTab?
    let view:NSView
    let board:CollaborationBoard
    let localRuntime:BoardLocalRuntime
    let canvas:CollaborationCanvas
    private var editors:[Graph.Scenario:CollaborationEditor]
    private let scenes=NSSegmentedControl(labels:Graph.Scenario.allCases.map(\.localizedTitle),trackingMode:.selectOne,target:nil,action:nil)
    private let goal=NSTextField(),inspector=NSStackView(),inspectorBody=CollaborationInspectorStack(),inspectorTitle=NSTextField(labelWithString:"")
    private let inspectorScroll=NSScrollView()
    private let members=NSStackView(),poolScroll=CollaborationMemberPool()
    private weak var libraryButton:HBtn?
    let terminalButton=HBtn(L("查看终端"),style:.primary)
    private var selectedWork:UUID?,selectedMember:UUID?,roleMember:UUID?
    private var actions:[ObjectIdentifier:()->Void]=[:],delegates:[NSObject]=[]
    private var roleDrafts:[String:[String:Graph.Assignment]]=[:]
    private var metadataObserver:NSObjectProtocol?
    private var goalDelegate:CollaborationEditDelegate?
    private var runtimeTimer:Timer?,communicationStatus:NSTextField?
    private var runtimeFailure=false,closed=false
    private var sentNotices:[URL:Set<CollaborationBoard.Notice>] = [:]
    private var remoteLinks:[UUID:SSHBoardLink] = [:]
    private weak var remoteToggle:HBtn?
    private weak var remoteCopy:HBtn?
    private weak var remoteClaudeCopy:HBtn?
    private weak var pendingCopy:HBtn?
    private weak var manualTask:HBtn?
    private weak var copyAssignment:HBtn?
    private weak var copyBatch:HBtn?
    var commandPasteboard:NSPasteboard = .general
    private let deliveryMode = NSSegmentedControl(labels:[L("手动投递"),L("自动投递")],trackingMode:.selectOne,target:nil,action:nil)
    private var processDeclarations:[UUID:AgentProcessDeclaration]=[:]
    private var processDeclarationButton:HBtn?
    private var runControls:CollaborationRunControls?,memberPauseButton:HBtn?,memberAvailability:NSTextField?
    private(set) var editor:CollaborationEditor
    private let helperExecutable:URL?
    init(owner:WsTab,directory:URL? = nil,helperExecutable:URL? = nil) throws {
        self.helperExecutable=helperExecutable
        self.owner=owner
        let initial=try Graph.preset(.discussion,id:owner.id,label:{ $0.localizedTitle },prompt:{ $0.defaultPrompt },goal:{ $0.defaultGoal })
        let board=try CollaborationBoard(directory:directory ?? Vault.shared.dataDir.appendingPathComponent("collaboration/"+owner.id.uuidString.lowercased()),initialGraph:initial)
        let edit=try CollaborationEditor(board.snapshot.engine.graph)
        self.board=board; editor=edit; editors=[edit.graph.scenario:edit]
        localRuntime=BoardLocalRuntime(board:board,executable:helperExecutable ?? URL(fileURLWithPath:CommandLine.arguments[0]))
        canvas=CollaborationCanvas(editor:edit); view=CollaborationSurface(frame:.zero)
        super.init(); build()
        canvas.apply={ [weak self] change in self?.change(change) }
        canvas.onSelectWork={ [weak self] id in self?.showWork(id) }
        canvas.onSelectMember={ [weak self] id in self?.showMember(id) }
        canvas.onUndo={ [weak self] redo in self?.history(redo:redo) }
        canvas.onError={ [weak self] _ in self?.feedback() }
        (view as? CollaborationSurface)?.onCancel={ [weak canvas] in canvas?.cancelOperation(nil) }
        metadataObserver=NotificationCenter.default.addObserver(forName:SessionLayoutEvents.notification,object:nil,queue:.main) { [weak self] _ in self?.syncMemberNames() }
        localRuntime.didMutate={ [weak self] in DispatchQueue.main.async { [weak self] in self?.updateCommunicationStatus() } }
        let timer=Timer(timeInterval:0.75,repeats:true) { [weak self] _ in self?.synchronizeLocalRuntime() }
        runtimeTimer=timer; RunLoop.main.add(timer,forMode:.common)
        refresh()
    }
    deinit { runtimeTimer?.invalidate(); stopRemoteLinks(); localRuntime.stop(); if let metadataObserver { NotificationCenter.default.removeObserver(metadataObserver) }; board.close() }
    func close() { closed=true; runtimeTimer?.invalidate(); runtimeTimer=nil; processDeclarations=[:];stopRemoteLinks();localRuntime.stop(); board.close(); view.removeFromSuperview() }
    func showDesign() { view.isHidden=false; view.layoutSubtreeIfNeeded(); canvas.fit(); canvas.updateReturnMotion(); view.window?.makeFirstResponder(canvas) }
    func showTerminal() { view.isHidden=true; canvas.updateReturnMotion(); if let owner { SessionRestoration.activateReopened(owner) }; view.window?.makeFirstResponder(owner?.ws.focusedLeaf?.term) }
    func adoptAgentCandidates(_ candidates:[UUID:Graph.Tool]) {
        guard let owner else { return }
        let sources=owner.ws.leavesList.compactMap { leaf -> (Graph.Binding,String,Graph.Tool,String?)? in
            guard let tool=candidates[leaf.wsLeafId],leaf.session?.alive == true else { return nil }
            return (.init(tabID:owner.id,paneID:leaf.wsLeafId,hostID:(leaf as? SSHTab)?.conn.hostId),owner.ws.isWorkspace ? leaf.title : owner.title,tool,leaf.session?.currentDirectory)
        }
        change { graph in
            for (binding,name,tool,cwd) in sources {
                let id:UUID
                if let existing=graph.members.first(where:{ $0.binding?.paneID == binding.paneID }) { id=existing.id }
                else { var member=Graph.Member(name:name,tool:tool,binding:binding); member.launch.directory=cwd ?? ""; id=member.id; graph.members.append(member) }
                if let target=graph.works.first?.id,graph.work(target)?.assignments.contains(where:{ $0.memberID == id }) == false {
                    let role=graph.work(target)?.assignments.first(where:{ $0.duty == .participant })?.role ?? .discussion
                    try graph.assign(id,to:target)
                    if let index=graph.works.firstIndex(where:{ $0.id == target }),let assignment=graph.works[index].assignments.firstIndex(where:{ $0.memberID == id }) {
                        graph.works[index].assignments[assignment].role=role; graph.works[index].assignments[assignment].prompt=role.defaultPrompt
                    }
                }
            }
        }
    }
    private func button(_ title:String,id:String,action:@escaping ()->Void) -> HBtn {
        let button=HBtn(title,style:.gray); button.setAccessibilityIdentifier(id); button.onTap=action
        button.heightAnchor.constraint(equalToConstant:28).isActive=true; return button
    }
    private func build() {
        view.wantsLayer=true; view.layer?.hbBg="content"; view.setAccessibilityIdentifier("collaboration-design")
        let title=NSTextField(labelWithString:L("Agent 协作")); title.font = .systemFont(ofSize:15,weight:.semibold); title.hbText="text"
        title.lineBreakMode = .byTruncatingTail; title.maximumNumberOfLines = 1
        title.toolTip = L("Agent 协作")
        title.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        scenes.target=self; scenes.action=#selector(sceneChanged); scenes.controlSize = .small; scenes.setAccessibilityIdentifier("collaboration-scenes")
        terminalButton.setAccessibilityIdentifier("collaboration-terminal"); terminalButton.onTap={ [weak self] in self?.showTerminal() }
        terminalButton.constrainToContent()
        deliveryMode.target=self; deliveryMode.action = #selector(deliveryChanged)
        deliveryMode.selectedSegment=board.snapshot.automatic ? 1 : 0
        deliveryMode.controlSize = .small
        deliveryMode.setAccessibilityIdentifier("collaboration-delivery-mode")
        let top=NSStackView(views:[title,NSView(),scenes,deliveryMode,terminalButton]); top.spacing=6
        goal.target=self; goal.action=#selector(goalChanged); goal.setAccessibilityIdentifier("collaboration-goal")
        goalDelegate=CollaborationEditDelegate { [weak self] value in self?.change { $0.goal=value } }; goal.delegate=goalDelegate
        let goalBox=formField(goal,placeholder:L("输入协作目标与约束"))
        let content=NSStackView(views:[canvas,inspector]); content.orientation = .horizontal; content.spacing=0; content.alignment = .top; content.distribution = .fill
        canvas.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        canvas.setContentHuggingPriority(.defaultLow,for:.horizontal)
        inspector.orientation = .vertical; inspector.alignment = .leading; inspector.spacing=0; inspector.wantsLayer=true; inspector.layer?.hbBg="sidebar"
        inspector.widthAnchor.constraint(equalToConstant:320).isActive=true
        inspectorTitle.hbText="text"; inspectorTitle.font = .systemFont(ofSize:14,weight:.semibold); inspectorTitle.lineBreakMode = .byTruncatingTail
        let close=button("×",id:"collaboration-inspector-close") { [weak self] in self?.canvas.select(nil) }
        close.widthAnchor.constraint(equalToConstant:24).isActive=true
        let head=NSStackView(views:[inspectorTitle,NSView(),close]); head.spacing=8
        head.edgeInsets = .init(top:8,left:12,bottom:8,right:12)
        let scroll=inspectorScroll; scroll.drawsBackground=false; scroll.hasVerticalScroller=true; scroll.autohidesScrollers=true; scroll.scrollerStyle = .overlay; scroll.verticalScroller=CollaborationScroller()
        scroll.setAccessibilityIdentifier("collaboration-inspector-scroll")
        inspectorBody.orientation = .vertical; inspectorBody.alignment = .leading; inspectorBody.spacing=10
        inspectorBody.edgeInsets = .init(top:14,left:12,bottom:24,right:12); inspectorBody.translatesAutoresizingMaskIntoConstraints=false
        scroll.documentView=inspectorBody; inspectorBody.widthAnchor.constraint(equalTo:scroll.contentView.widthAnchor).isActive=true
        inspector.addArrangedSubview(head); inspector.addArrangedSubview(scroll)
        [head,scroll].forEach { $0.translatesAutoresizingMaskIntoConstraints=false; $0.widthAnchor.constraint(equalTo:inspector.widthAnchor).isActive=true }
        head.heightAnchor.constraint(equalToConstant:44).isActive=true
        inspector.heightAnchor.constraint(equalTo:content.heightAnchor).isActive=true
        canvas.heightAnchor.constraint(equalTo:content.heightAnchor).isActive=true
        let tools=NSStackView(views:[button("−",id:"collaboration-zoom-out") { [weak self] in self?.canvas.zoom(1/1.15) },button(L("适应画布"),id:"collaboration-fit") { [weak self] in self?.canvas.fit() },button("+",id:"collaboration-zoom-in") { [weak self] in self?.canvas.zoom(1.15) }]); tools.spacing=5
        let editing=NSStackView(views:[button(L("加一步"),id:"collaboration-add") { [weak self] in self?.addWork() },button(L("加下一步"),id:"collaboration-next") { [weak self] in self?.addWork(after:true) },button(L("加并行步"),id:"collaboration-parallel") { [weak self] in self?.addWork(parallel:true) },button("↶",id:"collaboration-undo") { [weak self] in self?.history(redo:false) },button("↷",id:"collaboration-redo") { [weak self] in self?.history(redo:true) },button(L("整理布局"),id:"collaboration-arrange") { [weak self] in self?.change { try $0.arrange() }; self?.canvas.fit() }]); editing.spacing=5
        for (bar,topEdge) in [(tools,true),(editing,false)] {
            let surface=NSVisualEffectView(); surface.material = .sidebar; surface.blendingMode = .withinWindow; surface.state = .active; surface.wantsLayer=true; surface.layer?.cornerRadius=18
            surface.translatesAutoresizingMaskIntoConstraints=false; bar.translatesAutoresizingMaskIntoConstraints=false; surface.addSubview(bar); canvas.addSubview(surface)
            NSLayoutConstraint.activate([bar.leadingAnchor.constraint(equalTo:surface.leadingAnchor,constant:8),bar.trailingAnchor.constraint(equalTo:surface.trailingAnchor,constant:-8),bar.topAnchor.constraint(equalTo:surface.topAnchor,constant:5),bar.bottomAnchor.constraint(equalTo:surface.bottomAnchor,constant:-5),surface.centerXAnchor.constraint(equalTo:canvas.centerXAnchor),topEdge ? surface.topAnchor.constraint(equalTo:canvas.topAnchor,constant:12) : surface.bottomAnchor.constraint(equalTo:canvas.bottomAnchor,constant:-12)])
        }
        members.orientation = .horizontal; members.spacing=8; members.edgeInsets = .init(top:4,left:4,bottom:4,right:4); members.translatesAutoresizingMaskIntoConstraints=false
        poolScroll.drawsBackground=false; poolScroll.hasHorizontalScroller=true; poolScroll.scrollerStyle = .overlay; poolScroll.horizontalScroller=CollaborationScroller(); poolScroll.documentView=members
        members.heightAnchor.constraint(equalTo:poolScroll.contentView.heightAnchor).isActive=true
        members.widthAnchor.constraint(greaterThanOrEqualTo:poolScroll.contentView.widthAnchor).isActive=true
        let add=button(L("新建成员"),id:"collaboration-new-member") { [weak self] in self?.addMember() }
        let library=button(L("成员库"),id:"collaboration-members") { [weak self] in self?.showLibrary() }
        libraryButton=library
        let bottom=NSStackView(views:[add,library,poolScroll]); bottom.spacing=8; bottom.edgeInsets = .init(top:4,left:12,bottom:4,right:12)
        // A permanent horizontal scroller takes height away from the member chips.
        let preferredHeight=bottom.heightAnchor.constraint(equalToConstant:46)
        preferredHeight.priority = .defaultHigh
        for child in [top,goalBox,content,bottom] { child.translatesAutoresizingMaskIntoConstraints=false; view.addSubview(child) }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo:view.topAnchor,constant:8),top.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:14),top.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-14),top.heightAnchor.constraint(equalToConstant:38),
            goalBox.leadingAnchor.constraint(equalTo:top.leadingAnchor),goalBox.trailingAnchor.constraint(equalTo:top.trailingAnchor),goalBox.topAnchor.constraint(equalTo:top.bottomAnchor,constant:6),
            content.topAnchor.constraint(equalTo:goalBox.bottomAnchor,constant:8),content.leadingAnchor.constraint(equalTo:view.leadingAnchor),content.trailingAnchor.constraint(equalTo:view.trailingAnchor),content.bottomAnchor.constraint(equalTo:bottom.topAnchor),
            bottom.leadingAnchor.constraint(equalTo:view.leadingAnchor),bottom.trailingAnchor.constraint(equalTo:view.trailingAnchor),bottom.bottomAnchor.constraint(equalTo:view.bottomAnchor),
            bottom.heightAnchor.constraint(greaterThanOrEqualToConstant:46),preferredHeight])
    }
    private func feedback() { terminalInputFeedback(L("无法应用编排修改，请检查字段或依赖"),in:view) }
    func change(_ body:@escaping (inout Graph)throws->Void) {
        do { try applyGraph(body) }
        catch { feedback() }
    }
    private func applyGraph(_ body:(inout Graph)throws->Void) throws {
            var next=editor.graph; try next.transaction(body)
            // AppKit may finish an unchanged edit while selecting the field
            // again. Rebuilding here would remove its shared field editor.
            guard next != editor.graph else { return }
            try board.updateGraph(next); try editor.edit { $0=next }; syncLaunchConfigurations(); synchronizeLocalRuntime(); refresh()
    }
    private func history(redo:Bool) {
        guard redo ? editor.canRedo : editor.canUndo else { return }
        if redo { editor.redo() } else { editor.undo() }
        do { try board.updateGraph(editor.graph); syncLaunchConfigurations(); synchronizeLocalRuntime(); refresh() }
        catch { if redo { editor.undo() } else { editor.redo() }; feedback() }
    }
    @objc private func sceneChanged() {
        let scene=Graph.Scenario.allCases[scenes.selectedSegment]
        do {
            guard canvas.finishInlineEditing() else { throw CollaborationError.invalidGraph }
            guard board.snapshot.engine.runs.values.allSatisfy({ $0.tickets.isEmpty }) else { throw CollaborationError.invalidGraph }
            let next=try editors[scene] ?? CollaborationEditor(Graph.preset(scene,id:editor.graph.id,label:{ $0.localizedTitle },prompt:{ $0.defaultPrompt },goal:{ $0.defaultGoal }))
            try board.updateGraph(next.graph); editors[editor.graph.scenario]=editor; editor=next; editors[scene]=next; canvas.editor=next
            selectedWork=nil; selectedMember=nil; synchronizeLocalRuntime(); refresh(); fitAfterLayout()
        } catch { scenes.selectedSegment=Graph.Scenario.allCases.firstIndex(of:editor.graph.scenario) ?? 0; feedback() }
    }
    @objc private func goalChanged() { let value=goal.stringValue; change { $0.goal=value } }
    private func refresh() {
        canvas.reconcileSelection()
        goal.stringValue=editor.graph.goal; scenes.selectedSegment=Graph.Scenario.allCases.firstIndex(of:editor.graph.scenario) ?? 0
        for child in members.arrangedSubviews { members.removeArrangedSubview(child); child.removeFromSuperview() }
        for member in editor.graph.members {
            let chip=CollaborationMemberChip(name:member.name,channel:editor.graph.id,member:member.id,bound:member.binding != nil)
            chip.setAccessibilityIdentifier("collaboration-member-"+member.id.uuidString); chip.onTap={ [weak self] in self?.showMember(member.id) }
            if let binding=member.binding {
                chip.onPermissionRequest={ [weak self] in
                    guard let self, self.board.snapshot.availability[member.id]?.input == .permission else { return }
                    self.focusMemberTerminal(member.id,binding)
                }
            }
            members.addArrangedSubview(chip)
        }
        updateMemberChips()
        rebuildInspector(); canvas.needsDisplay=true; canvas.updateReturnMotion()
    }
    private func fitAfterLayout() { DispatchQueue.main.async { [weak self] in self?.view.layoutSubtreeIfNeeded(); self?.canvas.fit() } }
    private func showWork(_ id:UUID?) { selectedWork=id; selectedMember=nil; roleMember=nil; rebuildInspector(reset:true); fitAfterLayout() }
    private func showMember(_ id:UUID) {
        selectedWork=nil; selectedMember=id; rebuildInspector(reset:true); fitAfterLayout()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }; self.view.layoutSubtreeIfNeeded()
            if let chip=self.members.arrangedSubviews.first(where:{ $0.accessibilityIdentifier() == "collaboration-member-"+id.uuidString }) { chip.scrollToVisible(chip.bounds) }
        }
    }
    private func clearInspector() {
        communicationStatus=nil;processDeclarationButton=nil;runControls=nil;memberPauseButton=nil;memberAvailability=nil
        actions=[:]; delegates=[]
        for child in inspectorBody.arrangedSubviews { inspectorBody.removeArrangedSubview(child); child.removeFromSuperview() }
    }
    private func append(_ child:NSView) {
        child.translatesAutoresizingMaskIntoConstraints=false; inspectorBody.addArrangedSubview(child)
        child.widthAnchor.constraint(equalTo:inspectorBody.widthAnchor,constant:-24).isActive=true
    }
    private func caption(_ value:String) { let label=vWrappedLabel(value,font:.systemFont(ofSize:12),token:"text2"); append(label) }
    private func field(_ title:String,value:String,id:String,multiline:Bool = false,commit:@escaping (String)->Void) {
        caption(title)
        let delegate=CollaborationEditDelegate(commit); delegates.append(delegate)
        if multiline {
            let scroll=NSScrollView(),text=NSTextView(); scroll.drawsBackground=false; scroll.hasVerticalScroller=true; scroll.scrollerStyle = .overlay; scroll.verticalScroller=CollaborationScroller()
            text.frame = .init(x:0,y:0,width:280,height:84); text.autoresizingMask=[.width]
            text.isHorizontallyResizable=false; text.isVerticallyResizable=true; text.minSize = .init(width:0,height:84); text.maxSize = .init(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
            text.string=value; FormEditorTypography.apply(to:text); text.delegate=delegate; text.isRichText=false; text.textContainer?.widthTracksTextView=true
            text.textColor=Theme.dyn("text"); text.backgroundColor=Theme.dyn("inputBg"); text.setAccessibilityIdentifier(id); scroll.documentView=text
            scroll.heightAnchor.constraint(equalToConstant:84).isActive=true; append(scroll)
        } else {
            let text=NSTextField(string:value); text.delegate=delegate; text.setAccessibilityIdentifier(id); append(formField(text))
        }
    }
    private func popup(_ title:String,items:[String],index:Int,id:String,choose:@escaping (Int)->Void) {
        caption(title); let popup=NSPopUpButton(); popup.addItems(withTitles:items); popup.selectItem(at:max(0,min(index,items.count-1)))
        popup.target=self; popup.action=#selector(controlAction(_:)); popup.setAccessibilityIdentifier(id)
        actions[ObjectIdentifier(popup)]={ [weak popup] in if let popup { choose(popup.indexOfSelectedItem) } }; append(formField(popup))
    }
    @objc private func controlAction(_ control:NSControl) { actions[ObjectIdentifier(control)]?() }
    private func editWork(_ id:UUID,_ edit:@escaping (inout Graph.Work)throws->Void) { change { graph in if let i=graph.works.firstIndex(where:{ $0.id == id }) { try edit(&graph.works[i]) } } }
    private func rebuildInspector(reset:Bool = false) {
        let origin=reset ? CGPoint.zero : inspectorScroll.contentView.bounds.origin
        clearInspector(); inspector.isHidden = selectedWork == nil && selectedMember == nil
        if let id=selectedWork,let work=editor.graph.work(id) { inspectorTitle.stringValue=work.kind.localizedTitle+" · "+work.name; workFields(work) }
        else if let id=selectedMember,let member=editor.graph.members.first(where:{ $0.id == id }) { inspectorTitle.stringValue=member.name; memberFields(member) }
        else { inspector.isHidden=true }
        if view.window != nil {
            view.layoutSubtreeIfNeeded(); inspectorScroll.contentView.scroll(to:origin); inspectorScroll.reflectScrolledClipView(inspectorScroll.contentView)
        }
    }
    private func workFields(_ work:Graph.Work) {
        let id=work.id
        field(L("工作名称"),value:work.name,id:"collaboration-work-name") { [weak self] value in self?.editWork(id) { $0.name=value } }
        let controls=CollaborationRunControls(board:board,workID:id,active:{ [weak self] in self?.closed==false && self?.selectedWork==id },changed:{ [weak self] in self?.updateCommunicationStatus();self?.canvas.needsDisplay=true })
        runControls=controls;append(controls.view)
        popup(L("处理方式"),items:Graph.WorkKind.allCases.map(\.localizedTitle),index:Graph.WorkKind.allCases.firstIndex(of:work.kind) ?? 0,id:"collaboration-work-kind") { [weak self] index in self?.editWork(id) { w in w.kind=Graph.WorkKind.allCases[index]; if w.kind != .review { for i in w.assignments.indices { w.assignments[i].duty = .participant } } } }
        field(L("工作目标"),value:work.goal,id:"collaboration-work-goal",multiline:true) { [weak self] value in self?.editWork(id) { $0.goal=value } }
        field(L("交付物"),value:work.deliverable,id:"collaboration-deliverable") { [weak self] value in self?.editWork(id) { $0.deliverable=value } }
        field(L("验收条件"),value:work.acceptance,id:"collaboration-acceptance",multiline:true) { [weak self] value in self?.editWork(id) { $0.acceptance=value } }
        for (title,key,value) in [(L("同时执行人数"),"limit",work.concurrency),(L("讨论轮数上限"),"rounds",work.roundLimit),(L("连续失败换人上限"),"retries",work.retryLimit)] {
            field(title,value:String(value),id:"collaboration-work-"+key) { [weak self] value in self?.editWork(id) { work in guard let number=Int(value) else { throw CollaborationError.invalidGraph }; if key == "limit" { work.concurrency=number } else if key == "rounds" { work.roundLimit=number } else { work.retryLimit=number } } }
        }
        popup(L("结论规则"),items:Graph.Policy.allCases.map(\.localizedTitle),index:Graph.Policy.allCases.firstIndex(of:work.policy) ?? 0,id:"collaboration-policy") { [weak self] index in self?.editWork(id) { $0.policy=Graph.Policy.allCases[index] } }
        let eligible=work.assignments.filter { $0.duty == .participant }.compactMap { assignment in editor.graph.members.first { $0.id == assignment.memberID } }
        if work.kind == .discussion {
            popup("Leader",items:[L("不指定")]+eligible.map(\.name),index:eligible.firstIndex(where:{ $0.id == work.leaderID }).map { $0+1 } ?? 0,id:"collaboration-leader") { [weak self] index in self?.editWork(id) { $0.leaderID=index == 0 ? nil : eligible[index-1].id } }
        }
        let targets=editor.graph.works
        popup(L("未通过退回"),items:[L("交人工分派")]+targets.map(\.name),index:targets.firstIndex(where:{ $0.id == work.reworkTarget }).map { $0+1 } ?? 0,id:"collaboration-rework") { [weak self] index in self?.editWork(id) { $0.reworkTarget=index == 0 ? nil : targets[index-1].id } }
        caption(L("参与成员"))
        for assignment in work.assignments {
            let name=editor.graph.members.first { $0.id == assignment.memberID }?.name ?? "?"
            let label=NSTextField(labelWithString:name); label.hbText="text"; label.lineBreakMode = .byTruncatingTail; label.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
            let remove=button("×",id:"collaboration-unassign-"+assignment.memberID.uuidString) { [weak self] in self?.change { try $0.unassign(assignment.memberID,from:id) } }
            let row=NSStackView(views:[label,NSView(),remove]); row.spacing=8
            if work.kind == .review {
                let duty=NSPopUpButton(); duty.addItems(withTitles:[L("检查"),L("按需")]); duty.selectItem(at:assignment.duty == .participant ? 0 : 1); duty.target=self; duty.action=#selector(controlAction(_:))
                actions[ObjectIdentifier(duty)]={ [weak self,weak duty] in guard let duty else { return }; let value:Graph.Duty=duty.indexOfSelectedItem == 0 ? .participant : .onDemand; self?.change { try $0.assign(assignment.memberID,to:id,duty:value,from:id) } }; row.insertArrangedSubview(duty,at:1)
            }
            append(row)
        }
        let available=editor.graph.members.filter { member in !work.assignments.contains { $0.memberID == member.id } }
        if !available.isEmpty { popup(L("添加参与成员"),items:[L("选择成员")]+available.map(\.name),index:0,id:"collaboration-assign") { [weak self] index in guard index>0 else { return }; self?.change { try $0.assign(available[index-1].id,to:id) } } }
        promptFields(work)
        append(button(L("删除工作"),id:"collaboration-delete-work") { [weak self] in self?.change { try $0.removeWork(id) }; self?.canvas.select(nil) })
    }
    private func promptFields(_ work:Graph.Work) {
        guard !work.assignments.isEmpty else { return }
        let chosen=work.assignments.first(where:{ $0.memberID == roleMember }) ?? work.assignments[0],memberID=chosen.memberID,id=work.id,key=id.uuidString+memberID.uuidString
        let names=work.assignments.map { assignment in editor.graph.members.first { $0.id == assignment.memberID }?.name ?? "?" }
        popup(L("岗位 Prompt · 成员"),items:names,index:work.assignments.firstIndex(where:{ $0.memberID == memberID }) ?? 0,id:"collaboration-prompt-member") { [weak self] index in self?.roleMember=work.assignments[index].memberID; self?.rebuildInspector() }
        popup(L("岗位模板"),items:Graph.Role.allCases.map(\.localizedTitle),index:Graph.Role.allCases.firstIndex(of:chosen.role) ?? 0,id:"collaboration-prompt-role") { [weak self] index in
            guard let self else { return }; self.roleDrafts[key,default:[:]][self.promptKey(chosen)]=chosen
            let role=Graph.Role.allCases[index]
            var next=self.roleDrafts[key]?["role:"+role.rawValue] ?? .init(memberID:memberID,role:role,prompt:role.defaultPrompt)
            next.duty=chosen.duty
            self.editWork(id) { work in if let i=work.assignments.firstIndex(where:{ $0.memberID == memberID }) { work.assignments[i]=next } }
        }
        let templates=(try? AgentTermTab.library.read().prompts) ?? [],selected=templates.first { $0.id == chosen.templateID }
        let missing=chosen.templateID != nil && selected == nil
        popup(L("个人模板"),items:[L("使用岗位模板")]+templates.map(\.name)+(missing ? [L("已删除的个人模板")+" · "+(chosen.templateName ?? "")] : []),index:templates.firstIndex(where:{ $0.id == chosen.templateID }).map { $0+1 } ?? (missing ? templates.count+1 : 0),id:"collaboration-personal-prompt") { [weak self] index in
            guard let self,index <= templates.count else { return }
            self.roleDrafts[key,default:[:]][self.promptKey(chosen)]=chosen
            var next:Graph.Assignment
            if index == 0 { next=self.roleDrafts[key]?["role:"+chosen.role.rawValue] ?? .init(memberID:memberID,role:chosen.role,prompt:chosen.role.defaultPrompt) }
            else {
                let template=templates[index-1]
                next=self.roleDrafts[key]?["personal:"+template.id.uuidString] ?? .init(memberID:memberID,role:template.role,prompt:template.prompt,templateVersion:template.version,templateID:template.id,templateName:template.name)
            }
            next.duty=chosen.duty
            self.editWork(id) { work in if let i=work.assignments.firstIndex(where:{ $0.memberID == memberID }) { work.assignments[i]=next } }
        }
        field(L("岗位职责"),value:chosen.prompt,id:"collaboration-role-prompt",multiline:true) { [weak self] prompt in self?.editWork(id) { work in if let i=work.assignments.firstIndex(where:{ $0.memberID == memberID }) { work.assignments[i].prompt=prompt } } }
        caption((chosen.templateName ?? chosen.role.localizedTitle)+" · "+String(format:L("模板版本 %d"),chosen.templateVersion))
        append(button(chosen.templateID == nil ? L("恢复默认 Prompt") : L("恢复个人模板原稿"),id:"collaboration-reset-prompt") { [weak self] in
            guard chosen.templateID == nil || selected != nil else { self?.feedback(); return }
            self?.editWork(id) { work in if let i=work.assignments.firstIndex(where:{ $0.memberID == memberID }) {
                work.assignments[i].prompt=selected?.prompt ?? work.assignments[i].role.defaultPrompt
                if let selected { work.assignments[i].role=selected.role }
                work.assignments[i].templateVersion=selected?.version ?? 1; work.assignments[i].templateName=selected?.name
            } }
        })
        append(button(L("另存为个人模板"),id:"collaboration-save-prompt") { [weak self] in self?.savePrompt(work:id,member:memberID,updating:nil) })
        if let selected {
            append(button(L("更新个人模板"),id:"collaboration-update-prompt") { [weak self] in self?.savePrompt(work:id,member:memberID,updating:selected) })
            append(button(L("删除个人模板"),id:"collaboration-delete-prompt") { [weak self] in self?.deletePrompt(selected) })
        }
        append(button(L("预览任务说明"),id:"collaboration-task-preview") { [weak self] in
            guard let self,let window=self.view.window as? MainWindow else { return }
            let modal=HModal(title:L("任务说明"),icon:"clipboard",width:520)
            modal.addBody(vWrappedLabel([self.editor.graph.goal,work.goal,chosen.prompt,work.deliverable,work.acceptance].filter { !$0.isEmpty }.joined(separator:"\n\n"),font:.systemFont(ofSize:13),token:"text"))
            modal.addFootBtn(L("关闭"),accept:false); modal.present(kind:"collaboration-preview",in:window) { _ in }
        })
    }
    private func promptKey(_ assignment:Graph.Assignment) -> String { assignment.templateID.map { "personal:"+$0.uuidString } ?? "role:"+assignment.role.rawValue }
    private func savePrompt(work:UUID,member:UUID,updating initial:AgentPromptTemplate?) {
        guard let window=view.window as? MainWindow,let assignment=editor.graph.work(work)?.assignments.first(where:{ $0.memberID == member }) else { return }
        let modal=HModal(title:initial == nil ? L("另存为个人模板") : L("更新个人模板"),width:500),name=NSTextField(string:initial?.name ?? assignment.role.localizedTitle)
        name.setAccessibilityIdentifier("collaboration-template-name"); modal.addBody(formLabeledGroup(L("模板名称"),input:formField(name)))
        modal.addBody(vWrappedLabel(L("模板只保存岗位正文，不含成员的环境或保险库凭据。已派发任务保持原稿。"),font:.systemFont(ofSize:12),token:"text2"))
        let errorLabel=vWrappedLabel("",font:.systemFont(ofSize:12),token:"red"); modal.addBody(errorLabel)
        var saved:AgentPromptTemplate?
        modal.addFootBtn(L("取消"),accept:false); modal.addFootBtn(L("保存"),style:.primary,accept:true,id:"collaboration-template-save")
        modal.permitsDismissal={ [weak modal] accepted in
            guard accepted else { return true }
            do {
                let template=AgentPromptTemplate(id:initial?.id ?? UUID(),name:name.stringValue,role:assignment.role,prompt:assignment.prompt,version:(initial?.version ?? 0)+1)
                try AgentTermTab.library.update { library in
                    var templates=library.prompts ?? []
                    if let initial {
                        guard let i=templates.firstIndex(where:{ $0.id == initial.id }),templates[i] == initial else { throw CollaborationError.invalidConfiguration }
                        templates[i]=template
                    } else { templates.append(template) }
                    library.prompts=templates
                }
                saved=template; return true
            } catch { errorLabel.stringValue=L("无法保存个人模板，请检查名称、正文或重新打开以读取最新版本。"); modal?.refitToContent(); return false }
        }
        modal.present(kind:"collaboration-prompt-template",in:window) { [weak self] accepted in
            if accepted,let saved,let self {
                self.roleDrafts[work.uuidString+member.uuidString,default:[:]][self.promptKey(assignment)]=assignment
                self.editWork(work) { work in if let i=work.assignments.firstIndex(where:{ $0.memberID == member }),work.assignments[i].prompt == assignment.prompt {
                work.assignments[i].templateID=saved.id; work.assignments[i].templateName=saved.name; work.assignments[i].templateVersion=saved.version
                } }
            }
        }
    }
    private func deletePrompt(_ template:AgentPromptTemplate) {
        guard let window=view.window as? MainWindow else { return }
        let modal=HModal(title:L("删除个人模板"),width:460)
        modal.addBody(vWrappedLabel(L("已有工作保留自己的岗位正文和版本，删除不会改写当前任务。"),font:.systemFont(ofSize:13),token:"text"))
        let errorLabel=vWrappedLabel("",font:.systemFont(ofSize:12),token:"red"); modal.addBody(errorLabel)
        modal.addFootBtn(L("取消"),accept:false); modal.addFootBtn(L("删除"),style:.danger,accept:true,id:"collaboration-template-delete")
        modal.permitsDismissal={ accepted in
            guard accepted else { return true }
            do { try AgentTermTab.library.update { $0.prompts?.removeAll { $0.id == template.id } }; return true }
            catch { errorLabel.stringValue=L("无法保存个人模板，请检查名称、正文或重新打开以读取最新版本。"); return false }
        }
        modal.present(kind:"collaboration-prompt-delete",in:window) { [weak self] accepted in if accepted { self?.rebuildInspector() } }
    }
    private func memberFields(_ member:Graph.Member) {
        let id=member.id
        append(button(L("继续新建"),id:"collaboration-continue-new") { [weak self] in self?.addMember() })
        field(L("成员名称"),value:member.name,id:"collaboration-member-name") { [weak self] value in
            guard let self else { return }
            var name=value
            if let binding=member.binding,let tab=self.boundTab(binding),let leaf=self.boundLeaf(binding) {
                if tab.ws.isWorkspace { _=leaf.rename(value); name=leaf.title }
                else { _=tab.rename(value); name=tab.title }
            }
            self.change { if let i=$0.members.firstIndex(where:{ $0.id == id }) { $0.members[i].name=name } }
        }
        popup(L("运行工具"),items:Graph.Tool.allCases.map(\.rawValue),index:Graph.Tool.allCases.firstIndex(of:member.tool) ?? 0,id:"collaboration-member-tool") { [weak self] index in self?.change { if let i=$0.members.firstIndex(where:{ $0.id == id }) { $0.members[i].selectTool(Graph.Tool.allCases[index]) } } }
        let remote=member.binding?.hostID != nil
        if !remote { connectionFields(member) }
        let choices=sessionChoices()
        popup(L("从已有 Tab 加入"),items:[L("尚未绑定")]+choices.map { $0.1 },index:choices.firstIndex(where:{ $0.0 == member.binding }).map { $0+1 } ?? 0,id:"collaboration-member-binding") { [weak self] index in
            guard let self else { return }; let binding=index == 0 ? nil : choices[index-1].0
            let name=binding.flatMap(self.boundName)
            self.change { graph in if let i=graph.members.firstIndex(where:{ $0.id == id }) { graph.members[i].binding=binding; if let name { graph.members[i].name=name } } }
        }
        if !remote {
            field(L("工作目录（下次启动生效）"),value:member.launch.directory,id:"collaboration-member-directory") { [weak self] value in self?.change { if let i=$0.members.firstIndex(where:{ $0.id == id }) { $0.members[i].launch.directory=value } } }
        }
        if member.capabilities.modelFlag || !member.launch.modelID.isEmpty {
            field(L("自定义模型 ID（留空沿用 CLI）"),value:member.launch.modelID,id:"collaboration-member-model") { [weak self] value in self?.change { if let i=$0.members.firstIndex(where:{ $0.id == id }) { $0.members[i].launch.modelID=value } } }
        }
        if !remote {
            append(button(L("编辑成员环境变量"),id:"collaboration-member-environment") { [weak self] in
                guard let self,let window=self.view.window as? MainWindow else { return }
                AgentEnvironmentEditor.present(member.launch.variables,in:window) { [weak self] variables in
                    guard let self else { throw CollaborationError.storage }
                    try self.applyGraph { graph in
                        guard let i=graph.members.firstIndex(where:{ $0.id == id }) else { throw CollaborationError.invalidGraph }
                        graph.members[i].launch.variables=variables
                    }
                }
            })
        }
        if member.tool == .custom {
            field(L("自定义命令（可执行文件）"),value:member.launch.customArguments.first ?? "",id:"collaboration-member-command") { [weak self] value in
                self?.change { graph in if let i=graph.members.firstIndex(where:{ $0.id == id }) { graph.members[i].launch.customArguments=[value]+graph.members[i].launch.customArguments.dropFirst() } }
            }
        }
        append(button(L("设置启动参数"),id:"collaboration-member-arguments") { [weak self] in
            guard let self,let window=self.view.window as? MainWindow else { return }
            let arguments=member.tool == .custom ? Array(member.launch.customArguments.dropFirst()) : member.launch.customArguments
            AgentArgumentsEditor.present(arguments,in:window) { [weak self] values in
                guard let self else { throw CollaborationError.storage }
                try self.applyGraph { graph in
                    guard let i=graph.members.firstIndex(where:{ $0.id == id }) else { throw CollaborationError.invalidGraph }
                    graph.members[i].launch.customArguments=graph.members[i].tool == .custom ? [graph.members[i].launch.customArguments.first ?? ""]+values : values
                }
            }
        })
        if member.binding == nil {
            append(button(L("启动本地成员"),id:"collaboration-member-launch") { [weak self] in
                guard let self else { return }; do { _=try self.launchLocalMember(id) } catch { terminalInputFeedback(error.agentLaunchMessage,in:self.view) }
            })
        } else if let binding=member.binding {
            append(button(L("查看原终端"),id:"collaboration-member-terminal") { [weak self] in
                self?.focusMemberTerminal(id,binding)
            })
        }
        caption(member.binding == nil ? L("计划成员 · 尚未绑定终端") : L("复用原终端进程；配置修改下次启动生效"))
        let availability=vWrappedLabel("",font:.systemFont(ofSize:12),token:"text2");availability.setAccessibilityIdentifier("collaboration-member-availability");memberAvailability=availability;append(availability)
        let pause=button(L("暂停成员"),id:"collaboration-member-pause") {};memberPauseButton=pause
        pause.onTap={ [weak self,weak pause] in
            guard let self,let pause,!self.closed,self.selectedMember==id,self.memberPauseButton === pause else { return }
            do { try self.board.setPaused(member:member,paused:!(self.board.snapshot.availability[id]?.paused ?? false),at:Date());self.updateCommunicationStatus() }
            catch { self.feedback() }
        };append(pause)
        communicationStatus=vWrappedLabel("",font:.systemFont(ofSize:12),token:"text2")
        if let communicationStatus { communicationStatus.setAccessibilityIdentifier("collaboration-communication-status"); append(communicationStatus) }
        if let binding=member.binding, binding.hostID != nil {
            let toggle=button(L("连接远端对讲机"),id:"collaboration-ssh-board") { [weak self] in
                self?.toggleRemote(id,binding)
            }
            let copy=button(L("复制远端 hello 命令"),id:"collaboration-ssh-copy") { [weak self] in
                guard let self, self.selectedMember == id,
                      let command=self.currentRemoteLink(id,binding)?.command else { return }
                self.commandPasteboard.clearContents()
                self.commandPasteboard.setString(command+" hello",forType:.string)
            }
            append(toggle); append(copy)
            remoteToggle=toggle; remoteCopy=copy
        }
        if let binding=member.binding {
            let copy=button(L("复制待收消息命令"),id:"collaboration-copy-pending") { [weak self] in
                guard let self, self.selectedMember == id, !self.closed else { return }
                self.synchronizeLocalRuntime()
                guard let command=self.pendingCommand(id,binding) else { return }
                self.commandPasteboard.clearContents()
                self.commandPasteboard.setString(command,forType:.string)
            }
            pendingCopy=copy
            append(copy)
            let task=button(L("手动指派任务…"),id:"collaboration-manual-task") { [weak self] in
                self?.offerTask(id,binding)
            }
            manualTask=task
            append(task)
            let prompt=button(L("复制任务提示词"),id:"collaboration-copy-assignment") { [weak self] in
                guard let self,self.selectedMember == id else { return }
                self.synchronizeLocalRuntime()
                guard let text=self.assignmentPrompt(id,binding) else { return }
                self.commandPasteboard.clearContents()
                self.commandPasteboard.setString(text,forType:.string)
            }
            copyAssignment=prompt
            append(prompt)
            if member.tool.adapter.supportsBatch {
                let batch=button(L("复制批处理任务命令"),id:"collaboration-copy-batch") { [weak self] in
                    guard let self,self.selectedMember == id else { return }
                    self.synchronizeLocalRuntime()
                    guard let text=self.assignmentPrompt(id,binding,batch:true) else { return }
                    self.commandPasteboard.clearContents()
                    self.commandPasteboard.setString(text,forType:.string)
                }
                batch.toolTip=L("在任务主机上使用已安装的 harbor_batch.py 和 CLI 默认配置，执行时会向模型发送任务提示词。")
                copyBatch=batch
                append(batch)
            }
            if remote, member.capabilities.integration == .claudeHooks {
                let launch=button(L("复制 Claude 启动命令"),id:"collaboration-ssh-claude") { [weak self] in
                    guard let self, self.selectedMember == id, !self.closed else { return }
                    self.synchronizeLocalRuntime()
                    guard let command=self.remoteClaudeCommand(id,binding) else { return }
                    self.commandPasteboard.clearContents()
                    self.commandPasteboard.setString(command,forType:.string)
                }
                launch.toolTip=L("用于远端新会话。提交 Harbor task 会将当前任务和返工摘要发送给模型服务。")
                launch.setAccessibilityHelp(launch.toolTip)
                remoteClaudeCopy=launch
                append(launch)
            } else if binding.hostID != nil {
                append(button(L("复制远端启动命令"),id:"collaboration-ssh-launch") { [weak self] in
                    guard let self, self.selectedMember == id, self.currentRemote(id,binding) != nil,
                          let current=self.editor.graph.members.first(where:{ $0.id == id }),
                          current.capabilities.integration != .claudeHooks else { return }
                    do {
                        let command=try AgentLaunchPlan.remoteCommand(tool:current.tool,configuration:current.launch)
                        self.commandPasteboard.clearContents()
                        self.commandPasteboard.setString(command,forType:.string)
                    } catch { terminalInputFeedback(error.agentLaunchMessage,in:self.view) }
                })
            }
        }
        updateCommunicationStatus()
        if member.binding?.hostID == nil,member.binding != nil {
            if member.tool != .custom {
                let declared=processDeclarations[id] != nil
                let identify=button(declared ? L("撤销手动工具确认") : L("手动指定当前工具"),id:"collaboration-process-declaration") { [weak self] in
                    guard let self,self.selectedMember==id else { return }
                    if self.processDeclarations[id] != nil { self.processDeclarations[id]=nil;self.synchronizeLocalRuntime();self.rebuildInspector() }
                    else { self.showProcessDeclaration(id) }
                };processDeclarationButton=identify;append(identify)
            }
            append(button(L("查看协作约束"),id:"collaboration-communication-contract") { [weak self] in self?.showCommunicationContract(id) })
            if member.capabilities.automaticInput {
                append(button(L("投递下一条"),id:"collaboration-deliver-next") { [weak self] in
                    guard let self, self.selectedMember == id, !self.closed else { return }
                    do {
                        if try !self.deliverNotice(id,manual:true) {
                            terminalInputFeedback(L("暂无待投递内容或成员尚未确认空闲"),in:self.view)
                        }
                    } catch { self.feedback() }
                })
            }
        }
        for work in editor.graph.works where work.assignments.contains(where:{ $0.memberID == id }) {
            append(button(work.name,id:"collaboration-member-work-"+work.id.uuidString) { [weak self] in self?.canvas.select(work.id) })
        }
        append(button(L("移出成员池（保留终端）"),id:"collaboration-remove-member") { [weak self] in self?.change { try $0.removeMember(id) }; self?.canvas.select(nil) })
    }
    private func focusMemberTerminal(_ id:UUID,_ binding:Graph.Binding) {
        guard !closed, editor.graph.members.first(where:{ $0.id == id })?.binding == binding,
              let tab=boundTab(binding),let node=tab.ws.model.leaf(binding.paneID),
              let window=(NSApp.delegate as? App)?.mainWindows.first(where:{ $0.tabs.contains { $0 === tab } }) else { return }
        tab.collaboration?.showTerminal()
        window.selectTab(tab)
        tab.ws.focus(node,grab:true)
        window.makeKeyAndOrderFront(nil)
    }
    private func boundLeaf(_ binding:Graph.Binding) -> TermTab? {
        boundTab(binding)?.ws.pages[binding.paneID]
    }
    private func stopRemoteLinks() {
        remoteLinks.values.forEach { $0.close() }
        remoteLinks.removeAll()
    }

    private func currentRemote(_ id:UUID,_ binding:Graph.Binding) -> (Session,String)? {
        guard !closed, editor.graph.members.first(where:{ $0.id == id })?.binding == binding,
              let leaf=boundLeaf(binding) as? SSHTab, binding.hostID == leaf.conn.hostId,
              let session=leaf.session, session.alive, !leaf.conn.verifiedEndpointIdentity.isEmpty else { return nil }
        return (session,leaf.conn.verifiedEndpointIdentity)
    }

    private func currentRemoteLink(_ id:UUID,_ binding:Graph.Binding) -> SSHBoardLink? {
        guard let link=remoteLinks[id], link.binding == binding,
              editor.graph.members.first(where:{ $0.id == id })?.tool == link.tool,
              let (session,endpoint)=currentRemote(id,binding),
              link.sessionID == session.inputIdentity, link.endpoint == endpoint else { return nil }
        return link
    }

    private func toggleRemote(_ id:UUID,_ binding:Graph.Binding) {
        guard selectedMember == id, !closed else { return }
        defer { updateCommunicationStatus() }
        if let old=remoteLinks.removeValue(forKey:id), old.state != .closed {
            old.close()
            return
        }
        guard let (session,endpoint)=currentRemote(id,binding),
              let tool=editor.graph.members.first(where:{ $0.id == id })?.tool else { feedback(); return }
        let fd=hb_ssh_board_open(session.sess)
        guard fd >= 0 else {
            terminalInputFeedback(L("当前 SSH 会话无法打开远端对讲机"),in:view)
            return
        }
        remoteLinks[id]=SSHBoardLink(fd:fd,board:board,member:id,binding:binding,
                                     sessionID:session.inputIdentity,endpoint:endpoint,tool:tool)
    }

    @objc private func deliveryChanged() {
        guard !closed else { return }
        do { try board.setAutomatic(deliveryMode.selectedSegment == 1) }
        catch { deliveryMode.selectedSegment = board.snapshot.automatic ? 1 : 0; feedback() }
    }

    @discardableResult private func deliverNotice(_ id:UUID,manual:Bool) throws -> Bool {
        guard !closed, let attachment=localRuntime.attachments[id],
              let member=editor.graph.members.first(where:{ $0.id == id }), member.capabilities.automaticInput,
              member.binding == attachment.binding,
              let leaf=boundLeaf(attachment.binding) as? AgentTermTab, leaf.memberID == id,
              leaf.channel == editor.graph.id, let hook=leaf.claudeHook,
              let session=leaf.session, session.alive, let observation=session.foregroundAgentProcess,
              observation.identity == attachment.processIdentity else { return false }
        let generation=hb_session_input_generation(session.sess)
        guard hook.sample(observation,inputGeneration:generation)?.input == .idle,
              let notice=try board.notice(member:id,process:observation.identity,manual:manual,
                                          alreadySent:sentNotices[attachment.directory] ?? [],at:Date()) else { return false }
        guard let line = attachment.claudeNoticeLine(notice), session === leaf.session, session.alive,
              session.foregroundAgentProcess == observation,
              hb_session_input_generation(session.sess) == generation,
              hook.sample(observation,inputGeneration:generation)?.input == .idle else { return false }
        // Claude may consume Return as part of the paste if both arrive in one PTY read.
        guard line.last == "\r", let paste=hook.beginPaste(generation:generation,queue:{
            line.withCString { hb_session_queue_notice(session.sess,generation,$0,line.utf8.count-1) }
        }) else { return false }
        sentNotices[attachment.directory,default:[]].insert(notice)
        // An unfinished ticket is not proof of a missed paste. Never retry PTY input on a timer.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { [weak self,weak leaf,weak session] in
            guard let self,!self.closed,let leaf,let session,session.alive,leaf.session === session,
                  leaf.claudeHook === hook,self.boundLeaf(attachment.binding) === leaf,
                  self.localRuntime.attachments[id] == attachment,
                  session.foregroundAgentProcess == observation else { return }
            guard self.board.submitNotice(notice,member:id,process:observation.identity,manual:manual,at:Date(),queue:{
                hook.submitPaste(paste,queue:{
                    hb_session_queue_notice(session.sess,generation &+ 1,"\r",1)
                })
            }) else { return }
            if case .message(let message)=notice {
                do { try self.board.delivered(message,to:id) } catch { self.runtimeFailure=true }
            }
        }
        return true
    }

    func synchronizeLocalRuntime() {
        guard !closed else { return }
        for (id,link) in remoteLinks {
            guard currentRemoteLink(id,link.binding) === link else {
                link.close()
                remoteLinks[id]=nil
                continue
            }
        }
        var observations:[UUID:AgentProcessObservation]=[:]
        var retained:[UUID:AgentProcessObservation]=[:]
        processDeclarations=processDeclarations.filter { id,_ in editor.graph.members.contains { $0.id==id } }
        for member in editor.graph.members {
            guard let binding=member.binding,binding.hostID == nil else { processDeclarations[member.id]=nil;continue }
            let leaf=boundLeaf(binding)
            guard let session=leaf?.session else {
                if let claude=leaf as? AgentTermTab { claude.claudeHook?.setAmbiguity(false) }
                processDeclarations[member.id]=nil;continue
            }
            let processes=session.foregroundProcesses
            // Custom programs have no official adapter. Prepare their channel
            // for the real group leader only; input stays unverified either way.
            var candidate=member.tool == .custom ? processes.first : AgentProcessObservation.uniqueAgent(in:processes)
            if member.tool != .custom,candidate?.suggestedTool != member.tool { candidate=nil }
            if member.tool == .codebuddy,processes.allSatisfy({ $0.suggestedTool == nil }),
               let tab=leaf as? AgentTermTab,tab.memberID == member.id,tab.channel == editor.graph.id,
               let hook=tab.claudeHook,hook.tool == member.tool {
                candidate=processes.first { hook.sample($0,inputGeneration:hb_session_input_generation(session.sess)) != nil }
            }
            let ambiguous=member.tool != .custom && processes.filter { $0.suggestedTool != nil }.count > 1
            if let claude=leaf as? AgentTermTab { claude.claudeHook?.setAmbiguity(ambiguous) }
            if candidate == nil,let prior=localRuntime.attachments[member.id],prior.binding == binding,
               let original=AgentProcessObservation.existingAgent(in:processes,identity:prior.processIdentity),
               original.suggestedTool == member.tool {
                retained[member.id]=original
                continue
            }
            if candidate != nil { processDeclarations[member.id]=nil }
            else if let declaration=processDeclarations[member.id],declaration.matches(member:member,processes:processes) { candidate=declaration.observation }
            else { processDeclarations[member.id]=nil }
            guard let observation=candidate else { continue }
            observations[member.id]=observation
        }
        do {
            // A transient second CLI must not revoke the original's hello or permit PTY input.
            try localRuntime.synchronize(observations.merging(retained) { current,_ in current })
            for (id,original) in retained {
                guard var state=board.snapshot.availability[id],state.processIdentity == original.identity,
                      state.input == .idle else { continue }
                state.input = .unknown
                try board.updateAvailability(member:id,state,at:Date())
            }
            let active = Set(localRuntime.attachments.values.map(\.directory))
            sentNotices = sentNotices.filter { active.contains($0.key) }
            var idleMembers = [UUID]()
            for member in editor.graph.members where member.binding?.hostID == nil && member.tool.adapter.observesLocalHooks {
                guard let binding = member.binding, let leaf = boundLeaf(binding) as? AgentTermTab,
                      leaf.channel == editor.graph.id, leaf.memberID == member.id,
                      let observation = observations[member.id], let session = leaf.session,
                      let hook = leaf.claudeHook, hook.tool == member.tool, var state = board.snapshot.availability[member.id],
                      state.processIdentity == observation.identity else { continue }
                let signal = hook.sample(observation,inputGeneration:hb_session_input_generation(session.sess))
                let input = signal?.input ?? .unknown
                if let limit = signal?.limit, limit.at >= (state.cooldown.last429At ?? .distantPast) {
                    try board.rateLimit(member:member.id,event:limit)
                }
                if let completed = signal?.completedAt {
                    try board.completedTurn(member:member.id,process:observation.identity,at:completed)
                }
                if state.input != input || state.agentVerified != (signal != nil) {
                    state.input = input
                    state.agentVerified = signal != nil
                    try board.updateAvailability(member:member.id,state,at:Date())
                }
                if member.capabilities.automaticInput && input == .idle { idleMembers.append(member.id) }
            }
            // Ready work must be level-triggered: waiting for one member's idle
            // edge can leave downstream unlocks and human gates permanently stale.
            try board.advanceAutomaticSchedule(at:Date())
            // A later member's 429 can free a slot for an earlier idle member.
            if board.snapshot.automatic {
                for id in idleMembers { try deliverNotice(id,manual:false) }
            }
            runtimeFailure=false
        }
        catch { runtimeFailure=true }
        updateCommunicationStatus()
    }
    /// Re-read both binding and OS observations at acceptance time. A sheet or
    /// retained action cannot confirm a replacement process using old metadata.
    func declareLocalProcess(_ declaration:AgentProcessDeclaration) throws {
        guard !closed,let member=editor.graph.members.first(where:{ $0.id==declaration.memberID }),
              let binding=member.binding,let session=boundLeaf(binding)?.session,
              declaration.matches(member:member,processes:session.foregroundProcesses) else { throw CollaborationError.invalidConfiguration }
        processDeclarations[member.id]=declaration;synchronizeLocalRuntime()
    }
    private func showProcessDeclaration(_ id:UUID) {
        guard let window=view.window as? MainWindow,let member=editor.graph.members.first(where:{ $0.id==id }),
              let binding=member.binding,let session=boundLeaf(binding)?.session,
              let declaration=AgentProcessDeclaration(member:member,processes:session.foregroundProcesses) else {
            terminalInputFeedback(L("请让一个未识别的非 Shell 本地工具回到前台，再手动指定；不能确认远端或多个候选进程。"),in:view);return
        }
        let modal=HModal(title:L("确认当前工具"),width:520)
        modal.addBody(vWrappedLabel(String(format:L("将前台进程 %@（PID %lld）确认为 %@。"),declaration.observation.name,declaration.observation.pid,member.tool.rawValue),font:.systemFont(ofSize:13),token:"text"))
        modal.addBody(vWrappedLabel(L("只为当前进程准备对讲机契约；不会验证官方程序、标为空闲、发送输入或启动任务。进程或绑定变化后需要重新确认。"),font:.systemFont(ofSize:12),token:"text2"))
        let errorLabel=vWrappedLabel("",font:.systemFont(ofSize:12),token:"red");modal.addBody(errorLabel)
        modal.addFootBtn(L("取消"),accept:false);modal.addFootBtn(L("确认"),style:.primary,accept:true,id:"collaboration-process-confirm")
        modal.permitsDismissal={ [weak self,weak modal] accepted in
            guard accepted else { return true }
            do { guard let self else { return false };try self.declareLocalProcess(declaration);return true }
            catch { errorLabel.stringValue=L("进程或工具绑定已变化，请关闭后重新确认。");modal?.refitToContent();return false }
        }
        modal.present(kind:"collaboration-process-declaration",in:window) { [weak self] accepted in if accepted { self?.rebuildInspector() } }
    }
    private func memberCommand(_ id:UUID,_ binding:Graph.Binding) -> String? {
        let snapshot=board.snapshot
        guard !closed, editor.graph.members.first(where:{ $0.id == id })?.binding == binding,
              let state=snapshot.availability[id], state.connected, state.contractAcknowledged,
              !state.paused else { return nil }
        if binding.hostID != nil {
            guard let link=currentRemoteLink(id,binding), state.processIdentity == link.sessionID else { return nil }
            return link.command
        }
        guard let attachment=localRuntime.attachments[id], attachment.binding == binding,
              attachment.processIdentity == state.processIdentity else { return nil }
        return attachment.command
    }

    private func remoteClaudeCommand(_ id:UUID,_ binding:Graph.Binding) -> String? {
        guard binding.hostID != nil, editor.graph.members.contains(where:{ $0.id == id && $0.capabilities.integration == .claudeHooks && $0.binding == binding }),
              let command=memberCommand(id,binding), let link=currentRemoteLink(id,binding),
              let ticket=board.snapshot.engine.runs.values.lazy.flatMap(\.tickets).first(where:{
                  $0.memberID == id && $0.processIdentity == link.sessionID && $0.ownerConfirmed == true
              }) else { return nil }
        return "(settings=$(\(command) claude-settings \(ticket.workID.uuidString)) && claude --settings \"$settings\")"
    }

    func assignmentPrompt(_ id:UUID,_ binding:Graph.Binding,batch:Bool=false) -> String? {
        guard let command=memberCommand(id,binding) else { return nil }
        let snapshot=board.snapshot
        guard let state=snapshot.availability[id],let process=state.processIdentity,
              state.remoteOrderingGap != true,!state.cooldown.active(at:Date()),
              state.input == .unknown || state.input == .idle else { return nil }
        let tickets=snapshot.engine.runs.values.flatMap(\.tickets).filter { $0.memberID == id }
        guard tickets.count == 1,let ticket=tickets.first,ticket.processIdentity == process,
              ticket.ownerConfirmed == true else { return nil }
        let work=ticket.workID.uuidString
        let submission:String
        if binding.hostID != nil {
            submission="""
            Send one JSON object on stdin to \(command) post
            Include id (fresh UUID), channel \(editor.graph.id), workID, round, ticketID, kind, summary, evidence (array), blocker (boolean), audience and recipients (UUID array). Use audience "members" for explicit recipients or "work" for the current work.
            """
        } else {
            guard let attachment=localRuntime.attachments[id] else { return nil }
            submission="Follow the post syntax in \(attachment.contract.path) using \(command) post"
        }
        let prompt="""
        Read the current Harbor assignment using this command:
        \(command) task \(work)
        Stop if the reply fails or the current ticket differs from \(ticket.id) in round \(ticket.round). Respect approvals. Only perform the assigned work.
        For each pendingInputIDs entry run \(command) read MESSAGE_UUID and after processing run \(command) ack MESSAGE_UUID.
        Verify the current ticket again before posting. Use the assigned role, deliveryTargets or repairTarget. Report deliver, check or verdict as assigned, including result and evidence for reviews. Never include secrets.
        \(submission)
        Verify ok and check for stale results. Retry an uncertain submission only with the same message ID and content.
        """
        guard batch else { return prompt }
        guard let tool=editor.graph.members.first(where:{ $0.id == id })?.tool,
              tool.adapter.supportsBatch else { return nil }
        let quoted=prompt.replacingOccurrences(of:"\n",with:" ").replacingOccurrences(of:"'",with:"'\\''")
        return "python3 -I \"$HOME/.local/lib/harbor/harbor_batch.py\" \(tool.rawValue) \(work) \(ticket.id) \(command) -- '\(quoted)'"
    }

    func pendingCommand(_ id:UUID,_ binding:Graph.Binding) -> String? {
        guard board.snapshot.messages.contains(where:{ $0.deliveries[id].map { $0 != .acknowledged } == true }),
              let command=memberCommand(id,binding) else { return nil }
        return command+" pending"
    }

    private func offerTask(_ id:UUID,_ binding:Graph.Binding) {
        guard !closed, selectedMember == id, let window=view.window as? MainWindow else { return }
        synchronizeLocalRuntime()
        guard let command=memberCommand(id,binding), let state=board.snapshot.availability[id],
              let process=state.processIdentity, let member=editor.graph.members.first(where:{ $0.id == id }) else { return }
        let pasteboard=commandPasteboard
        func copy(_ work:UUID) {
            pasteboard.clearContents()
            pasteboard.setString(command+" task "+work.uuidString,forType:.string)
        }
        if let ticket=board.snapshot.engine.runs.values.flatMap(\.tickets).first(where:{ $0.memberID == id && $0.processIdentity == process }) {
            copy(ticket.workID)
            return
        }
        guard let offer=try? board.manualOffer(member:id,process:process,at:Date()),let work=offer.ticket.instructions?.work else {
            terminalInputFeedback(L("当前没有可手动指派的任务"),in:view)
            return
        }
        let modal=HModal(title:L("确认本次指派"),width:480)
        let message=state.input == .idle
            ? String(format:L("成员 %@ 已报告空闲。确认该成员可接收「%@」第 %d 轮任务？"),member.name,work.name,offer.ticket.round)
            : String(format:L("成员 %@ 的输入状态未知。确认该成员可接收「%@」第 %d 轮任务？"),member.name,work.name,offer.ticket.round)
        modal.addBody(vWrappedLabel(message,font:.systemFont(ofSize:13),token:"text"))
        modal.addFootBtn(L("取消"),accept:false)
        modal.addFootBtn(L("指派并复制读取命令"),style:.primary,accept:true,id:"collaboration-confirm-task")
        modal.present(kind:"collaboration-manual-task",in:window) { [weak self] accepted in
            guard accepted, let self, !self.closed, self.selectedMember == id else { return }
            self.synchronizeLocalRuntime()
            guard self.memberCommand(id,binding) == command,
                  self.editor.graph.members.first(where:{ $0.id == id }) == member,
                  let ticket=try? self.board.confirmManual(offer,at:Date()) else {
                terminalInputFeedback(L("任务或成员状态已变化，请重新确认"),in:self.view)
                return
            }
            copy(ticket.workID)
            self.updateCommunicationStatus()
            self.canvas.needsDisplay=true
        }
    }

    private func updateMemberChips() {
        let states=board.snapshot.availability, now=Date()
        let waiting=permissionMembers(states)
        let icon=waiting.isEmpty ? "user" : "lock"
        if libraryButton?.icon != icon {
            libraryButton?.icon=icon
            libraryButton?.iconTintToken=waiting.isEmpty ? nil : "red"
        }
        let help=waiting.isEmpty ? L("成员库") : L("等待权限确认")+" · "+waiting.map(\.name).joined(separator:", ")
        if libraryButton?.toolTip != help {
            libraryButton?.toolTip=help
            libraryButton?.setAccessibilityHelp(help)
        }
        for case let chip as CollaborationMemberChip in members.arrangedSubviews {
            chip.updateStatus(states[chip.memberID],at:now)
        }
    }
    private func updateCommunicationStatus() {
        updateMemberChips()
        runControls?.update()
        guard !closed,let id=selectedMember,let label=communicationStatus else { return }
        processDeclarationButton?.title=processDeclarations[id] == nil ? L("手动指定当前工具") : L("撤销手动工具确认")
        let state=board.snapshot.availability[id]
        pendingCopy?.isEnabled=editor.graph.members.first { $0.id == id }?.binding.flatMap { pendingCommand(id,$0) } != nil
        let assigned=board.snapshot.engine.runs.values.contains { $0.tickets.contains { $0.memberID == id } }
        manualTask?.title=assigned ? L("复制任务读取命令") : L("手动指派任务…")
        copyAssignment?.isEnabled=assigned && editor.graph.members.first(where:{ $0.id == id })?.binding.flatMap { assignmentPrompt(id,$0) } != nil
        copyBatch?.isEnabled=copyAssignment?.isEnabled == true
        manualTask?.isEnabled=state?.remoteOrderingGap != true && (assigned || state?.input == .unknown || state?.input == .idle) && state?.cooldown.active(at:Date()) == false &&
            editor.graph.members.first { $0.id == id }?.binding.flatMap { memberCommand(id,$0) } != nil
        memberPauseButton?.title=state?.paused == true ? L("恢复成员") : L("暂停成员")
        memberAvailability?.stringValue=CollaborationMemberAvailability.text(state,at:Date())
        if runtimeFailure { label.stringValue=L("对讲机 · 本地通道不可用") }
        else if let binding=editor.graph.members.first(where:{ $0.id == id })?.binding, binding.hostID != nil {
            let link=currentRemoteLink(id,binding)
            let connection=link?.state
            remoteToggle?.title=connection == nil || connection == .closed ? L("连接远端对讲机") : L("断开远端对讲机")
            remoteCopy?.isEnabled=link?.command != nil
            remoteClaudeCopy?.isEnabled=remoteClaudeCommand(id,binding) != nil
            switch connection {
            case nil: label.stringValue=L("对讲机 · 远端通道待接入")
            case .connecting: label.stringValue=L("对讲机 · 正在连接远端助手")
            case .closed: label.stringValue=L("对讲机 · 通道已关闭，请检查远端助手")
            case .ready:
                if state?.contractAcknowledged != true { label.stringValue=L("对讲机 · 契约待确认") }
                else if state?.remoteOrderingGap == true { label.stringValue=L("对讲机 · 远端状态乱序，请重连或重新启动 Claude") }
                else if state?.agentVerified != true { label.stringValue=L("对讲机 · 契约已确认，输入状态待验证") }
                else {
                    switch state?.input {
                    case .idle: label.stringValue=L("对讲机 · 契约已确认，远端已空闲（不自动输入）")
                    case .working: label.stringValue=L("对讲机 · 契约已确认，远端工作中")
                    case .permission: label.stringValue=L("对讲机 · 契约已确认，远端等待权限确认")
                    case .ended: label.stringValue=L("对讲机 · 契约已确认，远端进程已退出")
                    default: label.stringValue=L("对讲机 · 契约已确认，远端输入状态待确认")
                    }
                }
            }
        }
        else if localRuntime.attachments[id] == nil { label.stringValue=state?.input == .ended ? L("对讲机 · 连接中断") : L("对讲机 · 等待本地进程") }
        else if state?.contractAcknowledged == true && state?.agentVerified == true {
            label.stringValue = L("对讲机 · 契约已确认")
        } else { label.stringValue=state?.contractAcknowledged == true ? L("对讲机 · 契约已确认，输入状态待验证") : L("对讲机 · 契约待确认") }
    }
    private func showCommunicationContract(_ id:UUID) {
        synchronizeLocalRuntime()
        guard let window=view.window as? MainWindow else { return }
        guard let attachment=localRuntime.attachments[id] else { terminalInputFeedback(L("请先启动本地成员；普通 Shell 不会初始化对讲机"),in:view); return }
        let modal=HModal(title:L("查看协作约束"),width:620)
        modal.addBody(vWrappedLabel(L("契约版本 1；初始化回执仅确认通信，不代表 Agent 空闲或可以接收任务。"),font:.systemFont(ofSize:12),token:"text2"))
        modal.addBody(vWrappedLabel(attachment.contractText,font:.monospacedSystemFont(ofSize:12,weight:.regular),token:"text"))
        let copy=HBtn(L("复制初始化说明"),style:.gray)
        copy.onTap={ [weak self] in
            self?.synchronizeLocalRuntime()
            guard self?.localRuntime.attachments[id] == attachment else { return }
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(attachment.introduction,forType:.string)
        }
        modal.addBody(copy); modal.addFootBtn(L("关闭"),accept:false); modal.present(kind:"collaboration-contract",in:window) { _ in }
    }
    private func connectionFields(_ member:Graph.Member) {
        let id=member.id,library=try? AgentTermTab.library.read(),profiles=library?.profiles.filter { $0.tool == member.tool } ?? []
        let selected=profiles.first { $0.id == member.launch.profileID },missing=member.launch.profileID != nil && selected == nil
        let titles=[L("沿用 CLI 当前配置")]+profiles.map(\.name)+(missing ? [L("连接配置不可用，请重新选择")] : [])
        let index=profiles.firstIndex(where:{ $0.id == member.launch.profileID }).map { $0+1 } ?? (missing ? titles.count-1 : 0)
        popup(L("连接配置"),items:titles,index:index,id:"collaboration-member-profile") { [weak self] index in
            guard index <= profiles.count else { return }
            self?.change { graph in if let i=graph.members.firstIndex(where:{ $0.id == id }) { graph.members[i].launch.profileID=index == 0 ? nil : profiles[index-1].id } }
        }
        if library == nil { caption(L("无法读取连接配置，请检查本地配置库")) }
        append(button(L("将当前环境另存为连接配置"),id:"collaboration-profile-new") { [weak self] in
            guard let self,let window=self.view.window as? MainWindow else { return }
            let variables=AgentConnectionProfile.overlay(selected?.variables ?? [],with:member.launch.variables)
            let seed=AgentConnectionProfile(name:member.name,tool:member.tool,variables:variables,models:selected?.models ?? [],estimatedCooldownSeconds:member.launch.estimatedCooldownSeconds ?? selected?.estimatedCooldownSeconds)
            AgentProfileEditor.present(initial:nil,seed:seed,in:window,store:AgentTermTab.library) { [weak self] profile in
                self?.change { graph in if let i=graph.members.firstIndex(where:{ $0.id == id }) { graph.members[i].launch.profileID=profile.id; graph.members[i].launch.variables=[] } }
            }
        })
        if let selected {
            append(button(L("编辑连接配置"),id:"collaboration-profile-edit") { [weak self] in
                guard let self,let window=self.view.window as? MainWindow else { return }
                AgentProfileEditor.present(initial:selected,seed:selected,in:window,store:AgentTermTab.library) { [weak self] _ in self?.rebuildInspector() }
            })
            append(button(L("删除连接配置"),id:"collaboration-profile-delete") { [weak self] in
                guard let self,let window=self.view.window as? MainWindow else { return }
                let modal=HModal(title:L("删除连接配置"),width:480)
                modal.addBody(vWrappedLabel(L("删除后，仍引用此配置的成员必须重新选择配置才能启动；当前进程继续运行。"),font:.systemFont(ofSize:13),token:"text"))
                let errorLabel=vWrappedLabel("",font:.systemFont(ofSize:12),token:"red"); modal.addBody(errorLabel)
                modal.addFootBtn(L("取消"),accept:false); modal.addFootBtn(L("删除"),style:.danger,accept:true)
                modal.permitsDismissal={ accepted in
                    guard accepted else { return true }
                    do { try AgentTermTab.library.update { $0.profiles.removeAll { $0.id == selected.id } }; return true }
                    catch { errorLabel.stringValue=L("无法保存连接配置，请检查字段或重新打开以读取最新版本。"); return false }
                }
                modal.present(kind:"agent-profile-delete",in:window) { [weak self] accepted in if accepted { self?.rebuildInspector() } }
            })
        }
        if member.capabilities.modelFlag {
            let models=selected?.models ?? [],custom = !member.launch.modelID.isEmpty && !models.contains { $0.id == member.launch.modelID }
            let modelTitles=[L("沿用 CLI 当前模型")]+models.map { $0.name+" · "+$0.id }+(custom ? [member.launch.modelID] : [])
            let modelIndex=models.firstIndex(where:{ $0.id == member.launch.modelID }).map { $0+1 } ?? (custom ? modelTitles.count-1 : 0)
            popup(L("模型"),items:modelTitles,index:modelIndex,id:"collaboration-member-model-choice") { [weak self] index in
                guard index <= models.count else { return }
                self?.change { graph in if let i=graph.members.firstIndex(where:{ $0.id == id }) { graph.members[i].launch.modelID=index == 0 ? "" : models[index-1].id } }
            }
            if !models.isEmpty { caption(L("候选由用户配置，未经当前连接验证")) }
        }
        append(button(L("预览生效环境"),id:"collaboration-environment-preview") { [weak self] in self?.previewEnvironment(member,profile:selected) })
        if member.capabilities.connectionProbe {
            append(button(L("测试当前连接"),id:"collaboration-connection-test") { [weak self] in self?.testConnection(id) })
        }
        if !member.launch.modelID.isEmpty {
            do { _=try member.launch.environment(inherited:ProcessInfo.processInfo.environment,profile:selected?.variables ?? [],secret:{ _ in "<Vault>" }) }
            catch CollaborationError.modelConflict { caption(L("模型参数与环境变量或额外参数冲突，请选择一种来源")) }
            catch {}
        }
    }
    private func testConnection(_ memberID:UUID) {
        guard let window=view.window as? MainWindow else { return }
        let modal=HModal(title:L("测试当前连接"),width:620)
        let test=AgentConnectionTestView(prepare:{ [weak self] in
            guard let self,let member=self.editor.graph.members.first(where:{ $0.id==memberID }) else { throw CollaborationError.invalidConfiguration }
            let profile=member.launch.profileID != nil ? try AgentTermTab.library.read().profile(member.launch.profileID,tool:member.tool) : nil
            let request=try AgentConnectionRequest.prepare(tool:member.tool,configuration:member.launch,inherited:AgentTermTab.inheritedEnvironment,profile:profile?.variables,secret:AgentTermTab.credential)
            return (request,{ [weak self] in
                guard self?.editor.graph.members.first(where:{ $0.id==memberID })?.launch==member.launch else { return false }
                return member.launch.profileID==nil || (try? AgentTermTab.library.read().profile(member.launch.profileID,tool:member.tool))==profile
            })
        },onResize:{ [weak modal] in modal?.refitToContent() })
        modal.addBody(test.view);modal.addFootBtn(L("关闭"),accept:false);modal.present(kind:"agent-connection-test",in:window) { _ in test.cancel() }
    }
    private func previewEnvironment(_ member:Graph.Member,profile:AgentConnectionProfile?) {
        guard let window=view.window as? MainWindow else { return }
        let inherited=AgentLaunchPlan.terminalEnvironment(AgentTermTab.inheritedEnvironment)
        var values=Dictionary(uniqueKeysWithValues:inherited.map { ($0.key,(AgentLaunchConfiguration.Variable(key:$0.key,value:$0.value),L("继承环境"))) })
        for (variables,source) in [(profile?.variables ?? [],L("连接配置")),(member.launch.variables,L("成员覆盖"))] {
            for variable in variables where variable.enabled && (variable.removed || variable.value != nil || variable.secretID != nil) { values[variable.key]=(variable,source) }
        }
        let publicInherited=Set(["PATH","HOME","SHELL","LANG","LC_ALL","TERM","TERM_PROGRAM","COLORTERM"])
        let lines=values.keys.sorted().compactMap { key -> String? in
            guard let (value,source)=values[key] else { return nil }
            let display:String
            if value.removed { display=L("已移除") }
            else if value.secretID != nil || key.range(of:#"(?i)(TOKEN|PASSWORD|SECRET|KEY|CREDENTIAL|AUTH)"#,options:.regularExpression) != nil || (source == L("继承环境") && !publicInherited.contains(key) && !key.contains("MODEL")) { display="••••••" }
            else { display=String((value.value ?? "").prefix(256)) }
            return key+" · "+source+"\n"+display
        }
        let modal=HModal(title:L("预览生效环境"),width:620)
        modal.addBody(vWrappedLabel(lines.joined(separator:"\n\n"),font:.monospacedSystemFont(ofSize:12,weight:.regular),token:"text"))
        modal.addFootBtn(L("关闭"),accept:false); modal.present(kind:"agent-environment-preview",in:window) { _ in }
    }
    private func boundTab(_ binding:Graph.Binding) -> WsTab? {
        (NSApp.delegate as? App)?.mainWindows.flatMap(\.tabs).compactMap { $0 as? WsTab }.first { $0.id == binding.tabID }
    }
    private func boundName(_ binding:Graph.Binding) -> String? {
        guard let tab=boundTab(binding),let leaf=boundLeaf(binding) else { return nil }
        return tab.ws.isWorkspace ? leaf.title : tab.title
    }
    private func sessionChoices() -> [(Graph.Binding,String)] {
        ((NSApp.delegate as? App)?.mainWindows ?? []).flatMap(\.tabs).compactMap { $0 as? WsTab }.flatMap { tab in
            tab.ws.leavesList.compactMap { leaf -> (Graph.Binding,String)? in
                guard leaf.session?.alive == true,leaf is SSHTab || leaf is AgentTermTab || type(of:leaf) == TermTab.self else { return nil }
                let host=(leaf as? SSHTab)?.conn.hostId
                return (.init(tabID:tab.id,paneID:leaf.wsLeafId,hostID:host),(tab.ws.isWorkspace ? leaf.title : tab.title)+" · "+((leaf as? SSHTab)?.conn.shareHost ?? "Local"))
            }
        }
    }
    private func syncMemberNames() {
        let updates=editor.graph.members.compactMap { member -> (UUID,String)? in
            guard let binding=member.binding,let name=boundName(binding),name != member.name else { return nil }; return (member.id,name)
        }
        guard !updates.isEmpty else { return }
        change { graph in for (id,name) in updates { if let i=graph.members.firstIndex(where:{ $0.id == id }) { graph.members[i].name=name } } }
    }
    private func syncLaunchConfigurations() {
        for member in editor.graph.members {
            guard let binding=member.binding,let leaf=boundLeaf(binding) as? AgentTermTab,
                  leaf.channel == editor.graph.id,leaf.memberID == member.id else { continue }
            leaf.configure(member)
        }
    }
    @discardableResult func launchLocalMember(_ id:UUID) throws -> WsTab {
        guard let window=view.window as? MainWindow,let member=editor.graph.members.first(where:{ $0.id == id }),member.binding == nil else { throw AgentLaunchError.invalidArguments }
        let plan=try AgentTermTab.plan(tool:member.tool,configuration:member.launch)
        let leaf=AgentTermTab(channel:editor.graph.id,member:member),tab=WsTab(leaf:leaf)
        if let helperExecutable { leaf.hookExecutable=helperExecutable.path }
        var next=editor.graph
        guard let i=next.members.firstIndex(where:{ $0.id == id }) else { throw CollaborationError.invalidGraph }
        next.members[i].binding = .init(tabID:tab.id,paneID:leaf.wsLeafId)
        try next.validate(); try board.updateGraph(next); try editor.edit { $0=next }; refresh()
        window.appendTransferredTab(tab); tab.ws.layoutNow(); leaf.startPrepared(plan)
        return tab
    }
    private func addMember() {
        let member=Graph.Member(name:L("新成员")); change { $0.members.append(member) }
        if editor.graph.members.contains(where:{ $0.id == member.id }) { showMember(member.id) }
    }
    private func permissionMembers(_ states:[UUID:AgentAvailability]) -> [Graph.Member] {
        editor.graph.members.filter { member in
            guard member.binding != nil, let state=states[member.id] else { return false }
            return state.connected && state.input == .permission
        }
    }
    func memberMenu() -> NSMenu {
        let menu=NSMenu(); menu.addItem(withTitle:L("新建成员"),action:#selector(libraryNew),keyEquivalent:"").target=self
        let waiting=permissionMembers(board.snapshot.availability)
        if !waiting.isEmpty {
            menu.addItem(.separator())
            for member in waiting {
                let item=NSMenuItem(title:L("等待权限确认")+" · "+member.name,action:#selector(libraryPermission(_:)),keyEquivalent:"")
                item.image=hbIcon("lock",size:16,tint:Theme.dyn("red"))
                item.target=self
                item.representedObject=member.id
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        for member in editor.graph.members { let item=NSMenuItem(title:member.name,action:#selector(librarySelect(_:)),keyEquivalent:""); item.target=self; item.representedObject=member.id; menu.addItem(item) }
        return menu
    }
    private func showLibrary() {
        memberMenu().popUp(positioning:nil,at:.init(x:14,y:40),in:view)
    }
    @objc private func libraryPermission(_ item:NSMenuItem) {
        guard let id=item.representedObject as? UUID,
              let binding=permissionMembers(board.snapshot.availability).first(where:{ $0.id == id })?.binding else { return }
        focusMemberTerminal(id,binding)
    }
    @objc private func libraryNew() { addMember() }
    @objc private func librarySelect(_ item:NSMenuItem) { if let id=item.representedObject as? UUID { showMember(id) } }
    private func addWork(after:Bool = false,parallel:Bool = false) {
        let selected=canvas.selectedWork,point=canvas.viewport.world(.init(x:canvas.bounds.midX,y:canvas.bounds.midY))
        let work=Graph.Work(name:L("新工作"),position:.init(x:point.x-140,y:point.y-90))
        change { graph in
            graph.works.append(work)
            if let selected,after { try graph.connect(.init(from:selected,to:work.id)) }
            if let selected,parallel { for id in graph.upstream(selected) { try graph.connect(.init(from:id,to:work.id)) } }
        }
        if editor.graph.work(work.id) != nil { canvas.select(work.id) }
    }
}
