import AppKit
import HarborKit

private final class CollaborationWorkElement:NSAccessibilityElement {
    var press:(()->Void)?
    override func accessibilityPerformPress() -> Bool { press?(); return press != nil }
}

final class CollaborationCanvas:NSView,NSTextFieldDelegate {
    typealias Graph = CollaborationGraph
    enum Link:Hashable { case pass(Graph.Edge),rework(UUID,UUID) }
    enum Inline { case name,concurrency,rounds,retries }
    var editor:CollaborationEditor { didSet { resetGesture(); pending=nil; selectedWork=nil; selectedLink=nil; toolTip=nil; needsDisplay=true } }
    var apply:((@escaping (inout Graph)throws->Void)->Void)?
    var onSelectWork:((UUID?)->Void)?,onSelectMember:((UUID)->Void)?,onChanged:(()->Void)?,onError:((Error)->Void)?
    private(set) var viewport = CollaborationViewport() { didSet { positionInline() } }
    private(set) var selectedWork:UUID?,selectedLink:Link?
    private var pending:(UUID,Bool)?,previewPoint:CGPoint?,insertion:Graph.Edge?
    private var rewiring:(Link,Bool)?
    private var dragKind = 0,dragWork:UUID?,dragMember:UUID?,dragSource:UUID?,start = CGPoint.zero,originalPan = CGPoint.zero,originalPosition = Graph.Point()
    private var movingPosition:Graph.Point?,moved = false
    private var hoverMember:(work:UUID,member:UUID)?
    private var hoverDiscussion:UUID?
    private var hoverLink:Link?,tracking:NSTrackingArea?,themeObserver:NSObjectProtocol?
    private var inline:NSTextField?,inlineTarget:(UUID,Inline)?
    private var poolTarget:UUID?,motionTimer:Timer?,motionObserver:NSObjectProtocol?,occlusionObserver:NSObjectProtocol?
    private var dashPhase:CGFloat=0
    private var routedGraph:Graph?,routedDragWork:UUID?,routedPoints:[Link:[CGPoint]]=[:]
    private var routedReturns:[CollaborationReturns.Group]?
    var presentMenu:((NSMenu,CGPoint)->Void)?
    var returnMotionActive:Bool { motionTimer != nil }
    override var isFlipped:Bool { true }
    override var acceptsFirstResponder:Bool { true }
    init(editor:CollaborationEditor) {
        self.editor=editor; super.init(frame:.zero); wantsLayer=true
        setAccessibilityIdentifier("collaboration-canvas"); setAccessibilityRole(.group); setAccessibilityLabel(L("工作关系画布"))
        registerForDraggedTypes([CollaborationMemberDrag.type])
        themeObserver = NotificationCenter.default.addObserver(forName:.init("hb.app.theme"),object:nil,queue:.main) { [weak self] _ in self?.needsDisplay=true }
        motionObserver=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil,queue:.main) { [weak self] _ in self?.updateReturnMotion() }
        occlusionObserver=NotificationCenter.default.addObserver(forName:NSWindow.didChangeOcclusionStateNotification,object:nil,queue:.main) { [weak self] note in
            guard let self,note.object as AnyObject? === self.window else { return }; self.updateReturnMotion()
        }
    }
    required init?(coder:NSCoder) { nil }
    deinit {
        motionTimer?.invalidate()
        if let themeObserver { NotificationCenter.default.removeObserver(themeObserver) }
        if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) }
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateReturnMotion() }
    override func viewDidHide() { super.viewDidHide(); updateReturnMotion() }
    override func viewDidUnhide() { super.viewDidUnhide(); updateReturnMotion() }
    func updateReturnMotion() {
        let active=window?.isVisible == true && window?.occlusionState.contains(.visible) == true && window?.isMiniaturized == false && !isHiddenOrHasHiddenAncestor && bounds.width>0 && bounds.height>0 && !ViewEntrance.reduceMotion && editor.graph.works.contains { $0.reworkTarget != nil }
        if !active { motionTimer?.invalidate(); motionTimer=nil; if dashPhase != 0 { dashPhase=0; needsDisplay=true }; return }
        guard motionTimer == nil else { return }
        let timer=Timer(timeInterval:1/24.0,repeats:true) { [weak self] _ in
            guard let self else { return }; self.updateReturnMotion(); guard self.motionTimer != nil else { return }
            self.dashPhase = -CGFloat((ProcessInfo.processInfo.systemUptime*24).truncatingRemainder(dividingBy:10)); self.needsDisplay=true
        }
        timer.tolerance=0.004; motionTimer=timer; RunLoop.main.add(timer,forMode:.common)
    }
    private var graph:Graph {
        var value = editor.graph
        if let id = dragWork,let position = movingPosition,let i = value.works.firstIndex(where:{ $0.id == id }) { value.works[i].position=position }
        return value
    }
    static func rect(_ work:Graph.Work) -> CGRect {
        .init(x:work.position.x,y:work.position.y,width:work.designWidth,height:work.designHeight)
    }
    private func body(_ work:Graph.Work) -> CGRect {
        let r = Self.rect(work); return work.kind == .discussion ? .init(x:r.minX,y:r.minY+240,width:r.width,height:142) : r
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
        prepareRoutes(graph)
        if let points=routedPoints[link] { return points }
        let points=route(link,in:graph);routedPoints[link]=points;return points
    }
    private var passOffsets:[Graph.Edge:CGFloat]=[:]
    private var staggeredInlets=Set<Graph.Edge>()
    private func prepareRoutes(_ graph:Graph) {
        let exclusion=movingPosition != nil ? dragWork : nil
        if routedGraph != graph || routedDragWork != exclusion {
            routedGraph=graph;routedDragWork=exclusion;routedPoints.removeAll(keepingCapacity:true);routedReturns=nil
            passOffsets=dependencyOffsets(graph)
        }
    }
    // Split coincident vertical runs between columns. Disjoint spans can
    // reuse a lane without making the diagram wider.
    private func dependencyOffsets(_ graph:Graph) -> [Graph.Edge:CGFloat] {
        staggeredInlets.removeAll(keepingCapacity:true)
        let cards=Dictionary(uniqueKeysWithValues:graph.works.map { ($0.id,$0) })
        typealias Span=(edge:Graph.Edge,top:CGFloat,bottom:CGFloat)
        var columns:[CGFloat:[Span]]=[:], offsets:[Graph.Edge:CGFloat]=[:]
        for edge in graph.edges {
            guard let from=cards[edge.from], let to=cards[edge.to],
                  Self.rect(from).maxX < Self.rect(to).minX else { continue }
            let a=port(from,rework:false).y, b=incoming(to).y
            guard a != b else { continue }
            let mid=(Self.rect(from).maxX+Self.rect(to).minX)/2
            columns[mid,default:[]].append((edge,min(a,b),max(a,b)))
        }
        for spans in columns.values where spans.count > 1 {
            let departures=Set(spans.compactMap { span in cards[span.edge.from].map { port($0,rework:false).y } })
            for span in spans {
                if let target=cards[span.edge.to], departures.contains(incoming(target).y) {
                    staggeredInlets.insert(span.edge)
                }
            }
            var ends:[CGFloat]=[], lanes:[(Graph.Edge,Int)]=[]
            for span in spans.sorted(by:{ $0.top < $1.top }) {
                let index=ends.firstIndex(where:{ $0 < span.top }) ?? ends.count
                if index == ends.count { ends.append(span.bottom) } else { ends[index]=span.bottom }
                lanes.append((span.edge,index))
            }
            for (edge,index) in lanes {
                offsets[edge]=(CGFloat(index)-CGFloat(ends.count-1)/2)/CGFloat(ends.count)
            }
        }
        return offsets
    }
    func returnGroups()->[CollaborationReturns.Group] { returns(in:graph) }
    private func returns(in graph:Graph)->[CollaborationReturns.Group] {
        prepareRoutes(graph)
        if let routedReturns { return routedReturns }
        let groups=CollaborationReturns.layout(graph.works.map { .init(id:$0.id,rect:Self.rect($0),outgoing:port($0,rework:true),incoming:incoming($0),target:$0.reworkTarget) })
        routedReturns=groups;return groups
    }
    private func route(_ link:Link,in graph:Graph) -> [CGPoint] {
        let source:Graph.Work,target:Graph.Work
        switch link {
        case .pass(let edge):
            guard let a=graph.work(edge.from),let b=graph.work(edge.to) else { return [] };source=a;target=b
        case .rework(let from,let to):
            return returns(in:graph).first { $0.target==to }?.path(from:from) ?? []
        }
        let a=port(source,rework:false),b=incoming(target),sourceRect=Self.rect(source),targetRect=Self.rect(target)
        // First preserve generous lanes, then reduce clearance in narrow gaps.
        // Endpoint stubs are the only segments permitted inside their own work.
        for clearance in [CGFloat(12),4,0] {
            let lead=clearance==0 ? 0 : clearance+8
            let start=CGPoint(x:sourceRect.maxX+lead,y:a.y)
            let end=CGPoint(x:targetRect.minX-lead,y:b.y)
            // Keep the actual insertion candidate reachable under the dragged
            // work instead of continuously routing it away from the pointer.
            let obstacles=graph.works.filter { $0.id != routedDragWork || $0.id==source.id || $0.id==target.id }.map { Self.rect($0).insetBy(dx:-clearance,dy:-clearance) }
            let edge=Graph.Edge(from:source.id,to:target.id)
            let offset=passOffsets[edge] ?? 0
            let mid=(start.x+end.x)/2+offset*min(120,max(0,end.x-start.x))
            var preferred=start.x<=end.x ? [start,CGPoint(x:mid,y:start.y),CGPoint(x:mid,y:end.y),end] : []
            if staggeredInlets.contains(edge), end.x-mid > 36, abs(end.y-start.y) > 48 {
                let y=end.y+(end.y>start.y ? -20 : 20)
                preferred=[start,CGPoint(x:mid,y:start.y),CGPoint(x:mid,y:y),
                           CGPoint(x:end.x-12,y:y),CGPoint(x:end.x-12,y:end.y),end]
            }
            if let path=CollaborationRouter.route(from:start,to:end,obstacles:obstacles,preferred:preferred) { return CollaborationRouter.compact([a]+path+[b]) }
        }
        // Overlapping work surfaces can cover an endpoint entirely. Retain a
        // selectable relationship in that unsatisfiable geometry until moved.
        let top=(graph.works.map { Self.rect($0).minY }.min() ?? 0)-40
        return [a,.init(x:a.x+20,y:a.y),.init(x:a.x+20,y:top),.init(x:b.x-20,y:top),.init(x:b.x-20,y:b.y),b]
    }
    private var links:[Link] { graph.edges.map(Link.pass)+graph.works.compactMap { work in work.reworkTarget.map { .rework(work.id,$0) } } }
    func connectionPoints(_ link:Link) -> [CGPoint] { points(link,in:graph) }
    func fit() {
        var content = graph.works.reduce(CGRect.null) { $0.union(Self.rect($1)) }
        for link in links { for point in points(link,in:graph) { content=content.union(.init(x:point.x,y:point.y,width:1,height:1)) } }
        for group in returns(in:graph) { content=content.union(group.labelRect) }
        viewport.fit(content,in:bounds.size,padding:64); needsDisplay=true
    }
    func zoom(_ factor:CGFloat,at point:CGPoint? = nil) { viewport.scale(factor,around:point ?? .init(x:bounds.midX,y:bounds.midY)); needsDisplay=true }
    func select(_ id:UUID?) { selectedWork=id; selectedLink=nil; toolTip=nil; onSelectWork?(id); needsDisplay=true }
    private func change(_ body:@escaping (inout Graph)throws->Void) {
        if let apply { apply(body) }
        else { do { try editor.edit(body); onChanged?(); needsDisplay=true } catch { onError?(error) } }
        reconcileSelection()
    }
    func reconcileSelection() {
        if let selectedLink,!links.contains(selectedLink) { self.selectedLink=nil; toolTip=nil }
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
    private func drawGrid(in dirtyRect:CGRect) {
        // The stage stays fixed while the workflow pans and zooms above it.
        let region = bounds.intersection(dirtyRect)
        guard !region.isEmpty else { return }
        let step:CGFloat = 20
        let left = floor(region.minX/step)*step + step/2
        let top = floor(region.minY/step)*step + step/2
        let dots = NSBezierPath()
        for y in stride(from:top,to:region.maxY+1,by:step) {
            for x in stride(from:left,to:region.maxX+1,by:step) {
                dots.appendOval(in:CGRect(x:x-1,y:y-1,width:2,height:2))
            }
        }
        Theme.color("lineStrong").withAlphaComponent(0.56).setFill()
        dots.fill()
    }
    override func draw(_ dirtyRect:NSRect) {
        updateReturnMotion()
        Theme.color("content").setFill(); bounds.fill()
        drawGrid(in:dirtyRect)
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform(); transform.translateX(by:viewport.pan.x,yBy:viewport.pan.y); transform.scale(by:viewport.zoom); transform.concat()
        let graph = self.graph
        for edge in graph.edges { draw(.pass(edge),in:graph) }
        let groups=returns(in:graph)
        for group in groups { drawReturn(group,in:graph) }
        for group in groups { drawReturnMarkers(group,in:graph) }
        for work in graph.works { draw(work,in:graph) }
        if let link=selectedLink {
            let path=points(link,in:graph)
            for point in [path.first,path.last].compactMap({ $0 }) {
                let radius:CGFloat=5/viewport.zoom,circle=NSBezierPath(ovalIn:.init(x:point.x-radius,y:point.y-radius,width:2*radius,height:2*radius))
                Theme.color("content").setFill(); circle.fill(); Theme.color(returnTone(link)).setStroke(); circle.lineWidth=1.5/viewport.zoom; circle.stroke()
            }
        }
        if let (link,movingSource)=rewiring,let point=previewPoint {
            let points=points(link,in:graph)
            if let fixed=movingSource ? points.last : points.first {
                let path=NSBezierPath(); path.move(to:fixed); path.line(to:point); path.lineWidth=2
                Theme.color(returnTone(link)).setStroke(); path.stroke()
            }
        }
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
        stroke(points,color:Theme.color("blue"),active:selectedLink==link || hoverLink==link || { if case .pass(let edge)=link { return insertion==edge };return false }(),rework:false,arrow:true)
    }
    private func stroke(_ points:[CGPoint],color:NSColor,active:Bool,rework:Bool,arrow:Bool=false) {
        guard points.count>=2 else { return }
        let path = NSBezierPath(); path.move(to:points[0]); points.dropFirst().forEach { path.line(to:$0) }
        Theme.color("content").setStroke(); path.lineWidth=max(6,4/viewport.zoom); path.stroke()
        let color = color.withAlphaComponent(active ? 1 : rework ? 0.35 : 0.6)
        // Keep thin links and dash gaps legible when fitting a large workflow.
        let scale=max(1,0.75/viewport.zoom)
        color.setStroke(); path.lineWidth = (active ? 2.5 : 1.5)*scale
        if rework {
            let pattern:[CGFloat] = [5*scale,5*scale]
            path.setLineDash(pattern,count:2,phase:dashPhase*scale)
        }
        path.stroke()
        guard arrow else { return }
        let end = points.last!,previous = points[points.count-2],angle = atan2(end.y-previous.y,end.x-previous.x)
        let arrow = NSBezierPath(); arrow.move(to:end)
        let length=min(9*scale,hypot(end.x-previous.x,end.y-previous.y))
        arrow.line(to:.init(x:end.x-cos(angle-0.45)*length,y:end.y-sin(angle-0.45)*length)); arrow.move(to:end)
        arrow.line(to:.init(x:end.x-cos(angle+0.45)*length,y:end.y-sin(angle+0.45)*length)); arrow.lineWidth=1.5*scale; arrow.stroke()
    }
    private func drawReturn(_ group:CollaborationReturns.Group,in graph:Graph) {
        guard graph.work(group.target) != nil else { return }
        let tone=returnTone(.rework(group.target,group.target)),color=Theme.color(tone)
        func active(_ source:UUID)->Bool { selectedLink == .rework(source,group.target) || hoverLink == .rework(source,group.target) }
        let emphasized=group.branches.keys.contains(where:active)
        for source in graph.works {
            guard let branch=group.branches[source.id] else { continue }
            stroke(branch,color:color,active:active(source.id),rework:true)
        }
        stroke(group.trunk,color:color,active:emphasized,rework:true)
        stroke(group.inlet,color:color,active:emphasized,rework:true,arrow:true)
    }
    private func drawReturnMarkers(_ group:CollaborationReturns.Group,in graph:Graph) {
        guard let target=graph.work(group.target) else { return }
        let tone=returnTone(.rework(group.target,group.target))
        let radius=max(3,2.5/viewport.zoom)
        Theme.color(tone).setFill()
        for point in group.junctions {
            NSBezierPath(ovalIn:.init(x:point.x-radius,y:point.y-radius,width:2*radius,height:2*radius)).fill()
        }
        for (index,source) in graph.works.filter({ $0.reworkTarget != nil }).enumerated() where source.reworkTarget == group.target {
            label("R\(index+1)",in:returnSourceLabel(port(source,rework:true)),size:11,color:tone)
        }
        Theme.color("card").setFill();NSBezierPath(roundedRect:group.labelRect,xRadius:5,yRadius:5).fill()
        label("↶ "+String(format:L("%@ · %d 条返工"),target.name,group.branches.count),in:group.labelRect.insetBy(dx:5,dy:2),size:11,color:tone)
    }
    private func returnSourceLabel(_ anchor:CGPoint)->CGRect { .init(x:anchor.x+7,y:anchor.y+9,width:40,height:17) }
    private func selectLink(_ link:Link) {
        selectedWork=nil;selectedLink=link;toolTip=L("选中连线后拖动端点改接；按 Esc 取消");onSelectWork?(nil);needsDisplay=true
    }
    private func selectReturnLabel(at point:CGPoint)->Bool {
        if let group=returns(in:graph).last(where:{ $0.labelRect.contains(point) }) {
            select(group.target);return true
        }
        if let work=graph.works.last(where:{ $0.reworkTarget != nil && returnSourceLabel(port($0,rework:true)).contains(point) }),let target=work.reworkTarget {
            selectLink(.rework(work.id,target));return true
        }
        return false
    }
    private func discussionSymbol(_ work:Graph.Work) -> CGRect {
        let bounds = Self.rect(work)
        return CGRect(x:bounds.midX-34,y:bounds.minY+112-34,width:68,height:68)
    }
    private func discussionCount(_ work:Graph.Work) -> String {
        String(format:L("%d 人讨论"),work.assignments.count)
    }
    private func drawDiscussionSymbol(_ work:Graph.Work) {
        let rect = discussionSymbol(work)
        let active = selectedWork == work.id || poolTarget == work.id || hoverDiscussion == work.id
        Theme.color(active ? "accentRing" : "accentSoft").setFill()
        NSBezierPath(ovalIn:rect.insetBy(dx:-8,dy:-8)).fill()
        let badge = NSBezierPath(ovalIn:rect.insetBy(dx:1,dy:1))
        Theme.color("card").setFill(); badge.fill()
        Theme.color(active ? "blue" : "accentBorder").setStroke(); badge.lineWidth=2; badge.stroke()
        hbIcon("nodes",size:26,tint:Theme.dyn("blue")).draw(in:rect.insetBy(dx:21,dy:21),
            from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
    }
    private func draw(_ work:Graph.Work,in graph:Graph) {
        let bounds = Self.rect(work),r = body(work),color = Theme.color(tone(work.kind))
        if work.kind == .discussion {
            let ring = NSBezierPath(ovalIn:.init(x:bounds.minX+52,y:bounds.minY+4,width:216,height:216))
            color.withAlphaComponent(0.06).setFill(); ring.fill(); color.withAlphaComponent(0.25).setStroke(); ring.lineWidth=2; ring.stroke()
            drawDiscussionSymbol(work)
        }
        let path = NSBezierPath(roundedRect:r,xRadius:12,yRadius:12)
        Theme.color("card").setFill(); path.fill(); (poolTarget == work.id ? Theme.color("green") : selectedWork == work.id ? color : Theme.color("line")).setStroke(); path.lineWidth = selectedWork == work.id || poolTarget == work.id ? 2 : 1; path.stroke()
        color.withAlphaComponent(0.8).setFill(); NSBezierPath(roundedRect:.init(x:r.minX+12,y:r.minY+14,width:4,height:18),xRadius:2,yRadius:2).fill()
        label(work.name,in:.init(x:r.minX+24,y:r.minY+14,width:r.width-40,height:22),size:14,bold:true)
        let goal = work.goal.isEmpty ? L("点击设置目标与交付物") : work.goal
        label(goal,in:.init(x:r.minX+14,y:r.minY+48,width:r.width-28,height:32),size:12,color:"text2")
        if work.kind == .discussion {
            label(work.policy.localizedTitle+" ⌄",in:policyRect(work),size:12,color:"text2")
            label(String(format:L("最多 %d 轮"),work.roundLimit),in:roundRect(work),size:12,color:"text2")
            let leader=graph.members.first { $0.id == work.leaderID }?.name ?? L("不指定")
            label("Leader · "+leader+" ⌄",in:leaderRect(work),size:12,color:"text2")
        } else { label(String(format:L("同时 %d 人"),work.concurrency),in:.init(x:r.minX+14,y:r.minY+86,width:r.width-28,height:22),size:12,color:"text2") }
        if graph.upstream(work.id).isEmpty,graph.edges.allSatisfy({ $0.from != work.id }) {
            label(L("未连接"),in:.init(x:r.maxX-80,y:r.maxY-22,width:66,height:17),size:10,color:"text3")
        }
        for (assignment,rect) in avatars(work) {
            let name = graph.members.first { $0.id == assignment.memberID }?.name ?? "?"
            color.withAlphaComponent(assignment.duty == .onDemand ? 0.07 : 0.15).setFill(); NSBezierPath(ovalIn:rect).fill()
            label(String(name.prefix(2)),in:rect.insetBy(dx:2,dy:6),size:11,color:tone(work.kind),bold:true,center:true)
            if work.leaderID == assignment.memberID { label("★",in:.init(x:rect.maxX-6,y:rect.minY-8,width:14,height:14),size:11,color:"amber") }
            if work.kind == .discussion { label(name,in:.init(x:rect.midX-46,y:rect.maxY+3,width:92,height:18),size:10,color:"text2",center:true) }
            if hoverMember?.work == work.id, hoverMember?.member == assignment.memberID {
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
    private func policyRect(_ work:Graph.Work) -> CGRect { let r=body(work);return .init(x:r.minX+14,y:r.minY+84,width:174,height:22) }
    private func roundRect(_ work:Graph.Work) -> CGRect { let r=body(work);return .init(x:r.minX+194,y:r.minY+84,width:112,height:22) }
    private func leaderRect(_ work:Graph.Work) -> CGRect { let r=body(work);return .init(x:r.minX+14,y:r.minY+112,width:r.width-28,height:22) }
    private func ruleMenu(_ work:Graph.Work,leader:Bool,at point:CGPoint) {
        let menu=NSMenu()
        if leader {
            let eligible=work.assignments.filter { $0.duty == .participant }.compactMap { a in graph.members.first { $0.id == a.memberID } }
            for (id,name) in [(Optional<UUID>.none,L("不指定"))]+eligible.map({ (Optional($0.id),$0.name) }) {
                let item=NSMenuItem(title:name,action:#selector(chooseLeader(_:)),keyEquivalent:""); item.target=self; item.state=work.leaderID == id ? .on : .off
                item.representedObject=["work":work.id.uuidString,"member":id?.uuidString ?? ""]; menu.addItem(item)
            }
        } else {
            for policy in Graph.Policy.allCases {
                let item=NSMenuItem(title:policy.localizedTitle,action:#selector(choosePolicy(_:)),keyEquivalent:""); item.target=self; item.state=work.policy == policy ? .on : .off
                item.representedObject=["work":work.id.uuidString,"policy":policy.rawValue]; menu.addItem(item)
            }
        }
        if let presentMenu { presentMenu(menu,point) } else { menu.popUp(positioning:nil,at:point,in:self) }
    }
    @objc private func choosePolicy(_ item:NSMenuItem) {
        guard let data=item.representedObject as? [String:String],let id=data["work"].flatMap(UUID.init(uuidString:)),let policy=data["policy"].flatMap(Graph.Policy.init(rawValue:)) else { return }
        change { graph in if let i=graph.works.firstIndex(where:{ $0.id == id }) { graph.works[i].policy=policy } }
    }
    @objc private func chooseLeader(_ item:NSMenuItem) {
        guard let data=item.representedObject as? [String:String],let id=data["work"].flatMap(UUID.init(uuidString:)) else { return }
        let member=data["member"].flatMap(UUID.init(uuidString:))
        change { graph in if let i=graph.works.firstIndex(where:{ $0.id == id }) { graph.works[i].leaderID=member } }
    }
    private func memberDrag(_ data:Data) -> CollaborationMemberDrag? {
        guard data.count <= 1024,let value=try? JSONDecoder().decode(CollaborationMemberDrag.self,from:data),value.channel == graph.id,graph.members.contains(where:{ $0.id == value.member }) else { return nil };return value
    }
    @discardableResult func receiveMember(_ data:Data,at point:CGPoint) -> Bool {
        guard let value=memberDrag(data),let target=graph.works.reversed().first(where:{ Self.rect($0).contains(viewport.world(point)) }) else { return false }
        guard !target.assignments.contains(where:{ $0.memberID == value.member }) else { return true }
        let role=target.assignments.first?.role ?? (target.kind == .review ? .testing : target.kind == .audit ? .audit : .discussion)
        change { graph in
            try graph.assign(value.member,to:target.id)
            if let i=graph.works.firstIndex(where:{ $0.id == target.id }),let j=graph.works[i].assignments.firstIndex(where:{ $0.memberID == value.member }) { graph.works[i].assignments[j].role=role; graph.works[i].assignments[j].prompt=role.defaultPrompt }
        }
        return editor.graph.work(target.id)?.assignments.contains { $0.memberID == value.member } == true
    }
    override func draggingEntered(_ sender:NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender:NSDraggingInfo) -> NSDragOperation {
        guard let data=sender.draggingPasteboard.data(forType:CollaborationMemberDrag.type),memberDrag(data) != nil else { poolTarget=nil; needsDisplay=true;return [] }
        let point=viewport.world(convert(sender.draggingLocation,from:nil))
        poolTarget=graph.works.reversed().first { Self.rect($0).contains(point) }?.id; needsDisplay=true
        return poolTarget == nil ? [] : .copy
    }
    override func draggingExited(_ sender:NSDraggingInfo?) { poolTarget=nil; needsDisplay=true }
    override func performDragOperation(_ sender:NSDraggingInfo) -> Bool {
        defer { poolTarget=nil; needsDisplay=true }
        guard let data=sender.draggingPasteboard.data(forType:CollaborationMemberDrag.type) else { return false }
        return receiveMember(data,at:convert(sender.draggingLocation,from:nil))
    }
    private func distance(_ point:CGPoint,_ a:CGPoint,_ b:CGPoint) -> CGFloat {
        let dx=b.x-a.x,dy=b.y-a.y,length=dx*dx+dy*dy
        let t = length > 0 ? max(0,min(1,((point.x-a.x)*dx+(point.y-a.y)*dy)/length)) : 0
        return hypot(point.x-a.x-t*dx,point.y-a.y-t*dy)
    }
    private func hitLink(_ point:CGPoint,excluding:UUID? = nil) -> Link? {
        let graph=self.graph
        var nearest:Link?, limit=8/viewport.zoom
        // At a crossing prefer the nearest stroke, then the topmost one.
        for link in links.reversed() {
            if case .pass(let edge) = link,edge.from == excluding || edge.to == excluding { continue }
            if excluding != nil,case .rework = link { continue }
            let path=points(link,in:graph)
            for (a,b) in zip(path,path.dropFirst()) {
                let gap=distance(point,a,b)
                guard gap < limit else { continue }
                if gap < 0.000001 { return link }
                nearest=link
                limit=gap
            }
        }
        return nearest
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner:self,userInfo:nil); tracking=area; addTrackingArea(area)
    }
    override func mouseMoved(with event:NSEvent) {
        let point = viewport.world(convert(event.locationInWindow,from:nil))
        let previous=hoverMember
        hoverMember=nil; hoverDiscussion=nil
        var help:String?
        for work in graph.works.reversed() {
            let seats=avatars(work)
            if previous?.work == work.id, let seat=seats.first(where:{ $0.0.memberID == previous?.member }),
               closeRect(seat.1).contains(point) {
                hoverMember=previous
                break
            }
            if let hit=seats.first(where:{ $0.1.contains(point) }) ?? seats.first(where:{ $0.1.insetBy(dx:-6,dy:-6).contains(point) }) {
                hoverMember=(work.id,hit.0.memberID)
                break
            }
            if Self.rect(work).contains(point) {
                if work.kind == .discussion,NSBezierPath(ovalIn:discussionSymbol(work)).contains(point) {
                    hoverDiscussion=work.id; help=discussionCount(work)
                }
                break
            }
        }
        hoverLink=hitLink(point); previewPoint=point; needsDisplay=true
        if let hit=hoverMember { help=graph.members.first { $0.id == hit.member }?.name }
        if toolTip != help { toolTip=help }
    }
    override func mouseExited(with event:NSEvent) { hoverMember=nil; hoverDiscussion=nil; toolTip=nil; hoverLink=nil; needsDisplay=true }
    override func mouseDown(with event:NSEvent) {
        window?.makeFirstResponder(self); start=convert(event.locationInWindow,from:nil); let point=viewport.world(start); moved=false
        if let link=selectedLink {
            let points=points(link,in:graph)
            for (endpoint,movingSource) in [(points.first,true),(points.last,false)] {
                if let endpoint,hypot(endpoint.x-point.x,endpoint.y-point.y)<10/viewport.zoom {
                    rewiring=(link,movingSource); dragKind=5; previewPoint=point; needsDisplay=true; return
                }
            }
        }
        if let (source,rework) = pending,let target = graph.works.reversed().first(where:{ Self.rect($0).contains(point) }) {
            change { g in if rework { if let i=g.works.firstIndex(where:{ $0.id == source }) { g.works[i].reworkTarget=target.id } } else { try g.connect(.init(from:source,to:target.id)) } }; pending=nil; return
        }
        for work in graph.works.reversed() {
            for rework in [false,true] where hypot(port(work,rework:rework).x-point.x,port(work,rework:rework).y-point.y) < 10/viewport.zoom {
                pending=(work.id,rework); dragKind=4; previewPoint=point; needsDisplay=true; return
            }
            for (assignment,rect) in avatars(work) {
                if hoverMember?.work == work.id, hoverMember?.member == assignment.memberID, closeRect(rect).contains(point) {
                    hoverMember=nil; toolTip=nil
                    change { try $0.unassign(assignment.memberID,from:work.id) }
                    return
                }
                if rect.contains(point) { dragKind=3; dragMember=assignment.memberID; dragSource=work.id; return }
            }
            if work.kind == .discussion {
                if policyRect(work).contains(point) { ruleMenu(work,leader:false,at:start); return }
                if leaderRect(work).contains(point) { ruleMenu(work,leader:true,at:start); return }
                if roundRect(work).contains(point) { beginInline(work,kind:.rounds); return }
            }
            else if CGRect(x:body(work).minX+14,y:body(work).minY+84,width:112,height:22).contains(point) { beginInline(work,kind:.concurrency); return }
            if Self.rect(work).contains(point) {
                selectedWork=work.id; selectedLink=nil; toolTip=nil; needsDisplay=true
                if event.clickCount == 2 { beginInline(work,kind:point.y < body(work).minY+42 ? .name : work.kind == .discussion ? .rounds : .concurrency); return }
                dragKind=2; dragWork=work.id; originalPosition=work.position; return
            }
        }
        if selectReturnLabel(at:point) { return }
        if let link=hitLink(point) { selectLink(link);return }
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
                let existing=target.assignments.first { $0.memberID == member }
                let original=source.flatMap { graph.work($0)?.assignments.first { $0.memberID == member } }
                let duty=existing?.duty ?? (target.kind == .review ? original?.duty : nil) ?? .participant
                change { try $0.assign(member,to:target.id,duty:duty,from:source,copy:copy) }
            } else if !moved { onSelectMember?(member) }
        }
        if dragKind == 4,moved,let (source,rework)=pending {
            if let target=graph.works.reversed().first(where:{ Self.rect($0).contains(point) }) {
                change { g in if rework { if let i=g.works.firstIndex(where:{ $0.id == source }) { g.works[i].reworkTarget=target.id } } else { try g.connect(.init(from:source,to:target.id)) } }
            }
            pending=nil
        }
        if dragKind == 5,moved,let (link,movingSource)=rewiring,let target=graph.works.reversed().first(where:{ Self.rect($0).contains(point) }) {
            let old:Graph.Edge,isRework:Bool
            switch link { case .pass(let edge):old=edge; isRework=false; case .rework(let from,let to):old = .init(from:from,to:to); isRework=true }
            let replacement=Graph.Edge(from:movingSource ? target.id : old.from,to:movingSource ? old.to : target.id)
            change { graph in
                if isRework { try graph.reconnectRework(old,to:replacement) } else { try graph.reconnect(old,to:replacement) }
            }
            if isRework,editor.graph.work(replacement.from)?.reworkTarget == replacement.to { selectedLink = .rework(replacement.from,replacement.to) }
            else if !isRework,editor.graph.edges.contains(replacement) { selectedLink = .pass(replacement) }
        }
        resetGesture(); needsDisplay=true
    }
    private func resetGesture() {
        dragKind=0; dragWork=nil; dragMember=nil; dragSource=nil; movingPosition=nil; insertion=nil; rewiring=nil; previewPoint=nil; moved=false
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
    @objc func undo(_ sender:Any?) { if let onUndo { onUndo(false) } else { editor.undo(); onChanged?(); needsDisplay=true }; reconcileSelection() }
    @objc func redo(_ sender:Any?) { if let onUndo { onUndo(true) } else { editor.redo(); onChanged?(); needsDisplay=true }; reconcileSelection() }
    override func cancelOperation(_ sender:Any?) {
        if let inline { inline.removeFromSuperview(); self.inline=nil; inlineTarget=nil; window?.makeFirstResponder(self); return }
        if pending != nil || dragKind != 0 { pending=nil; resetGesture(); needsDisplay=true; return }
        select(nil)
    }
    func deleteSelection() {
        if let id=selectedWork { change { try $0.removeWork(id) }; select(nil) }
        else if let link=selectedLink {
            change { g in switch link { case .pass(let edge): g.edges.removeAll { $0 == edge }; case .rework(let from,_): if let i=g.works.firstIndex(where:{ $0.id == from }) { g.works[i].reworkTarget=nil } } }
            selectedLink=nil
        }
    }
    func finishInlineEditing() -> Bool {
        guard inline != nil else { return true }
        return window?.makeFirstResponder(self) == true && inline == nil
    }
    private func positionInline() {
        guard let inline, let (id,kind)=inlineTarget, let work=graph.work(id) else { return }
        let r=body(work)
        let target = kind == .rounds ? roundRect(work) :
            CGRect(x:r.minX+(kind == .name ? 24 : 14),y:r.minY+(kind == .name ? 14 : 84),
                   width:kind == .name ? r.width-40 : 112,height:22)
        let anchor=viewport.screen(.init(x:target.minX,y:target.midY))
        let width=max(kind == .name ? 130 : 64,target.width*viewport.zoom)
        inline.frame = .init(x:anchor.x,y:anchor.y-13,width:width,height:26)
    }
    private func beginInline(_ work:Graph.Work,kind:Inline) {
        inline?.removeFromSuperview(); let field=NSTextField(); field.delegate=self; field.font = .systemFont(ofSize:13)
        field.isBezeled=false; field.isBordered=false; field.drawsBackground=true; field.backgroundColor=Theme.dyn("inputBg"); field.hbText="text"
        field.wantsLayer=true; field.layer?.cornerRadius=4; field.layer?.borderWidth=1; field.layer?.hbBorder="line"
        field.stringValue = kind == .name ? work.name : String(kind == .concurrency ? work.concurrency : kind == .rounds ? work.roundLimit : work.retryLimit)
        field.setAccessibilityIdentifier("collaboration-inline-edit"); addSubview(field); inline=field; inlineTarget=(work.id,kind)
        positionInline()
        field.selectText(nil)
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
            if work.kind == .discussion { element.setAccessibilityHelp(discussionCount(work)) }
            element.setAccessibilityFrame(window?.convertToScreen(convert(local,to:nil)) ?? .zero)
            element.press={ [weak self] in self?.select(work.id) }; return element
        }
        let targets=returns(in:graph).compactMap { group -> CollaborationWorkElement? in
            guard let target=graph.work(group.target) else { return nil }
            let element=CollaborationWorkElement(),rect=group.labelRect,origin=viewport.screen(rect.origin)
            let local=CGRect(origin:origin,size:.init(width:rect.width*viewport.zoom,height:rect.height*viewport.zoom))
            element.setAccessibilityRole(.button);element.setAccessibilityParent(self)
            element.setAccessibilityIdentifier("collaboration-return-target-"+target.id.uuidString)
            element.setAccessibilityLabel(String(format:L("%@ · %d 条返工"),target.name,group.branches.count))
            element.setAccessibilityFrame(window?.convertToScreen(convert(local,to:nil)) ?? .zero)
            element.press={ [weak self] in
                guard let self,self.returns(in:self.graph).contains(where:{ $0.target==target.id }) else { return };self.select(target.id)
            };return element
        }
        let branches=graph.works.compactMap { work -> CollaborationWorkElement? in
            guard let target=work.reworkTarget,let destination=graph.work(target) else { return nil }
            let element=CollaborationWorkElement(),rect=returnSourceLabel(port(work,rework:true)),origin=viewport.screen(rect.origin)
            let local=CGRect(origin:origin,size:.init(width:rect.width*viewport.zoom,height:rect.height*viewport.zoom))
            element.setAccessibilityRole(.button);element.setAccessibilityParent(self)
            element.setAccessibilityIdentifier("collaboration-return-source-"+work.id.uuidString)
            element.setAccessibilityLabel(String(format:L("%@ 未通过退回 %@"),work.name,destination.name))
            element.setAccessibilityFrame(window?.convertToScreen(convert(local,to:nil)) ?? .zero)
            element.press={ [weak self] in
                guard let self,self.graph.work(work.id)?.reworkTarget==target else { return };self.selectLink(.rework(work.id,target))
            };return element
        }
        return works+targets+branches+subviews
    }
}
