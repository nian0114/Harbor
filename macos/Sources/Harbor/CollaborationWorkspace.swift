import AppKit
import CHarbor
import HarborKit

private final class CollaborationSurface:NSView {
    var onCancel:(()->Void)?
    var onLayout:(()->Void)?
    override func layout() { onLayout?(); super.layout() }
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
    lazy var drawer=CollaborationBoardDrawer(board:board)
    let canvas:CollaborationCanvas
    private var editors:[Graph.Scenario:CollaborationEditor]
    private let scenes=ModalSegmentedControl(Graph.Scenario.allCases.map(\.localizedTitle),sizing:.content)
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
    private var runtimeTimer:Timer?
    private var closed=false
    private(set) var screenStates:[UUID:AgentScreenState]=[:]
    private weak var memberAvailability:NSTextField?
    private var takeoverButtons = [HBtn]()
    private var automaticMembers=Set<UUID>()
    private var receiptMembers=Set<UUID>()
    private var deliveryStatus=[UUID:String]()
    private var pendingDelivery=[UUID:()->Void]()
    private var sentTasks=Set<String>()
    var commandPasteboard:NSPasteboard = .general
    var snapshotStoreFactory: (() async throws -> SnapshotStore)?
    private(set) var editor:CollaborationEditor
    init(owner:WsTab,directory:URL? = nil) throws {
        self.owner=owner
        let initial=try Graph.preset(.discussion,id:owner.id,label:{ $0.localizedTitle },prompt:{ $0.defaultPrompt },goal:{ $0.defaultGoal })
        let board=try CollaborationBoard(directory:directory ?? Vault.shared.dataDir.appendingPathComponent("collaboration/"+owner.id.uuidString.lowercased()),initialGraph:initial)
        if board.snapshot.automatic { try board.setAutomatic(false) }
        let edit=try CollaborationEditor(board.snapshot.engine.graph)
        self.board=board; editor=edit; editors=[edit.graph.scenario:edit]
        canvas=CollaborationCanvas(editor:edit); view=CollaborationSurface(frame:.zero)
        super.init(); build()
        canvas.apply={ [weak self] change in self?.change(change) }
        canvas.onSelectWork={ [weak self] id in self?.showWork(id) }
        canvas.onSelectMember={ [weak self] id in self?.showMember(id) }
        canvas.onUndo={ [weak self] redo in self?.history(redo:redo) }
        canvas.onError={ [weak self] _ in self?.feedback() }
        (view as? CollaborationSurface)?.onCancel={ [weak canvas] in canvas?.cancelOperation(nil) }
        metadataObserver=NotificationCenter.default.addObserver(forName:SessionLayoutEvents.notification,object:nil,queue:.main) { [weak self] _ in self?.syncMemberNames() }
        let timer=Timer(timeInterval:0.75,repeats:true) { [weak self] _ in self?.synchronizeLocalRuntime() }
        runtimeTimer=timer; RunLoop.main.add(timer,forMode:.common)
        refresh()
    }
    deinit { runtimeTimer?.invalidate(); if let metadataObserver { NotificationCenter.default.removeObserver(metadataObserver) }; board.close() }
    func close() { closed=true; pendingDelivery.removeAll(); runtimeTimer?.invalidate(); runtimeTimer=nil;  board.close(); drawer.removeFromSuperview(); view.removeFromSuperview() }
    func showDesign() { view.isHidden=false; view.layoutSubtreeIfNeeded(); canvas.fit(); canvas.updateReturnMotion(); view.window?.makeFirstResponder(canvas) }
    func showTerminal() {
        view.isHidden=true; canvas.updateReturnMotion()
        if let owner { SessionRestoration.activateReopened(owner); owner.ws.updateCollaborationStage() }
        view.window?.makeFirstResponder(owner?.ws.focusedLeaf?.term)
    }
    var externalMember:Graph.Member? {
        editor.graph.members.first { member in
            guard let binding=member.binding,binding.tabID != owner?.id else { return false }
            return boundLeaf(binding)?.running == true
        }
    }
    func openOrAddMember() {
        if let member=externalMember,let binding=member.binding { focusMemberTerminal(member.id,binding) }
        else { showDesign(); addMember() }
    }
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
        let title=NSTextField(labelWithString:L("安排这件事"))
        title.font = .systemFont(ofSize:14.5,weight:.bold); title.hbText="text"
        let subtitle=NSTextField(labelWithString:L("先想清楚怎么做，再安排谁来做"))
        subtitle.font = .systemFont(ofSize:11); subtitle.hbText="text3"
        let heading=NSStackView(views:[title,subtitle])
        heading.orientation = .vertical; heading.alignment = .leading; heading.spacing=2
        for label in [title,subtitle] {
            label.lineBreakMode = .byTruncatingTail; label.maximumNumberOfLines=1
            label.toolTip=label.stringValue
            label.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
            label.widthAnchor.constraint(equalTo:heading.widthAnchor).isActive=true
        }
        heading.setContentHuggingPriority(.defaultLow,for:.horizontal)
        heading.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        heading.setAccessibilityIdentifier("collaboration-heading")
        scenes.target=self; scenes.action=#selector(sceneChanged); scenes.setAccessibilityIdentifier("collaboration-scenes")
        terminalButton.setAccessibilityIdentifier("collaboration-terminal"); terminalButton.onTap={ [weak self] in self?.showTerminal() }
        terminalButton.constrainToContent()
        scenes.setContentHuggingPriority(.required,for:.horizontal)
        scenes.setContentCompressionResistancePriority(.defaultHigh,for:.horizontal)
        // Pin the actions to the trailing edge so the heading gets all remaining space.
        let top=NSView()
        for child in [heading,scenes,terminalButton] {
            child.translatesAutoresizingMaskIntoConstraints=false
            top.addSubview(child)
            child.centerYAnchor.constraint(equalTo:top.centerYAnchor).isActive=true
        }
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo:top.leadingAnchor),
            scenes.leadingAnchor.constraint(equalTo:heading.trailingAnchor,constant:6),
            terminalButton.leadingAnchor.constraint(equalTo:scenes.trailingAnchor,constant:6),
            terminalButton.trailingAnchor.constraint(equalTo:top.trailingAnchor)])
        goal.target=self; goal.action=#selector(goalChanged); goal.setAccessibilityIdentifier("collaboration-goal")
        goalDelegate=CollaborationEditDelegate { [weak self] value in self?.change { $0.goal=value } }; goal.delegate=goalDelegate
        let goalBox=formField(goal,placeholder:L("输入协作目标与约束"))
        let content=NSView()
        for child in [canvas,inspector] {
            child.translatesAutoresizingMaskIntoConstraints=false; content.addSubview(child)
            child.topAnchor.constraint(equalTo:content.topAnchor).isActive=true
            child.bottomAnchor.constraint(equalTo:content.bottomAnchor).isActive=true
        }
        let drawerWidth=inspector.widthAnchor.constraint(equalToConstant:376)
        let trailing=canvas.trailingAnchor.constraint(equalTo:content.trailingAnchor)
        NSLayoutConstraint.activate([drawerWidth,trailing,canvas.leadingAnchor.constraint(equalTo:content.leadingAnchor),
            inspector.trailingAnchor.constraint(equalTo:content.trailingAnchor)])
        canvas.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        canvas.setContentHuggingPriority(.defaultLow,for:.horizontal)
        inspector.orientation = .vertical; inspector.alignment = .leading; inspector.spacing=0; inspector.wantsLayer=true; inspector.layer?.hbBg="sidebar"
        inspector.setAccessibilityIdentifier("collaboration-inspector")
        inspector.layer?.masksToBounds=false
        inspectorTitle.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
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
        let tools=NSStackView(views:[button("−",id:"collaboration-zoom-out") { [weak self] in self?.canvas.zoom(1/1.15) },button(L("适应画布"),id:"collaboration-fit") { [weak self] in self?.canvas.fit() },button("+",id:"collaboration-zoom-in") { [weak self] in self?.canvas.zoom(1.15) }]); tools.spacing=5
        let editing=NSStackView(views:[button(L("加一步"),id:"collaboration-add") { [weak self] in self?.addWork() },button(L("加下一步"),id:"collaboration-next") { [weak self] in self?.addWork(after:true) },button(L("加并行步"),id:"collaboration-parallel") { [weak self] in self?.addWork(parallel:true) },button("↶",id:"collaboration-undo") { [weak self] in self?.history(redo:false) },button("↷",id:"collaboration-redo") { [weak self] in self?.history(redo:true) },button(L("整理布局"),id:"collaboration-arrange") { [weak self] in self?.change { try $0.arrange() }; self?.canvas.fit() }]); editing.spacing=5
        var toolCenters=[NSLayoutConstraint]()
        for (bar,topEdge) in [(tools,true),(editing,false)] {
            let surface=NSVisualEffectView(); surface.material = .sidebar; surface.blendingMode = .withinWindow; surface.state = .active; surface.wantsLayer=true; surface.layer?.cornerRadius=18
            surface.translatesAutoresizingMaskIntoConstraints=false; bar.translatesAutoresizingMaskIntoConstraints=false; surface.addSubview(bar); canvas.addSubview(surface)
            let center=surface.centerXAnchor.constraint(equalTo:canvas.centerXAnchor)
            toolCenters.append(center)
            NSLayoutConstraint.activate([bar.leadingAnchor.constraint(equalTo:surface.leadingAnchor,constant:8),bar.trailingAnchor.constraint(equalTo:surface.trailingAnchor,constant:-8),bar.topAnchor.constraint(equalTo:surface.topAnchor,constant:5),bar.bottomAnchor.constraint(equalTo:surface.bottomAnchor,constant:-5),center,topEdge ? surface.topAnchor.constraint(equalTo:canvas.topAnchor,constant:12) : surface.bottomAnchor.constraint(equalTo:canvas.bottomAnchor,constant:-12)])
        }
        (view as? CollaborationSurface)?.onLayout = { [weak self] in
            guard let self else { return }
            let overlay=DesktopViewport.width(of:self.view)<=1080
            let width:CGFloat=overlay ? min(360,self.view.bounds.width) : 376
            let inset=self.inspector.isHidden || overlay ? 0 : -width
            if drawerWidth.constant != width { drawerWidth.constant=width }
            if trailing.constant != inset { trailing.constant=inset }
            // Leave the full canvas under the overlay, with tools in its exposed area.
            let offset=overlay && !self.inspector.isHidden ? -width/2 : 0
            for center in toolCenters where center.constant != offset { center.constant=offset }
            guard let layer=self.inspector.layer else { return }
            layer.shadowColor=Theme.RGBA(overlay ? 0x0a1620 : 0x0c1e28).color.cgColor
            layer.shadowOffset=CGSize(width:overlay ? -12 : -6,height:0)
            layer.shadowRadius=overlay ? 16 : 12; layer.shadowOpacity=overlay ? 0.24 : 0.06
        }
        members.orientation = .horizontal; members.spacing=6; members.edgeInsets = .init(top:2,left:2,bottom:4,right:24); members.translatesAutoresizingMaskIntoConstraints=false
        poolScroll.drawsBackground=false; poolScroll.hasHorizontalScroller=true; poolScroll.scrollerStyle = .overlay; poolScroll.horizontalScroller=CollaborationScroller(); poolScroll.documentView=members
        members.heightAnchor.constraint(equalTo:poolScroll.contentView.heightAnchor).isActive=true
        members.widthAnchor.constraint(greaterThanOrEqualTo:poolScroll.contentView.widthAnchor).isActive=true
        let add=button(L("新建成员"),id:"collaboration-new-member") { [weak self] in self?.addMember() }
        let library=button(L("成员库"),id:"collaboration-members") { [weak self] in self?.showLibrary() }
        libraryButton=library
        let bottom=NSStackView(views:[add,library,poolScroll]); bottom.spacing=14; bottom.edgeInsets = .init(top:8,left:18,bottom:8,right:18)
        // A permanent horizontal scroller takes height away from the member chips.
        let preferredHeight=bottom.heightAnchor.constraint(equalToConstant:56)
        preferredHeight.priority = .defaultHigh
        for child in [top,goalBox,content,bottom] { child.translatesAutoresizingMaskIntoConstraints=false; view.addSubview(child) }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo:view.topAnchor,constant:8),top.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:14),top.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-14),top.heightAnchor.constraint(equalToConstant:38),
            goalBox.leadingAnchor.constraint(equalTo:top.leadingAnchor),goalBox.trailingAnchor.constraint(equalTo:top.trailingAnchor),goalBox.topAnchor.constraint(equalTo:top.bottomAnchor,constant:6),
            content.topAnchor.constraint(equalTo:goalBox.bottomAnchor,constant:8),content.leadingAnchor.constraint(equalTo:view.leadingAnchor),content.trailingAnchor.constraint(equalTo:view.trailingAnchor),content.bottomAnchor.constraint(equalTo:bottom.topAnchor),
            bottom.leadingAnchor.constraint(equalTo:view.leadingAnchor),bottom.trailingAnchor.constraint(equalTo:view.trailingAnchor),bottom.bottomAnchor.constraint(equalTo:view.bottomAnchor),
            bottom.heightAnchor.constraint(greaterThanOrEqualToConstant:56),preferredHeight])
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
        let scene=Graph.Scenario.allCases[scenes.selectedIndex]
        do {
            guard canvas.finishInlineEditing() else { throw CollaborationError.invalidGraph }
            guard board.snapshot.engine.runs.values.allSatisfy({ $0.tickets.isEmpty }) else { throw CollaborationError.invalidGraph }
            let next=try editors[scene] ?? CollaborationEditor(Graph.preset(scene,id:editor.graph.id,label:{ $0.localizedTitle },prompt:{ $0.defaultPrompt },goal:{ $0.defaultGoal }))
            try board.updateGraph(next.graph); editors[editor.graph.scenario]=editor; editor=next; editors[scene]=next; canvas.editor=next
            selectedWork=nil; selectedMember=nil; synchronizeLocalRuntime(); refresh(); fitAfterLayout()
        } catch { scenes.selectedIndex=Graph.Scenario.allCases.firstIndex(of:editor.graph.scenario) ?? 0; feedback() }
    }
    @objc private func goalChanged() { let value=goal.stringValue; change { $0.goal=value } }
    private func refresh() {
        canvas.reconcileSelection()
        goal.stringValue=editor.graph.goal; scenes.selectedIndex=Graph.Scenario.allCases.firstIndex(of:editor.graph.scenario) ?? 0
        for child in members.arrangedSubviews { members.removeArrangedSubview(child); child.removeFromSuperview() }
        for member in editor.graph.members {
            let chip=CollaborationMemberChip(name:member.name,channel:editor.graph.id,member:member.id,bound:member.binding != nil)
            chip.setAccessibilityIdentifier("collaboration-member-"+member.id.uuidString); chip.onTap={ [weak self] in self?.showMember(member.id) }
            if let binding=member.binding {
                chip.onPermissionRequest={ [weak self] in
                    guard let self, self.screenStates[member.id] == .permission else { return }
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
        memberAvailability=nil
        takeoverButtons.removeAll()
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
        for case let chip as CollaborationMemberChip in members.arrangedSubviews {
            let selected = !inspector.isHidden && chip.memberID == selectedMember
            chip.style = selected ? .primary : .gray
            chip.setAccessibilitySelected(selected)
        }
        view.needsLayout=true
        if view.window != nil {
            view.layoutSubtreeIfNeeded(); inspectorScroll.contentView.scroll(to:origin); inspectorScroll.reflectScrolledClipView(inspectorScroll.contentView)
        }
    }
    private func workFields(_ work:Graph.Work) {
        let id=work.id
        field(L("工作名称"),value:work.name,id:"collaboration-work-name") { [weak self] value in self?.editWork(id) { $0.name=value } }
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
            guard let self,let window=self.view.window as? MainWindow,
                  let prompt=self.editor.graph.manualPrompt(workID:id,memberID:memberID) else { return }
            let modal=HModal(title:L("任务说明"),icon:"clipboard",width:520)
            modal.addBody(vWrappedLabel(prompt,font:.systemFont(ofSize:13),token:"text"))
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
    @MainActor private func handoff(_ id: UUID, label: NSTextField, work: Graph.Work? = nil, recover: Bool = false) {
        guard let window = view.window else { return }
        let initial = editor.graph
        func item(_ member: Graph.Member) -> SnapshotPanel.Member? {
            guard let binding = member.binding, let leaf = boundLeaf(binding), let session = leaf.session,
                  session.alive, (leaf as? SSHTab)?.conn.hostId == binding.hostID,
                  !(leaf is SSHTab && binding.hostID == nil) else { return nil }
            let endpoint = (leaf as? SSHTab)?.conn.verifiedEndpointIdentity ?? ""
            guard binding.hostID == nil || !endpoint.isEmpty else { return nil }
            let identity = session.inputIdentity
            return .init(name:member.name,directory:member.launch.directory,host:binding.hostID,endpoint:endpoint,
                         valid:{ [weak self,weak session] in
                guard let self, !self.closed, let session, session.alive,
                      self.editor.graph.members.first(where:{ $0.id == member.id })?.binding == binding,
                      self.boundLeaf(binding)?.session === session,session.inputIdentity == identity else { return false }
                if let work {
                    guard self.editor.graph.id == initial.id, self.editor.graph.goal == initial.goal,
                          self.editor.graph.work(work.id) == work else { return false }
                }
                return (self.boundLeaf(binding) as? SSHTab)?.conn.verifiedEndpointIdentity ?? "" == endpoint
            },focus:{ [weak self] in self?.focusMemberTerminal(member.id,binding) })
        }
        let members = editor.graph.members
        guard let current = members.first(where:{ $0.id == id }), let source = item(current) else {
            label.stringValue = L("连接已断开"); return
        }
        let candidates = members.compactMap { member -> (UUID,SnapshotPanel.Member)? in
            guard member.id != id, member.binding != current.binding,
                  work?.assignments.contains(where:{ $0.memberID == member.id }) != true,
                  let target=item(member) else { return nil }
            return (member.id,target)
        }
        let tasks = (work.map { [$0] } ?? editor.graph.works).compactMap { work -> (String,String)? in
            guard let text = editor.graph.manualPrompt(workID:work.id,memberID:id) else { return nil }
            return (work.name,text)
        }
        let panel=SnapshotPanel(source:source,targets:candidates.map { $0.1 },window:window,tasks:tasks,pasteboard:commandPasteboard) { [weak label] text in label?.stringValue = text }
        if let snapshotStoreFactory { panel.makeStore = snapshotStoreFactory }
        if recover { Task { await panel.presentRecovery() }; return }
        if let work {
            guard tasks.count == 1,source.valid() else { label.stringValue=L("任务已变化，未转交"); return }
            panel.reassign = { [weak self] index in
                guard let self,candidates.indices.contains(index),source.valid(),candidates[index].1.valid() else { throw CollaborationError.invalidGraph }
                let replacement=candidates[index].0
                try self.applyGraph { graph in
                    guard let w=graph.works.firstIndex(where:{ $0 == work }),
                          let a=work.assignments.firstIndex(where:{ $0.memberID == id }) else { throw CollaborationError.invalidGraph }
                    graph.works[w].assignments[a].memberID=replacement
                    if work.leaderID == id { graph.works[w].leaderID=replacement }
                }
            }
        }
        panel.present()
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
            append(button(L("新建 SSH 终端"),id:"collaboration-member-ssh") { [weak self] in
                self?.chooseSSHHost(id)
            })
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
        updateCommunicationStatus()
        if member.binding != nil {
            let paused=board.snapshot.availability[id]?.paused == true
            append(button(paused ? L("恢复屏幕监控") : L("暂停屏幕监控"),id:"collaboration-monitor-toggle") { [weak self] in
                guard let self,!self.closed,self.selectedMember == id else { return }
                do {
                    try self.board.setPaused(member:member,paused:!paused,at:Date())
                    if !paused { self.stopDelivery(id) }
                    self.synchronizeLocalRuntime()
                    self.rebuildInspector()
                } catch { self.memberAvailability?.stringValue=L("监控状态更新失败") }
            })
        }
        if member.binding != nil {
            let mode=NSSegmentedControl(labels:[L("人工派发"),L("自动派发")],trackingMode:.selectOne,target:self,action:#selector(controlAction(_:)))
            mode.setAccessibilityIdentifier("collaboration-dispatch-mode")
            mode.selectedSegment=automaticMembers.contains(id) ? 1 : 0
            actions[ObjectIdentifier(mode)]={ [weak self,weak mode] in
                guard let self,let mode,self.selectedMember==id else { return }
                if mode.selectedSegment==1 { self.automaticMembers.insert(id) }
                else { self.stopDelivery(id) }
                self.rebuildInspector()
            }
            append(mode)
            if automaticMembers.contains(id) {
                let check=NSButton(checkboxWithTitle:L("按屏幕回执推进工作"),target:self,action:#selector(controlAction(_:)))
                check.setAccessibilityIdentifier("collaboration-receipt")
                check.state=receiptMembers.contains(id) ? .on : .off
                check.isEnabled=pendingDelivery[id]==nil
                actions[ObjectIdentifier(check)]={ [weak self,weak check] in
                    if check?.state == .on { self?.receiptMembers.insert(id) }
                    else { self?.receiptMembers.remove(id) }
                }
                append(check)
            }
            if let message=deliveryStatus[id] { caption(message) }
        }
        for work in editor.graph.works where work.assignments.contains(where:{ $0.memberID == id }) {
            let transfer=button(String(format:L("转交任务 · %@"),work.name),id:"collaboration-transfer-"+work.id.uuidString) { [weak self] in
                Task { @MainActor in
                    guard let self,self.selectedMember == id,let label=self.memberAvailability else { return }
                    self.handoff(id,label:label,work:work)
                }
            }
            transfer.isHidden=screenStates[id] != .limited
            takeoverButtons.append(transfer)
            append(transfer)
            if automaticMembers.contains(id),member.binding != nil {
                let send=button(String(format:L("派发任务 · %@"),work.name),id:"collaboration-send-"+work.id.uuidString) { [weak self] in
                    self?.confirmDelivery(member,work)
                }
                send.isEnabled=pendingDelivery[id]==nil
                append(send)
            }
            append(button(String(format:L("复制任务 · %@"),work.name),id:"collaboration-copy-"+work.id.uuidString) { [weak self] in
                guard let self,!self.closed,self.selectedMember==id,
                      let text=self.editor.graph.manualPrompt(workID:work.id,memberID:id),!text.isEmpty else { return }
                self.commandPasteboard.clearContents()
                self.commandPasteboard.setString(text,forType:.string)
            })
            append(button(work.name,id:"collaboration-member-work-"+work.id.uuidString) { [weak self] in self?.canvas.select(work.id) })
        }
        if member.binding != nil {
            let label = vWrappedLabel("",font:.systemFont(ofSize:12),token:"text2")
            append(button(L("交接工作区"),id:"collaboration-handoff") { [weak self] in
                Task { @MainActor in self?.handoff(id,label:label) }
            })
            append(button(L("恢复工作区"),id:"collaboration-recover") { [weak self] in
                Task { @MainActor in self?.handoff(id,label:label,recover:true) }
            })
            append(label)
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
    private func stopDelivery(_ id:UUID) {
        automaticMembers.remove(id)
        receiptMembers.remove(id)
        if pendingDelivery.removeValue(forKey:id) != nil { deliveryStatus[id]=L("已停止，请核对终端") }
    }
    private func confirmDelivery(_ member:Graph.Member,_ work:Graph.Work) {
        let id=member.id,graph=editor.graph
        guard let window=view.window,let binding=member.binding,let leaf=boundLeaf(binding),
              let session=leaf.session,var text=graph.manualPrompt(workID:work.id,memberID:id),
              let run=board.snapshot.engine.runs[work.id] else { return }
        let receipt=receiptMembers.contains(id) ? UUID() : nil
        if let receipt {
            guard work.assignments.contains(where:{ $0.memberID==id && $0.duty == .participant }) else {
                deliveryStatus[id]=L("按需成员请使用人工判定");rebuildInspector();return
            }
            text+="\n\n"+L("最终回复末行只写以下编号、一个空格和结果。")+"\n"
            text+=L("结果为 pass、fail 或 blocked。")+"\nHB-"+receipt.uuidString
        }
        let key=[graph.id.uuidString,id.uuidString,work.id.uuidString,String(run.round),String(run.discussionRound)].joined(separator:"/")
        let endpoint=(leaf as? SSHTab)?.conn.verifiedEndpointIdentity
        let remote=leaf is SSHTab
        guard !sentTasks.contains(key),!remote || endpoint?.isEmpty==false,
              let delivery=TerminalTaskDelivery(session:session,tool:member.tool,remote:remote,text:text,receipt:receipt) else {
            deliveryStatus[id]=L("无法确认终端或任务已派发")
            rebuildInspector();return
        }
        let modal=HModal(title:L("确认自动派发"),width:520)
        let destination=remote ? "SSH · "+(binding.hostID ?? "") : L("本地")
        modal.addBody(vWrappedLabel(member.name+" · "+destination,font:.systemFont(ofSize:13),token:"text"))
        let preview=NSTextView(),scroll=NSScrollView()
        preview.isEditable=false;preview.string=text;preview.autoresizingMask=[.width]
        scroll.documentView=preview;scroll.hasVerticalScroller=true
        scroll.heightAnchor.constraint(equalToConstant:150).isActive=true
        modal.addBody(scroll)
        let retry=NSButton(checkboxWithTitle:L("检查退回后在原终端重投一次"),target:nil,action:nil)
        retry.setAccessibilityIdentifier("collaboration-retry-once")
        if receipt != nil { modal.addBody(retry) }
        let standby=NSPopUpButton()
        standby.setAccessibilityIdentifier("collaboration-standby")
        standby.addItem(withTitle:L("限流时不自动接替"))
        var choices=[(Graph.Member,String?,TerminalTaskDelivery,UUID)]()
        if let receipt,work.assignments.count==1 {
            for other in graph.members where other.id != id && automaticMembers.contains(other.id) && pendingDelivery[other.id]==nil {
                let token=UUID()
                guard let target=other.binding,target != binding,let tab=boundLeaf(target),
                      let alternate=tab.session,alternate !== session,
                      let task=TerminalTaskDelivery(session:alternate,tool:other.tool,remote:tab is SSHTab,
                        text:text.replacingOccurrences(of:receipt.uuidString,with:token.uuidString),receipt:token,expires:delivery.expires) else { continue }
                let address=(tab as? SSHTab)?.conn.verifiedEndpointIdentity
                guard !(tab is SSHTab) || address?.isEmpty==false else { continue }
                choices.append((other,address,task,token))
                standby.addItem(withTitle:"\(choices.count) · "+other.name+" · "+(target.hostID ?? L("本地")))
            }
            if !choices.isEmpty { modal.addBody(formLabeledGroup(L("限流接替一次（仅任务）"),input:formField(standby))) }
        }
        modal.addFootBtn(L("取消"),accept:false)
        modal.addFootBtn(L("粘贴并提交"),style:.primary,accept:true,id:"collaboration-confirm-send")
        modal.present(kind:"collaboration-send",in:window) { [weak self,weak session] accepted in
            guard accepted,let self,!self.closed,self.automaticMembers.contains(id),
                  self.pendingDelivery[id]==nil,!self.sentTasks.contains(key) else { return }
            var retryOnce=receipt != nil && retry.state == .on
            let index=standby.indexOfSelectedItem-1
            let backup=choices.indices.contains(index) ? choices[index] : nil
            var awaitingRepair=false
            var delivery=delivery,receipt=receipt,run=run,key=key
            self.pendingDelivery[id]={ [weak self,weak session] in
                guard let self else { return }
                let snapshot=self.board.snapshot
                let current=self.boundLeaf(binding)
                var result=TerminalTaskDelivery.Result.stopped
                if awaitingRepair {
                    guard let session,current?.session === session,delivery.stillBound(to:session),
                          self.editor.graph==graph,snapshot.availability[id]?.paused != true,
                          (current as? SSHTab)?.conn.verifiedEndpointIdentity == endpoint,
                          let latest=snapshot.engine.runs[work.id] else {
                        self.stopDelivery(id)
                        self.rebuildInspector()
                        return
                    }
                    if latest.round==run.round && latest.discussionRound==run.discussionRound { return }
                    let nextID=UUID()
                    guard latest.round==run.round+1,latest.repairMessageIDs?.isEmpty==false,
                          let oldID=receipt,let next=TerminalTaskDelivery(session:session,tool:member.tool,remote:remote,
                          text:text.replacingOccurrences(of:oldID.uuidString,with:nextID.uuidString),receipt:nextID,expires:delivery.expires) else {
                        self.stopDelivery(id)
                        self.rebuildInspector()
                        return
                    }
                    receipt=nextID;delivery=next;run=latest;awaitingRepair=false
                    key=[graph.id.uuidString,id.uuidString,work.id.uuidString,String(run.round),String(run.discussionRound)].joined(separator:"/")
                }
                if let session,current?.session === session,self.editor.graph==graph,
                   let latest=snapshot.engine.runs[work.id],latest.round==run.round,latest.discussionRound==run.discussionRound,
                   latest.phase == .waiting || latest.phase == .running,
                   !latest.results.contains(where:{ $0.memberID==id }),
                   !snapshot.engine.runs.values.contains(where:{ $0.tickets.contains { $0.memberID==id } }),
                   snapshot.availability[id]?.paused != true,
                   (current as? SSHTab)?.conn.hostId == binding.hostID,
                   (current as? SSHTab)?.conn.verifiedEndpointIdentity == endpoint {
                    let ready=graph.upstream(work.id).allSatisfy { snapshot.engine.runs[$0]?.phase == .passed }
                    result=delivery.advance(session,ready:ready)
                    if !ready,result == .waiting {
                        self.deliveryStatus[id]=L("已排队，等待上游通过")
                    }
                }
                switch result {
                case .limited:
                    self.pendingDelivery[id]=nil
                    self.deliveryStatus[id]=L("已停止，请核对终端")
                    if let backup,let session {
                        self.takeOver(backup,source:member,session:session,original:delivery,work:work,graph:graph,run:run)
                    }
                case .waiting: return
                case .pasted:
                    self.sentTasks.insert(key)
                    self.deliveryStatus[id]=L("已粘贴，等待核对回显")
                case .received(let verdict):
                    guard let receipt else { return }
                    do {
                        try self.board.recordTerminalResult(graph:graph,workID:work.id,round:run.round,member:id,receipt:receipt,verdict:verdict)
                        self.deliveryStatus[id]=String(format:L("已登记回执 · %@"),verdict.rawValue)
                        if retryOnce && verdict == .pass {
                            awaitingRepair=true
                            retryOnce=false
                            self.deliveryStatus[id]=L("已交付，等待检查退回")
                        }
                        self.refresh()
                    } catch { self.deliveryStatus[id]=L("已停止，请核对终端") }
                    if !awaitingRepair { self.pendingDelivery[id]=nil }
                case .submitted,.stopped:
                    if result == .stopped || receipt==nil { self.pendingDelivery[id]=nil }
                    self.deliveryStatus[id]=result == .submitted ? L("已提交，等待成员反馈") : L("已停止，请核对终端")
                }
                if self.selectedMember==id { self.rebuildInspector() }
            }
            self.pendingDelivery[id]?()
            if self.selectedMember==id { self.rebuildInspector() }
        }
    }
    private func takeOver(_ choice:(Graph.Member,String?,TerminalTaskDelivery,UUID),
                          source:Graph.Member,session:Session,original:TerminalTaskDelivery,
                          work:Graph.Work,graph:Graph,run:CollaborationEngine.Run) {
        let (member,endpoint,task,token)=choice
        let id=member.id
        guard let binding=member.binding,let origin=source.binding,automaticMembers.contains(id),
              pendingDelivery[id]==nil,run.results.isEmpty else { return }
        var expected=graph,round=run.round
        var transferred=false
        pendingDelivery[id]={ [weak self,weak session] in
            guard let self else { return }
            let snapshot=self.board.snapshot
            let tab=self.boundLeaf(binding)
            var outcome=TerminalTaskDelivery.Result.stopped
            let sourceValid=transferred || (self.automaticMembers.contains(source.id) &&
                session.map { self.boundLeaf(origin)?.session === $0 && original.stillBound(to:$0) } == true)
            if sourceValid,self.editor.graph==expected,self.automaticMembers.contains(id),
               snapshot.availability[id]?.paused != true,
               let latest=snapshot.engine.runs[work.id],latest.round==round,
               latest.phase == .waiting || latest.phase == .running,latest.results.isEmpty,
               latest.tickets.isEmpty,expected.upstream(work.id).allSatisfy({ snapshot.engine.runs[$0]?.phase == .passed }),
               let target=tab?.session,(tab as? SSHTab)?.conn.hostId==binding.hostID,
               (tab as? SSHTab)?.conn.verifiedEndpointIdentity==endpoint {
                outcome=task.advance(target)
            }
            switch outcome {
            case .waiting: return
            case .pasted: self.deliveryStatus[id]=L("已粘贴，等待核对回显")
            case .submitted:
                // applyGraph synchronizes all pending deliveries; never re-enter this one.
                let resume=self.pendingDelivery.removeValue(forKey:id)
                do {
                    try self.applyGraph { graph in
                        guard let i=graph.works.firstIndex(of:work) else { throw CollaborationError.staleRound }
                        graph.works[i].assignments[0].memberID=id
                        if work.leaderID==source.id { graph.works[i].leaderID=id }
                    }
                    expected=self.editor.graph
                    guard let updated=self.board.snapshot.engine.runs[work.id] else { throw CollaborationError.staleRound }
                    round=updated.round
                    transferred=true
                    self.sentTasks.insert([graph.id.uuidString,id.uuidString,work.id.uuidString,String(round),String(updated.discussionRound)].joined(separator:"/"))
                    self.pendingDelivery[id]=resume
                    self.deliveryStatus[id]=L("已提交，等待成员反馈")
                    self.deliveryStatus[source.id]=String(format:L("已转交给 %@"),member.name)
                } catch { self.deliveryStatus[id]=L("已提交但分工更新失败，请核对终端") }
            case .received(let verdict):
                self.pendingDelivery[id]=nil
                do {
                    try self.board.recordTerminalResult(graph:expected,workID:work.id,round:round,member:id,receipt:token,verdict:verdict)
                    self.deliveryStatus[id]=String(format:L("已登记回执 · %@"),verdict.rawValue)
                    self.refresh()
                } catch { self.deliveryStatus[id]=L("已停止，请核对终端") }
            case .limited,.stopped:
                self.pendingDelivery[id]=nil
                self.deliveryStatus[id]=L("已停止，请核对终端")
            }
            self.rebuildInspector()
        }
        pendingDelivery[id]?()
    }
    func synchronizeLocalRuntime() {
        guard !closed else { return }
        if view.isHidden && !drawer.isHiddenOrHasHiddenAncestor { drawer.refresh() }
        for advance in Array(pendingDelivery.values) { advance() }
        var next:[UUID:AgentScreenState]=[:]
        let availability=board.snapshot.availability
        for member in editor.graph.members {
            guard let binding=member.binding else { continue }
            next[member.id] = .disconnected
            guard let leaf=boundLeaf(binding),let session=leaf.session,session.alive,
                  (leaf as? SSHTab)?.conn.hostId == binding.hostID else { continue }
            if availability[member.id]?.paused == true { next[member.id] = .paused; continue }
            var rows:Int32=0,cols:Int32=0
            hb_vt_size(session.vt,&rows,&cols)
            next[member.id] = .unknown
            guard rows>0,cols>0,let text=hb_vt_get_text(session.vt,0,0,rows-1,cols-1,false) else { continue }
            defer { free(text) }
            next[member.id]=AgentScreenState.detect(String(cString:text))
        }
        if screenStates != next {
            screenStates=next; updateCommunicationStatus(); owner?.ws.updateCollaborationStage()
        }
    }
    private func updateMemberChips() {
        let states=screenStates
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
            chip.updateScreen(states[chip.memberID])
        }
    }
    private func updateCommunicationStatus() {
        updateMemberChips()
        if let id=selectedMember {
            memberAvailability?.stringValue=screenStates[id]?.displayText ?? L("计划成员 · 尚未绑定终端")
            for button in takeoverButtons { button.isHidden=screenStates[id] != .limited }
        }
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
        if !member.launch.modelID.isEmpty {
            do { _=try member.launch.environment(inherited:ProcessInfo.processInfo.environment,profile:selected?.variables ?? [],secret:{ _ in "<Vault>" }) }
            catch CollaborationError.modelConflict { caption(L("模型参数与环境变量或额外参数冲突，请选择一种来源")) }
            catch {}
        }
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
    private func chooseSSHHost(_ id:UUID) {
        guard let window=view.window else { return }
        let store=HostStore()
        store.reload()
        let hosts=store.hosts.filter { $0.proto == "ssh" }.sorted { $0.label < $1.label }
        guard !hosts.isEmpty else { terminalInputFeedback(L("没有可用的 SSH 主机"),in:view); return }
        let modal=HModal(title:L("新建 SSH 终端"),width:480)
        let picker=NSPopUpButton()
        picker.setAccessibilityIdentifier("collaboration-ssh-host")
        for (i,host) in hosts.enumerated() {
            picker.addItem(withTitle:"\(i+1) · \(host.label) · \(host.user)@\(host.address):\(host.port)")
        }
        modal.addBody(formLabeledGroup(L("SSH 主机"),input:formField(picker)))
        modal.addFootBtn(L("取消"),accept:false)
        modal.addFootBtn(L("连接"),style:.primary,accept:true,id:"collaboration-ssh-connect")
        modal.present(kind:"collaboration-ssh",in:window) { [weak self] accepted in
            guard accepted,let self,hosts.indices.contains(picker.indexOfSelectedItem) else { return }
            let host=hosts[picker.indexOfSelectedItem]
            do { try self.launchSSHMember(id,host:host) } catch { self.feedback() }
        }
    }
    @discardableResult func launchSSHMember(_ id:UUID,host:HostRec) throws -> WsTab {
        let store=HostStore()
        store.reload()
        guard !closed,let window=view.window as? MainWindow,
              store.hosts.contains(where:{ $0.id == host.id && $0.proto == "ssh" && $0.address == host.address &&
                  $0.user == host.user && $0.port == host.port }) else { throw CollaborationError.invalidGraph }
        let leaf=SSHTab(hostId:host.id,quickTarget:nil,window:window,title:host.label)
        leaf.conn.useStandardSSH()
        leaf.suppressStartupSnippet=true
        let tab=WsTab(leaf:leaf)
        try applyGraph { graph in
            guard let i=graph.members.firstIndex(where:{ $0.id == id }),graph.members[i].binding == nil
                else { throw CollaborationError.invalidGraph }
            graph.members[i].binding = .init(tabID:tab.id,paneID:leaf.wsLeafId,hostID:host.id)
            graph.members[i].launch.directory = ""
        }
        window.appendTransferredTab(tab)
        tab.ws.layoutNow()
        leaf.startSession()
        return tab
    }
    @discardableResult func launchLocalMember(_ id:UUID) throws -> WsTab {
        guard let window=view.window as? MainWindow,let member=editor.graph.members.first(where:{ $0.id == id }),member.binding == nil else { throw AgentLaunchError.invalidArguments }
        let plan=try AgentTermTab.plan(tool:member.tool,configuration:member.launch)
        let leaf=AgentTermTab(channel:editor.graph.id,member:member),tab=WsTab(leaf:leaf)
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
    private func permissionMembers(_ states:[UUID:AgentScreenState]) -> [Graph.Member] {
        editor.graph.members.filter { member in
            guard member.binding != nil, let state=states[member.id] else { return false }
            return state == .permission
        }
    }
    func memberMenu() -> NSMenu {
        let menu=NSMenu(); menu.addItem(withTitle:L("新建成员"),action:#selector(libraryNew),keyEquivalent:"").target=self
        let waiting=permissionMembers(screenStates)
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
              let binding=permissionMembers(screenStates).first(where:{ $0.id == id })?.binding else { return }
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
