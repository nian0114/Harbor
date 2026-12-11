import AppKit
import HarborKit

private final class CollaborationWorkElement:NSAccessibilityElement {
    var press:(()->Void)?
    override func accessibilityPerformPress() -> Bool { press?(); return press != nil }
}

final class CollaborationCanvas:NSView,NSTextFieldDelegate {
    typealias Graph = CollaborationGraph
    enum Link:Equatable { case pass(Graph.Edge),rework(UUID,UUID) }
    enum Inline { case name,concurrency,rounds,retries }
    var editor:CollaborationEditor { didSet { selectedWork=nil; selectedLink=nil; needsDisplay=true } }
    var apply:((@escaping (inout Graph)throws->Void)->Void)?
    var onSelectWork:((UUID?)->Void)?,onSelectMember:((UUID)->Void)?,onChanged:(()->Void)?,onError:((Error)->Void)?
    private(set) var viewport = CollaborationViewport()
    private(set) var selectedWork:UUID?,selectedLink:Link?
    private var pending:(UUID,Bool)?,previewPoint:CGPoint?,insertion:Graph.Edge?
    private var dragKind = 0,dragWork:UUID?,dragMember:UUID?,dragSource:UUID?,start = CGPoint.zero,originalPan = CGPoint.zero,originalPosition = Graph.Point()
    private var movingPosition:Graph.Point?,moved = false
    private var hoverMember:UUID?,hoverLink:Link?,tracking:NSTrackingArea?,themeObserver:NSObjectProtocol?
    private var inline:NSTextField?,inlineTarget:(UUID,Inline)?
    override var isFlipped:Bool { true }
    override var acceptsFirstResponder:Bool { true }
    init(editor:CollaborationEditor) {
        self.editor=editor; super.init(frame:.zero); wantsLayer=true
        setAccessibilityIdentifier("collaboration-canvas"); setAccessibilityRole(.group); setAccessibilityLabel(L("工作关系画布"))
        themeObserver = NotificationCenter.default.addObserver(forName:.init("hb.app.theme"),object:nil,queue:.main) { [weak self] _ in self?.needsDisplay=true }
    }
    required init?(coder:NSCoder) { nil }
    deinit { if let themeObserver { NotificationCenter.default.removeObserver(themeObserver) } }
    private var graph:Graph {
        var value = editor.graph
        if let id = dragWork,let position = movingPosition,let i = value.works.firstIndex(where:{ $0.id == id }) { value.works[i].position=position }
        return value
    }
    static func rect(_ work:Graph.Work) -> CGRect {
        .init(x:work.position.x,y:work.position.y,width:work.designWidth,height:work.designHeight)
    }
    private func body(_ work:Graph.Work) -> CGRect {
        let r = Self.rect(work); return work.kind == .discussion ? .init(x:r.minX,y:r.minY+240,width:r.width,height:110) : r
    }
    private func avatars(_ work:Graph.Work) -> [(Graph.Assignment,CGRect)] {
        let r = Self.rect(work)
        if work.kind == .discussion {
            let visible = Array(work.assignments.prefix(8)),count = visible.count
            return visible.enumerated().map { i,assignment in
                let angle = count == 2 ? Double(i)*Double.pi : -Double.pi/2+Double(i)*2*Double.pi/Double(max(1,count))
                return (assignment,.init(x:r.minX+160+cos(angle)*98-14,y:r.minY+112+sin(angle)*98-14,width:28,height:28))
            }
        }
        var result:[(Graph.Assignment,CGRect)] = []
        for duty in [Graph.Duty.participant,.onDemand] {
            for (i,assignment) in work.assignments.filter({ $0.duty == duty }).prefix(7).enumerated() {
                result.append((assignment,.init(x:r.minX+14+CGFloat(i)*32,y:r.minY+(duty == .onDemand ? 166 : 128),width:26,height:26)))
            }
        }
        return result
    }
    private func port(_ work:Graph.Work,rework:Bool) -> CGPoint {
        if work.kind == .discussion,!rework { return circlePort(work,angle:0) }
        let r = body(work); return rework ? .init(x:r.midX,y:r.maxY) : .init(x:r.maxX,y:r.midY)
    }
    private func incoming(_ work:Graph.Work) -> CGPoint {
        if work.kind == .discussion { return circlePort(work,angle:.pi) }
        let rect=body(work); return .init(x:rect.minX,y:rect.midY)
    }
    private func circlePort(_ work:Graph.Work,angle:Double) -> CGPoint {
        let rect=Self.rect(work),center=CGPoint(x:rect.minX+160,y:rect.minY+112),seats=avatars(work).map { CGPoint(x:$0.1.midX,y:$0.1.midY) }
        var best=CGPoint(x:center.x+cos(angle)*108,y:center.y+sin(angle)*108),bestDistance:CGFloat = -1
        for offset in [0.0,-Double.pi/8,Double.pi/8,-Double.pi/4,Double.pi/4] {
            let point=CGPoint(x:center.x+cos(angle+offset)*108,y:center.y+sin(angle+offset)*108)
            let distance=seats.map { hypot(point.x-$0.x,point.y-$0.y) }.min() ?? 1000
            if distance > bestDistance { best=point; bestDistance=distance }
            if distance >= 27 { return point }
        }
        return best
    }
    private func points(_ link:Link,in graph:Graph) -> [CGPoint] {
        switch link {
        case .pass(let edge):
            guard let source = graph.work(edge.from),let target = graph.work(edge.to) else { return [] }
            let a = port(source,rework:false),b = incoming(target)
            if b.x > a.x { let mid = (a.x+b.x)/2; return [a,.init(x:mid,y:a.y),.init(x:mid,y:b.y),b] }
            let top = (graph.works.map { Self.rect($0).minY }.min() ?? 0)-40
            return [a,.init(x:a.x+20,y:a.y),.init(x:a.x+20,y:top),.init(x:b.x-20,y:top),.init(x:b.x-20,y:b.y),b]
        case .rework(let from,let to):
            guard let source = graph.work(from),let target = graph.work(to) else { return [] }
            let targets = Array(Set(graph.works.compactMap(\.reworkTarget))).sorted { $0.uuidString < $1.uuidString }
            let lane = (graph.works.map { Self.rect($0).maxY }.max() ?? 0)+48+CGFloat(targets.firstIndex(of:to) ?? 0)*26
            let a = port(source,rework:true),b = incoming(target)
            return [a,.init(x:a.x,y:lane),.init(x:b.x-22,y:lane),.init(x:b.x-22,y:b.y),b]
        }
    }
    private var links:[Link] { graph.edges.map(Link.pass)+graph.works.compactMap { work in work.reworkTarget.map { .rework(work.id,$0) } } }
    func fit() {
        var content = graph.works.reduce(CGRect.null) { $0.union(Self.rect($1)) }
        for link in links { for point in points(link,in:graph) { content=content.union(.init(x:point.x,y:point.y,width:1,height:1)) } }
        viewport.fit(content,in:bounds.size,padding:64); needsDisplay=true
    }
    func zoom(_ factor:CGFloat,at point:CGPoint? = nil) { viewport.scale(factor,around:point ?? .init(x:bounds.midX,y:bounds.midY)); needsDisplay=true }
    func select(_ id:UUID?) { selectedWork=id; selectedLink=nil; onSelectWork?(id); needsDisplay=true }
    private func change(_ body:@escaping (inout Graph)throws->Void) {
        if let apply { apply(body) }
        else { do { try editor.edit(body); onChanged?(); needsDisplay=true } catch { onError?(error) } }
    }
    private func label(_ string:String,in rect:CGRect,size:CGFloat = 12,color:String = "text",bold:Bool = false,center:Bool = false) {
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail; paragraph.alignment = center ? .center : .left
        (string as NSString).draw(in:rect,withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:bold ? .semibold : .regular),.foregroundColor:Theme.color(color),.paragraphStyle:paragraph])
    }
    private func tone(_ kind:Graph.WorkKind) -> String { kind == .review ? "amber" : kind == .audit ? "cPurple" : "blue" }
    private func returnTone(_ link:Link) -> String {
        guard case .rework(_,let target)=link else { return "blue" }
        let targets=Array(Set(graph.works.compactMap(\.reworkTarget))).sorted { $0.uuidString < $1.uuidString }
        return ["amber","cPurple","blue","green","cPink"][(targets.firstIndex(of:target) ?? 0)%5]
    }
    override func draw(_ dirtyRect:NSRect) {
        Theme.color("content").setFill(); bounds.fill()
        Theme.color("line").withAlphaComponent(0.45).setFill()
        let spacing = max(8,22*viewport.zoom),ox = viewport.pan.x.truncatingRemainder(dividingBy:spacing),oy = viewport.pan.y.truncatingRemainder(dividingBy:spacing)
        for x in stride(from:ox,to:bounds.width,by:spacing) { for y in stride(from:oy,to:bounds.height,by:spacing) { CGRect(x:x,y:y,width:1,height:1).fill() } }
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform(); transform.translateX(by:viewport.pan.x,yBy:viewport.pan.y); transform.scale(by:viewport.zoom); transform.concat()
        let graph = self.graph
        for link in links { draw(link,in:graph) }
        for work in graph.works { draw(work,in:graph) }
        if let (id,rework) = pending,let work = graph.work(id),let point = previewPoint {
            let path = NSBezierPath(); path.move(to:port(work,rework:rework)); path.line(to:point); path.lineWidth=2
            Theme.color(rework ? "amber" : "blue").setStroke(); path.stroke()
        }
        if let insertion,let from = graph.work(insertion.from),let to = graph.work(insertion.to),let point = previewPoint {
            label(String(format:L("插入 %@ → %@"),from.name,to.name),in:.init(x:point.x+12,y:point.y-30,width:340,height:24),size:13,color:"blue",bold:true)
        }
        NSGraphicsContext.restoreGraphicsState()
        if graph.works.isEmpty { label(L("添加工作并连接依赖，开始自定义编排"),in:bounds.insetBy(dx:24,dy:max(20,bounds.height/2-15)),size:14,color:"text2",center:true) }
    }
    private func draw(_ link:Link,in graph:Graph) {
        let points = points(link,in:graph); guard points.count >= 2 else { return }
        let path = NSBezierPath(); path.move(to:points[0]); points.dropFirst().forEach { path.line(to:$0) }
        let active = selectedLink == link || hoverLink == link || { if case .pass(let edge) = link { return insertion == edge }; return false }()
        let rework:Bool; if case .rework = link { rework=true } else { rework=false }
        Theme.color("content").setStroke(); path.lineWidth=6; path.stroke()
        let color = Theme.color(returnTone(link)).withAlphaComponent(active ? 1 : rework ? 0.35 : 0.6)
        color.setStroke(); path.lineWidth = active ? 2.5 : 1.5
        if rework { let pattern:[CGFloat] = [5,5]; path.setLineDash(pattern,count:2,phase:0) }
        path.stroke()
        let end = points.last!,previous = points[points.count-2],angle = atan2(end.y-previous.y,end.x-previous.x)
        let arrow = NSBezierPath(); arrow.move(to:end)
        arrow.line(to:.init(x:end.x-cos(angle-0.45)*9,y:end.y-sin(angle-0.45)*9)); arrow.move(to:end)
        arrow.line(to:.init(x:end.x-cos(angle+0.45)*9,y:end.y-sin(angle+0.45)*9)); arrow.lineWidth=1.5; arrow.stroke()
        if case .rework(let from,let to) = link,let target = graph.work(to) {
            let index = graph.works.filter { $0.reworkTarget != nil }.firstIndex { $0.id == from } ?? 0
            label("R\(index+1) → "+target.name,in:.init(x:points[1].x+7,y:points[1].y-18,width:210,height:17),size:11,color:"text2")
            color.setFill(); CGRect(x:points[2].x-2,y:points[2].y-2,width:4,height:4).fill()
        }
    }
    private func draw(_ work:Graph.Work,in graph:Graph) {
        let bounds = Self.rect(work),r = body(work),color = Theme.color(tone(work.kind))
        if work.kind == .discussion {
            let ring = NSBezierPath(ovalIn:.init(x:bounds.minX+52,y:bounds.minY+4,width:216,height:216))
            color.withAlphaComponent(0.06).setFill(); ring.fill(); color.withAlphaComponent(0.25).setStroke(); ring.lineWidth=2; ring.stroke()
            label(String(format:L("%d 人讨论"),work.assignments.count),in:.init(x:bounds.minX+80,y:bounds.minY+98,width:160,height:28),size:16,color:"blue",bold:true,center:true)
        }
        let path = NSBezierPath(roundedRect:r,xRadius:12,yRadius:12)
        Theme.color("card").setFill(); path.fill(); (selectedWork == work.id ? color : Theme.color("line")).setStroke(); path.lineWidth = selectedWork == work.id ? 2 : 1; path.stroke()
        color.withAlphaComponent(0.8).setFill(); NSBezierPath(roundedRect:.init(x:r.minX+12,y:r.minY+14,width:4,height:18),xRadius:2,yRadius:2).fill()
        label(work.name,in:.init(x:r.minX+24,y:r.minY+14,width:r.width-40,height:22),size:14,bold:true)
        let goal = work.goal.isEmpty ? L("点击设置目标与交付物") : work.goal
        label(goal,in:.init(x:r.minX+14,y:r.minY+48,width:r.width-28,height:32),size:12,color:"text2")
        let rule = work.kind == .discussion ? work.policy.localizedTitle+" · "+String(format:L("最多 %d 轮"),work.roundLimit) : String(format:L("同时 %d 人"),work.concurrency)
        label(rule,in:.init(x:r.minX+14,y:r.minY+86,width:r.width-28,height:22),size:12,color:"text2")
        if graph.upstream(work.id).isEmpty,graph.edges.allSatisfy({ $0.from != work.id }) {
            label(L("未连接"),in:.init(x:r.maxX-80,y:r.maxY-22,width:66,height:17),size:10,color:"text3")
        }
        for (assignment,rect) in avatars(work) {
            let name = graph.members.first { $0.id == assignment.memberID }?.name ?? "?"
            color.withAlphaComponent(assignment.duty == .onDemand ? 0.07 : 0.15).setFill(); NSBezierPath(ovalIn:rect).fill()
            label(String(name.prefix(2)),in:rect.insetBy(dx:2,dy:6),size:11,color:tone(work.kind),bold:true,center:true)
            if work.leaderID == assignment.memberID { label("★",in:.init(x:rect.maxX-6,y:rect.minY-8,width:14,height:14),size:11,color:"amber") }
            if work.kind == .discussion { label(name,in:.init(x:rect.midX-46,y:rect.maxY+3,width:92,height:18),size:10,color:"text2",center:true) }
            if hoverMember == assignment.memberID {
                let close = closeRect(rect); Theme.color("card").setFill(); NSBezierPath(ovalIn:close).fill()
                label("×",in:close,size:11,color:"red",center:true)
            }
        }
        if work.kind == .review { label(L("按需"),in:.init(x:r.maxX-50,y:r.minY+170,width:40,height:16),size:10,color:"text3") }
        for rework in [false,true] {
            let p = port(work,rework:rework),circle = CGRect(x:p.x-5,y:p.y-5,width:10,height:10)
            Theme.color(rework ? "amber" : "blue").setFill(); NSBezierPath(ovalIn:circle).fill()
            if selectedWork == work.id || pending?.0 == work.id { label(rework ? L("未通过") : L("通过"),in:.init(x:p.x+8,y:p.y-8,width:64,height:16),size:10,color:"text2") }
        }
    }
    private func closeRect(_ rect:CGRect) -> CGRect { .init(x:rect.maxX-7,y:rect.minY-7,width:14,height:14) }
    private func distance(_ point:CGPoint,_ a:CGPoint,_ b:CGPoint) -> CGFloat {
        let dx=b.x-a.x,dy=b.y-a.y,length=dx*dx+dy*dy
        let t = length > 0 ? max(0,min(1,((point.x-a.x)*dx+(point.y-a.y)*dy)/length)) : 0
        return hypot(point.x-a.x-t*dx,point.y-a.y-t*dy)
    }
    private func hitLink(_ point:CGPoint,excluding:UUID? = nil) -> Link? {
        links.reversed().first { link in
            if case .pass(let edge) = link,edge.from == excluding || edge.to == excluding { return false }
            if excluding != nil,case .rework = link { return false }
            let p = points(link,in:graph)
            return zip(p,p.dropFirst()).contains { distance(point,$0.0,$0.1) < 8/viewport.zoom }
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner:self,userInfo:nil); tracking=area; addTrackingArea(area)
    }
    override func mouseMoved(with event:NSEvent) {
        let point = viewport.world(convert(event.locationInWindow,from:nil)); hoverMember=nil
        for work in graph.works { if let hit = avatars(work).first(where:{ $0.1.insetBy(dx:-6,dy:-6).contains(point) }) { hoverMember=hit.0.memberID; break } }
        hoverLink=hitLink(point); previewPoint=point; needsDisplay=true
        let name=hoverMember.flatMap { id in graph.members.first { $0.id == id }?.name }
        if toolTip != name { toolTip=name }
    }
    override func mouseExited(with event:NSEvent) { hoverMember=nil; hoverLink=nil; needsDisplay=true }
    override func mouseDown(with event:NSEvent) {
        window?.makeFirstResponder(self); start=convert(event.locationInWindow,from:nil); let point=viewport.world(start); moved=false
        if let (source,rework) = pending,let target = graph.works.reversed().first(where:{ Self.rect($0).contains(point) }) {
            change { g in if rework { if let i=g.works.firstIndex(where:{ $0.id == source }) { g.works[i].reworkTarget=target.id } } else { try g.connect(.init(from:source,to:target.id)) } }; pending=nil; return
        }
        for work in graph.works.reversed() {
            for rework in [false,true] where hypot(port(work,rework:rework).x-point.x,port(work,rework:rework).y-point.y) < 10/viewport.zoom {
                pending=(work.id,rework); dragKind=4; previewPoint=point; needsDisplay=true; return
            }
            for (assignment,rect) in avatars(work) {
                if hoverMember == assignment.memberID,closeRect(rect).contains(point) { change { try $0.unassign(assignment.memberID,from:work.id) }; return }
                if rect.contains(point) { dragKind=3; dragMember=assignment.memberID; dragSource=work.id; return }
            }
            if Self.rect(work).contains(point) {
                selectedWork=work.id; selectedLink=nil; needsDisplay=true
                if event.clickCount == 2 { beginInline(work,kind:point.y < body(work).minY+42 ? .name : work.kind == .discussion ? .rounds : .concurrency); return }
                dragKind=2; dragWork=work.id; originalPosition=work.position; return
            }
        }
        if let link=hitLink(point) { selectedWork=nil; selectedLink=link; onSelectWork?(nil); needsDisplay=true; return }
        dragKind=1; originalPan=viewport.pan
    }
    override func mouseDragged(with event:NSEvent) {
        let current=convert(event.locationInWindow,from:nil),dx=current.x-start.x,dy=current.y-start.y
        if hypot(dx,dy) > 3 { moved=true }; previewPoint=viewport.world(current)
        if dragKind == 1 { viewport.pan = .init(x:originalPan.x+dx,y:originalPan.y+dy) }
        if dragKind == 2 {
            movingPosition = .init(x:originalPosition.x+dx/viewport.zoom,y:originalPosition.y+dy/viewport.zoom)
            if let point=previewPoint,let link=hitLink(point,excluding:dragWork),case .pass(let edge)=link { insertion=edge } else { insertion=nil }
        }
        needsDisplay=true
    }
    override func mouseUp(with event:NSEvent) {
        let point=viewport.world(convert(event.locationInWindow,from:nil))
        if dragKind == 1,!moved,pending == nil { select(nil) }
        if dragKind == 2,moved,let id=dragWork,let position=movingPosition {
            if let insertion { change { try $0.insert(id,on:insertion,at:position); try $0.arrange() } }
            else { change { if let i=$0.works.firstIndex(where:{ $0.id == id }) { $0.works[i].position=position } } }
        }
        if dragKind == 2 { onSelectWork?(selectedWork) }
        if dragKind == 3,let member=dragMember {
            if moved,let target=graph.works.reversed().first(where:{ Self.rect($0).contains(point) }) {
                let copy=event.modifierFlags.contains(.option),source=dragSource
                change { try $0.assign(member,to:target.id,from:source,copy:copy) }
            } else if !moved { onSelectMember?(member) }
        }
        if dragKind == 4,moved,let (source,rework)=pending {
            if let target=graph.works.reversed().first(where:{ Self.rect($0).contains(point) }) {
                change { g in if rework { if let i=g.works.firstIndex(where:{ $0.id == source }) { g.works[i].reworkTarget=target.id } } else { try g.connect(.init(from:source,to:target.id)) } }
            }
            pending=nil
        }
        dragKind=0; dragWork=nil; dragMember=nil; dragSource=nil; movingPosition=nil; insertion=nil; needsDisplay=true
    }
    override func scrollWheel(with event:NSEvent) { zoom(exp(-event.scrollingDeltaY*0.012),at:convert(event.locationInWindow,from:nil)) }
    override func magnify(with event:NSEvent) { zoom(1+event.magnification,at:convert(event.locationInWindow,from:nil)) }
    override func keyDown(with event:NSEvent) {
        if event.keyCode == 53 { cancelOperation(nil); return }
        if event.keyCode == 51 || event.keyCode == 117 { deleteSelection(); return }
        let key=event.charactersIgnoringModifiers?.lowercased() ?? "",command=event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control)
        if command,key == "z" { event.modifierFlags.contains(.shift) ? redo(nil) : undo(nil); return }
        if event.modifierFlags.contains(.control),key == "y" { redo(nil); return }
        super.keyDown(with:event)
    }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if window?.firstResponder === self,(event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control)),["z","y"].contains(event.charactersIgnoringModifiers?.lowercased() ?? "") { keyDown(with:event); return true }
        return super.performKeyEquivalent(with:event)
    }
    var onUndo:((Bool)->Void)?
    @objc func undo(_ sender:Any?) { if let onUndo { onUndo(false) } else { editor.undo(); onChanged?(); needsDisplay=true } }
    @objc func redo(_ sender:Any?) { if let onUndo { onUndo(true) } else { editor.redo(); onChanged?(); needsDisplay=true } }
    override func cancelOperation(_ sender:Any?) {
        if let inline { inline.removeFromSuperview(); self.inline=nil; inlineTarget=nil; window?.makeFirstResponder(self); return }
        if pending != nil || dragKind != 0 { pending=nil; dragKind=0; dragWork=nil; movingPosition=nil; insertion=nil; needsDisplay=true; return }
        select(nil)
    }
    func deleteSelection() {
        if let id=selectedWork { change { try $0.removeWork(id) }; select(nil) }
        else if let link=selectedLink {
            change { g in switch link { case .pass(let edge): g.edges.removeAll { $0 == edge }; case .rework(let from,_): if let i=g.works.firstIndex(where:{ $0.id == from }) { g.works[i].reworkTarget=nil } } }
            selectedLink=nil
        }
    }
    private func beginInline(_ work:Graph.Work,kind:Inline) {
        inline?.removeFromSuperview(); let field=NSTextField(); field.delegate=self; field.font = .systemFont(ofSize:13)
        let r=body(work),origin=viewport.screen(.init(x:r.minX+14,y:r.minY+(kind == .name ? 12 : 82)))
        field.frame = .init(x:origin.x,y:origin.y,width:kind == .name ? max(130,230*viewport.zoom) : 100,height:26)
        field.stringValue = kind == .name ? work.name : String(kind == .concurrency ? work.concurrency : kind == .rounds ? work.roundLimit : work.retryLimit)
        field.setAccessibilityIdentifier("collaboration-inline-edit"); addSubview(field); inline=field; inlineTarget=(work.id,kind)
        window?.makeFirstResponder(field); field.selectText(nil)
    }
    func controlTextDidEndEditing(_ notification:Notification) {
        guard let field=inline,let (id,kind)=inlineTarget else { return }
        let value=field.stringValue; field.removeFromSuperview(); inline=nil; inlineTarget=nil
        change { graph in
            guard let i=graph.works.firstIndex(where:{ $0.id == id }) else { return }
            if kind == .name { graph.works[i].name=value }
            else { guard let number=Int(value) else { throw CollaborationError.invalidGraph }; switch kind { case .concurrency:graph.works[i].concurrency=number; case .rounds:graph.works[i].roundLimit=number; case .retries:graph.works[i].retryLimit=number; case .name:break } }
        }
    }
    override func accessibilityChildren() -> [Any]? {
        let works=graph.works.map { work -> CollaborationWorkElement in
            let element=CollaborationWorkElement(),rect=Self.rect(work),origin=viewport.screen(rect.origin)
            let local=CGRect(origin:origin,size:.init(width:rect.width*viewport.zoom,height:rect.height*viewport.zoom))
            element.setAccessibilityRole(.button); element.setAccessibilityParent(self)
            element.setAccessibilityIdentifier("collaboration-work-"+work.id.uuidString); element.setAccessibilityLabel(work.name)
            element.setAccessibilityFrame(window?.convertToScreen(convert(local,to:nil)) ?? .zero)
            element.press={ [weak self] in self?.select(work.id) }; return element
        }
        return works+subviews
    }
}
