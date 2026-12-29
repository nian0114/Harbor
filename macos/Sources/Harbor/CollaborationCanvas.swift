import AppKit
import HarborKit

private final class CollaborationWorkElement:NSAccessibilityElement {
    var press:(()->Void)?
    var focus:((Bool)->Void)?
    override func setAccessibilityFocused(_ focused:Bool) {
        super.setAccessibilityFocused(focused)
        focus?(focused)
    }
    override func accessibilityPerformPress() -> Bool { press?(); return press != nil }
}

final class CollaborationCanvas:NSView,NSTextFieldDelegate {
    typealias Graph = CollaborationGraph
    enum Link:Hashable { case pass(Graph.Edge),rework(UUID,UUID) }
    enum Inline { case name,concurrency,rounds,retries }
    var editor:CollaborationEditor { didSet { resetGesture(); clearHover(); pending=nil; focused=nil; selectedWork=nil; selectedLink=nil; updateReturnMotion(); needsDisplay=true } }
    var apply:((@escaping (inout Graph)throws->Void)->Void)?
    var onSelectWork:((UUID?)->Void)?,onSelectMember:((UUID)->Void)?,onChanged:(()->Void)?,onError:((Error)->Void)?
    private(set) var viewport = CollaborationViewport() {
        didSet { positionInline(); clearHover(); updateReturnMotion() }
    }
    private(set) var selectedWork:UUID?,selectedLink:Link?
    private var pending:(UUID,Bool)?,previewPoint:CGPoint?,insertion:Graph.Edge?
    private var rewiring:(Link,Bool)?
    private var dragKind = 0,dragWork:UUID?,dragMember:UUID?,dragSource:UUID?,start = CGPoint.zero,originalPan = CGPoint.zero,originalPosition = Graph.Point()
    private var movingPosition:Graph.Point?,moved = false
    private var hoverMember:(work:UUID,member:UUID)?
    private var hoverWork:UUID?
    private enum Focus:Equatable { case work(UUID),link(Link) }
    private var focused:Focus? { didSet { updateReturnMotion(); needsDisplay=true } }
    private var hoverLink:Link?,tracking:NSTrackingArea?,themeObserver:NSObjectProtocol?
    private var inline:NSTextField?,inlineTarget:(UUID,Inline)?
    private var poolTarget:UUID? { didSet { if oldValue != poolTarget { updateReturnMotion() } } }
    private var motionTimer:Timer?,motionObserver:NSObjectProtocol?,occlusionObserver:NSObjectProtocol?,resignObserver:NSObjectProtocol?
    private(set) var dashPhase:CGFloat=0
    private var routedGraph:Graph?,routedDragWork:UUID?,routedPoints:[Link:[CGPoint]]=[:]
    private var routedReturns:[CollaborationReturns.Group]?
    var presentMenu:((NSMenu,CGPoint)->Void)?
    var returnMotionActive:Bool { motionTimer != nil }
    override var isFlipped:Bool { true }
    override var acceptsFirstResponder:Bool { true }
    private let reduceMotion:()->Bool
    convenience init(editor:CollaborationEditor) {
        self.init(editor:editor,reduceMotion:{ ViewEntrance.reduceMotion })
    }
    init(editor:CollaborationEditor,reduceMotion:@escaping ()->Bool) {
        self.reduceMotion=reduceMotion
        self.editor=editor; super.init(frame:.zero); wantsLayer=true
        setAccessibilityIdentifier("collaboration-canvas"); setAccessibilityRole(.group); setAccessibilityLabel(L("工作关系画布"))
        registerForDraggedTypes([CollaborationMemberDrag.type])
        themeObserver = NotificationCenter.default.addObserver(forName:.init("hb.app.theme"),object:nil,queue:.main) { [weak self] _ in self?.needsDisplay=true }
        motionObserver=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil,queue:.main) { [weak self] _ in self?.updateReturnMotion() }
        resignObserver=NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,object:nil,queue:.main) { [weak self] note in
            guard let self,note.object as AnyObject? === self.window else { return }
            self.clearHover(); self.focused=nil
        }
        occlusionObserver=NotificationCenter.default.addObserver(forName:NSWindow.didChangeOcclusionStateNotification,object:nil,queue:.main) { [weak self] note in
            guard let self,note.object as AnyObject? === self.window else { return }; self.updateReturnMotion()
        }
    }
    required init?(coder:NSCoder) { nil }
    deinit {
        motionTimer?.invalidate()
        if let themeObserver { NotificationCenter.default.removeObserver(themeObserver) }
        if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); clearHover(); updateReturnMotion() }
    override func viewDidHide() { super.viewDidHide(); clearHover(); updateReturnMotion() }
    override func viewDidUnhide() { super.viewDidUnhide(); updateReturnMotion() }
    private func highlights(_ work:UUID) -> Bool {
        selectedWork == work || hoverWork == work || focused == .work(work) || poolTarget == work || inlineTarget?.0 == work
    }
    func tracesReturn(from source:UUID,to target:UUID) -> Bool {
        let link=Link.rework(source,target)
        return highlights(source) || highlights(target) || selectedLink == link || hoverLink == link ||
            focused == .link(link) || rewiring?.0 == link || (pending?.0 == source && pending?.1 == true)
    }
    private var hasActiveReturn:Bool {
        editor.graph.works.contains { work in
            guard let target=work.reworkTarget else { return false }
            return tracesReturn(from:work.id,to:target)
        }
    }
    func updateReturnMotion() {
        guard hasActiveReturn,let window,window.isVisible,window.occlusionState.contains(.visible),
              !window.isMiniaturized,!isHiddenOrHasHiddenAncestor,bounds.width>0,bounds.height>0,!reduceMotion() else {
            motionTimer?.invalidate(); motionTimer=nil
            if dashPhase != 0 { dashPhase=0; needsDisplay=true }
            return
        }
        guard motionTimer == nil else { return }
        let start=ProcessInfo.processInfo.systemUptime
        let timer=Timer(timeInterval:1/24.0,repeats:true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.updateReturnMotion()
            guard self.motionTimer === timer else { return }
            let elapsed=ProcessInfo.processInfo.systemUptime-start
            self.dashPhase = -30 * CGFloat(elapsed.truncatingRemainder(dividingBy:1.4)/1.4)
            self.needsDisplay=true
        }
        timer.tolerance=0.004; motionTimer=timer; RunLoop.main.add(timer,forMode:.common)
    }
    private var graph:Graph {
        var value = editor.graph
        if let id = dragWork,let position = movingPosition,let i = value.works.firstIndex(where:{ $0.id == id }) { value.works[i].position=position }
        return value
    }
    static func rect(_ work:Graph.Work) -> CGRect {
        let offset=work.designOffset
        return .init(x:work.position.x+offset.x,y:work.position.y+offset.y,width:work.designWidth,height:work.designHeight)
    }
    func meetingRing(_ work:Graph.Work) -> CGRect {
        let r=Self.rect(work)
        return .init(x:r.midX-150,y:r.minY,width:300,height:228)
    }
    func body(_ work:Graph.Work) -> CGRect {
        guard work.kind == .discussion else { return Self.rect(work) }
        let r=Self.rect(work),top=meetingRing(work).midY+166
        return .init(x:r.midX-117,y:top,width:234,height:r.maxY-top)
    }
    func avatars(_ work:Graph.Work) -> [(Graph.Assignment,CGRect)] {
        if work.kind == .discussion {
            let ring=meetingRing(work),visible=work.assignments.prefix(8),count=visible.count
            return visible.enumerated().map { i,assignment in
                let degrees = count == 2 ? (i == 0 ? -145.0 : -35.0) :
                    (count.isMultiple(of:4) ? -45.0 : -90.0) + Double(i)*360/Double(count)
                let angle=degrees*Double.pi/180
                let x=ring.midX+cos(angle)*ring.width/2, y=ring.midY+sin(angle)*ring.height/2
                return (assignment,.init(x:x-19,y:y-19,width:38,height:38))
            }
        }
        let r=body(work)
        var result:[(Graph.Assignment,CGRect)] = []
        for duty in [Graph.Duty.participant,.onDemand] {
            let count = work.kind == .execution ? 3 : 4
            for (i,assignment) in work.assignments.filter({ $0.duty == duty }).prefix(count).enumerated() {
                result.append((assignment,.init(x:r.minX+11+CGFloat(i)*28,y:r.minY+(duty == .onDemand ? 126 : 94),width:24,height:24)))
            }
        }
        return result
    }
    func seatName(_ rect:CGRect) -> CGRect {
        .init(x:rect.midX-48,y:rect.maxY+5,width:96,height:16)
    }
    func closeRect(_ rect:CGRect) -> CGRect {
        rect.width == 38 ? .init(x:rect.midX+11,y:rect.minY-4,width:17,height:17) :
            .init(x:rect.maxX-10,y:rect.minY-5,width:15,height:15)
    }
    // Shift a port away from a seat occupying the east or west pole.
    private func meetingPort(_ work:Graph.Work,incoming:Bool,rework:Bool) -> CGPoint {
        let ring=meetingRing(work),r=Self.rect(work),x=incoming ? r.minX : r.maxX
        let seats=avatars(work).map { $0.1 }
        // The third seat can block every lower candidate through +96.
        // Keep looking below its label, clear of the card at +166.
        let offsets:[CGFloat] = rework ? [24,48,72,96,120] : [0,-24,-48,-72,-96]
        for offset in offsets {
            let p=CGPoint(x:x,y:ring.midY+offset)
            if !seats.contains(where:{ rect in
                rect.insetBy(dx:-10,dy:-14).contains(p) || seatName(rect).insetBy(dx:-10,dy:-10).contains(p)
            }) { return p }
        }
        return .init(x:x,y:ring.midY+(rework ? 144 : -120))
    }
    func port(_ work:Graph.Work,rework:Bool) -> CGPoint {
        if work.kind == .discussion { return meetingPort(work,incoming:false,rework:rework) }
        let r=body(work)
        // CSS places the top of a 16-point port button at 18 / 50.
        return .init(x:r.maxX,y:r.minY+(rework ? 50 : 18)+8)
    }
    private func incoming(_ work:Graph.Work) -> CGPoint {
        if work.kind == .discussion { return meetingPort(work,incoming:true,rework:false) }
        let r=body(work); return .init(x:r.minX,y:port(work,rework:false).y)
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
        let groups=CollaborationReturns.sidePortLayout(graph.works.map { .init(id:$0.id,rect:Self.rect($0),outgoing:port($0,rework:true),incoming:incoming($0),target:$0.reworkTarget) })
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
        for work in graph.works {
            if work.kind == .discussion {
                for (_,rect) in avatars(work) { content=content.union(rect.insetBy(dx:-4,dy:-12)).union(seatName(rect)) }
            }
            if work.reworkTarget != nil { content=content.union(returnSourceLabel(port(work,rework:true))) }
        }
        for link in links { for point in points(link,in:graph) { content=content.union(.init(x:point.x,y:point.y,width:1,height:1)) } }
        for group in returns(in:graph) { content=content.union(group.labelRect) }
        viewport.fit(content,in:bounds.size,padding:64); needsDisplay=true
    }
    func zoom(_ factor:CGFloat,at point:CGPoint? = nil) { viewport.scale(factor,around:point ?? .init(x:bounds.midX,y:bounds.midY)); needsDisplay=true }
    func select(_ id:UUID?) { selectedWork=id; selectedLink=nil; toolTip=nil; updateReturnMotion(); onSelectWork?(id); needsDisplay=true }
    private func change(_ body:@escaping (inout Graph)throws->Void) {
        if let apply { apply(body) }
        else { do { try editor.edit(body); onChanged?(); needsDisplay=true } catch { onError?(error) } }
        reconcileSelection()
    }
    func reconcileSelection() {
        if let selectedLink,!links.contains(selectedLink) { self.selectedLink=nil; toolTip=nil }
        if let hoverLink,!links.contains(hoverLink) { self.hoverLink=nil }
        updateReturnMotion()
    }
    private func label(_ string:String,in rect:CGRect,size:CGFloat = 12,color:String = "text",weight:NSFont.Weight = .regular,center:Bool = false,ink:NSColor? = nil) {
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail; paragraph.alignment = center ? .center : .left
        (string as NSString).draw(in:rect,withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:ink ?? Theme.color(color),.paragraphStyle:paragraph])
    }
    private func tone(_ kind:Graph.WorkKind) -> String { kind == .review ? "workAmber" : kind == .audit ? "workViolet" : "blue" }
    func returnTone(_ link:Link) -> String {
        guard case .rework(_,let target)=link else { return "blue" }
        let targets=Array(Set(graph.works.compactMap(\.reworkTarget))).sorted { $0.uuidString < $1.uuidString }
        return ["workReturn0","workReturn1","workReturn2","workReturn3","workReturn4"][(targets.firstIndex(of:target) ?? 0)%5]
    }
    func avatarColor(_ member:Graph.Member) -> NSColor {
        let key=(member.binding?.paneID ?? member.id).uuidString
        switch key.utf8.reduce(0,{ $0+Int($1) }) % 6 {
        case 1:return Theme.color("greenPillFg")
        case 2:return Theme.color("workAmber")
        case 3:return Theme.color("workViolet")
        case 4:return Theme.color("workCobalt")
        case 5:return Theme.color("pillErrFg")
        default:return Theme.color("blue")
        }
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
        for edge in graph.edges { drawFlow(edge,in:graph) }
        let groups=returns(in:graph)
        for group in groups { drawReturn(group,in:graph) }
        for group in groups { drawReturnMarkers(group,in:graph) }
        for work in graph.works { draw(work,in:graph) }
        if let link=selectedLink {
            let path=points(link,in:graph)
            for point in [path.first,path.last].compactMap({ $0 }) {
                let radius=min(10,5/viewport.zoom),circle=NSBezierPath(ovalIn:.init(x:point.x-radius,y:point.y-radius,width:2*radius,height:2*radius))
                Theme.color("content").setFill(); circle.fill(); Theme.color(returnTone(link)).setStroke(); circle.lineWidth=1.5/viewport.zoom; circle.stroke()
            }
        }
        if let (link,movingSource)=rewiring,let point=previewPoint {
            let points=points(link,in:graph)
            if let fixed=movingSource ? points.last : points.first {
                stroke([fixed,point],color:Theme.color(returnTone(link)),width:2.2,dashes:[6,4])
            }
        }
        if let (id,rework) = pending,let work = graph.work(id),let point = previewPoint {
            stroke([port(work,rework:rework),point],color:Theme.color(rework ? "workAmber" : "blue"),width:2.2,dashes:[6,4])
        }
        if let insertion,let from = graph.work(insertion.from),let to = graph.work(insertion.to),let point = previewPoint {
            label(String(format:L("插入 %@ → %@"),from.name,to.name),in:.init(x:point.x+12,y:point.y-30,width:340,height:24),size:13,color:"greenPillFg",weight:.semibold)
        }
        NSGraphicsContext.restoreGraphicsState()
        if graph.works.isEmpty { label(L("添加工作并连接依赖，开始自定义编排"),in:bounds.insetBy(dx:24,dy:max(20,bounds.height/2-15)),size:14,color:"text2",center:true) }
    }
    struct FlowStyle:Equatable {
        let role:String,width:CGFloat,dashes:[CGFloat]
        init(_ role:String,_ width:CGFloat,_ dashes:[CGFloat]=[]) {
            self.role=role; self.width=width; self.dashes=dashes
        }
    }
    func flowStyle(_ edge:Graph.Edge) -> FlowStyle {
        if insertion == edge { return .init("green",3.6,[6,4]) }
        if selectedLink == .pass(edge) { return .init("blue",3) }
        if selectedWork == edge.from || selectedWork == edge.to { return .init("blue",2.35) }
        if hoverLink == .pass(edge) { return .init("grad2",2.2) }
        return .init("lineStrong",1.85)
    }
    private func drawFlow(_ edge:Graph.Edge,in graph:Graph) {
        let style=flowStyle(edge)
        stroke(points(.pass(edge),in:graph),color:Theme.color(style.role),width:style.width,dashes:style.dashes,arrow:true)
    }
    private func stroke(_ points:[CGPoint],color:NSColor,width:CGFloat,dashes:[CGFloat]=[],phase:CGFloat=0,arrow:Bool=false) {
        guard points.count>=2 else { return }
        let path=NSBezierPath(); path.move(to:points[0]); points.dropFirst().forEach { path.line(to:$0) }
        let scale=max(1,0.75/viewport.zoom)
        color.setStroke(); path.lineWidth=width*scale
        if !dashes.isEmpty { path.setLineDash(dashes.map { $0*scale },count:dashes.count,phase:phase*scale) }
        path.stroke()
        guard arrow else { return }
        let end=points.last!,previous=points[points.count-2],angle=atan2(end.y-previous.y,end.x-previous.x)
        let head=NSBezierPath(); head.move(to:end)
        let length=min(10*scale,hypot(end.x-previous.x,end.y-previous.y))
        for side in [-0.45,0.45] {
            head.line(to:.init(x:end.x-cos(angle+side)*length,y:end.y-sin(angle+side)*length))
        }
        head.close(); color.setFill(); head.fill()
    }
    private func drawReturn(_ group:CollaborationReturns.Group,in graph:Graph) {
        let tone=returnTone(.rework(group.target,group.target)),color=Theme.color(tone)
        let active=group.branches.keys.filter { tracesReturn(from:$0,to:group.target) }
        let muted=selectedWork != nil || selectedLink != nil
        let base=color.withAlphaComponent(active.isEmpty ? (muted ? 0.24 : 0.82) : 1)
        let paths=Array(group.branches.values)+[group.trunk]
        for path in paths+[group.inlet] { stroke(path,color:Theme.color("content"),width:6) }
        for path in paths { stroke(path,color:base,width:1.75,dashes:[6,5]) }
        stroke(group.inlet,color:base,width:1.75,dashes:[6,5],arrow:true)
        // Only the overlay travels. Shared legs follow the highlighted source's full path.
        for source in active {
            stroke(points(.rework(source,group.target),in:graph),color:color,width:3,dashes:[6,5],phase:dashPhase,arrow:true)
        }
    }
    private func drawReturnMarkers(_ group:CollaborationReturns.Group,in graph:Graph) {
        guard let target=graph.work(group.target) else { return }
        let tone=returnTone(.rework(group.target,group.target)),ink=Theme.color(tone)
        let radius=max(3.2,2.5/viewport.zoom)
        for point in group.junctions {
            let dot=NSBezierPath(ovalIn:.init(x:point.x-radius,y:point.y-radius,width:2*radius,height:2*radius))
            ink.setFill(); dot.fill(); Theme.color("content").setStroke(); dot.lineWidth=1.8; dot.stroke()
        }
        func marker(_ rect:CGRect,radius:CGFloat,hover:Bool) {
            let path=NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius)
            Theme.color("card").setFill(); path.fill()
            let border=Theme.color("line").blended(withFraction:0.45,of:ink) ?? ink
            (hover ? ink : border).setStroke(); path.lineWidth=hover ? 1.5 : 1.1; path.stroke()
        }
        for (index,source) in graph.works.filter({ $0.reworkTarget != nil }).enumerated() where source.reworkTarget == group.target {
            let rect=returnSourceLabel(port(source,rework:true)).insetBy(dx:4,dy:0)
            marker(rect,radius:6,hover:hoverLink == .rework(source.id,target.id))
            label("R\(index+1)",in:rect.insetBy(dx:2,dy:3),size:10,color:tone,weight:.bold,center:true)
        }
        marker(group.labelRect,radius:8,hover:hoverWork == target.id)
        label("↶ "+String(format:L("%@ · %d 条返工"),target.name,group.branches.count),in:group.labelRect.insetBy(dx:5,dy:2),size:11,color:tone,weight:.semibold)
    }
    // Keep the 40-point hit area around the 32-point number badge.
    func returnSourceLabel(_ anchor:CGPoint)->CGRect { .init(x:anchor.x+23,y:anchor.y+43,width:40,height:20) }
    private func selectLink(_ link:Link) {
        selectedWork=nil;selectedLink=link;updateReturnMotion();toolTip=L("选中连线后拖动端点改接；按 Esc 取消");onSelectWork?(nil);needsDisplay=true
    }
    private func returnLabel(at point:CGPoint)->Focus? {
        if let group=returns(in:graph).last(where:{ $0.labelRect.contains(point) }) {
            return .work(group.target)
        }
        if let work=graph.works.last(where:{ $0.reworkTarget != nil && returnSourceLabel(port($0,rework:true)).contains(point) }),let target=work.reworkTarget {
            return .link(.rework(work.id,target))
        }
        return nil
    }
    private func discussionSymbol(_ work:Graph.Work) -> CGRect {
        let ring=meetingRing(work)
        return CGRect(x:ring.midX-34,y:ring.midY-34,width:68,height:68)
    }
    private func discussionCount(_ work:Graph.Work) -> String {
        String(format:L("%d 人讨论"),work.assignments.count)
    }
    private func drawDiscussionSymbol(_ work:Graph.Work) {
        let rect = discussionSymbol(work)
        let active = highlights(work.id)
        Theme.color(active ? "accentRing" : "accentSoft").setFill()
        NSBezierPath(ovalIn:rect.insetBy(dx:-8,dy:-8)).fill()
        let badge = NSBezierPath(ovalIn:rect.insetBy(dx:1,dy:1))
        fillCard(badge,raised:active)
        Theme.color(active ? "blue" : "accentBorder").setStroke(); badge.lineWidth=2; badge.stroke()
        hbIcon("nodes",size:26,tint:Theme.dyn("blue")).draw(in:rect.insetBy(dx:21,dy:21),
            from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
    }
    private func fillCard(_ path:NSBezierPath,raised:Bool=false) {
        NSGraphicsContext.saveGraphicsState()
        let shadow=NSShadow(),dark=Theme.isDark
        shadow.shadowColor=Theme.color(raised ? "shadowRaised" : "shadow")
        shadow.shadowBlurRadius=raised ? (dark ? 22 : 18) : (dark ? 3 : 2)
        shadow.shadowOffset = .init(width:0,height:raised ? (dark ? 8 : 6) : 1)
        shadow.set(); Theme.color("card").setFill(); path.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    private func drawMeeting(_ work:Graph.Work) {
        let rect=meetingRing(work),drop=poolTarget == work.id,ring=NSBezierPath(ovalIn:rect)
        let blue=Theme.color("blue"),soft=Theme.color("accentSoft")
        let colors=[drop ? Theme.color("sel") : soft, drop ? soft : blue.withAlphaComponent(0.03),NSColor.clear]
        if let context=NSGraphicsContext.current?.cgContext,
           let gradient=CGGradient(colorsSpace:CGColorSpace(name:CGColorSpace.sRGB),colors:colors.map { $0.cgColor } as CFArray,
                                   locations:[0,drop ? 0.68 : 0.66,drop ? 0.74 : 0.72]) {
            context.saveGState()
            context.translateBy(x:rect.midX,y:rect.midY); context.scaleBy(x:rect.width/2,y:rect.height/2)
            context.addEllipse(in:.init(x:-1,y:-1,width:2,height:2)); context.clip()
            context.drawRadialGradient(gradient,startCenter:.zero,startRadius:0,endCenter:.zero,endRadius:sqrt(2),options:[])
            context.restoreGState()
        }
        if !drop { ring.setLineDash([5,4],count:2,phase:0) }
        (drop || pending != nil ? blue : Theme.color("accentBorder")).setStroke()
        ring.lineWidth=1.5; ring.stroke()
        drawDiscussionSymbol(work)
    }
    private func drawCard(_ work:Graph.Work,color:NSColor) {
        let rect=body(work),active=selectedWork == work.id || poolTarget == work.id
        let hover=hoverWork == work.id && work.kind != .discussion
        let linkTarget=pending != nil && work.kind != .discussion
        let path=NSBezierPath(roundedRect:rect.insetBy(dx:0.5,dy:0.5),xRadius:13,yRadius:13)
        if active {
            let ring=work.kind == .review || work.kind == .audit ? color.withAlphaComponent(0.24) : Theme.color("accentRing")
            ring.setFill(); NSBezierPath(roundedRect:rect.insetBy(dx:-3,dy:-3),xRadius:16,yRadius:16).fill()
        }
        fillCard(path,raised:active || hover)
        let line=Theme.color("line"),border=hover ? line.blended(withFraction:0.46,of:color) ?? line : line
        if linkTarget { path.setLineDash([4,3],count:2,phase:0) }
        (linkTarget ? Theme.color("blue") : active ? color : border).setStroke(); path.lineWidth=1; path.stroke()
    }
    private static let nameWeight=NSFont.Weight(rawValue:(NSFont.Weight.semibold.rawValue+NSFont.Weight.bold.rawValue)/2)
    private func drawKind(_ work:Graph.Work,color:NSColor) {
        let icon:String,soft:NSColor,border:NSColor
        switch work.kind {
        case .review: icon="check"; soft=Theme.color("workAmberSoft"); border=Theme.color("workAmberBorder")
        case .audit: icon="shield"; soft=Theme.color("workVioletSoft"); border=Theme.color("workVioletBorder")
        default: icon="terminal"; soft=Theme.color("accentSoft"); border=Theme.color("accentBorder")
        }
        let r=body(work),rect=CGRect(x:r.minX+11,y:r.minY+8,width:22,height:22)
        let box=NSBezierPath(roundedRect:rect.insetBy(dx:0.5,dy:0.5),xRadius:7,yRadius:7)
        soft.setFill(); box.fill(); border.setStroke(); box.stroke()
        hbIcon(icon,size:13,tint:color).draw(in:rect.insetBy(dx:4.5,dy:4.5),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        label(work.kind.localizedTitle,in:.init(x:rect.maxX+6,y:rect.minY+4,width:84,height:16),size:10,color:tone(work.kind),weight:Self.nameWeight)
    }
    private func drawAvatar(_ assignment:Graph.Assignment,rect:CGRect,work:Graph.Work,member:Graph.Member) {
        let meeting=work.kind == .discussion,leader=work.leaderID == member.id
        let hover=hoverMember?.work == work.id && hoverMember?.member == member.id
        let ink=avatarColor(member),name=member.name
        if meeting {
            Theme.color("content").setFill(); NSBezierPath(ovalIn:rect.insetBy(dx:-4,dy:-4)).fill()
            if leader || hover {
                let outline=NSBezierPath(ovalIn:rect.insetBy(dx:-3,dy:-3))
                Theme.color(leader ? "workAmber" : "blue").setStroke(); outline.lineWidth=2; outline.stroke()
            }
        }
        let circle=NSBezierPath(ovalIn:rect)
        Theme.color("card").setFill(); circle.fill(); ink.withAlphaComponent(0.14).setFill(); circle.fill()
        let edge=NSBezierPath(ovalIn:rect.insetBy(dx:0.625,dy:0.625))
        ink.withAlphaComponent(0.32).setStroke(); edge.lineWidth=1.25; edge.stroke()
        let mark=String(name.filter { !$0.isWhitespace }.prefix(2))
        label(mark,in:rect.insetBy(dx:1,dy:meeting ? 11 : 6),size:meeting ? 11.5 : 9,weight:.bold,center:true,ink:ink)
        if meeting {
            let box=seatName(rect),width=(name as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:10,weight:.semibold)]).width
            let bounds=box.insetBy(dx:max(0,(box.width-ceil(width)-16)/2),dy:0)
            let pill=NSBezierPath(roundedRect:bounds,xRadius:8,yRadius:8)
            fillCard(pill); Theme.color("line").setStroke(); pill.stroke()
            label(name,in:bounds.insetBy(dx:6,dy:1),size:10,weight:.semibold,center:true)
            if leader {
                let badge=CGRect(x:rect.midX-21,y:rect.minY-11,width:42,height:13)
                Theme.color("workAmber").setFill(); NSBezierPath(roundedRect:badge,xRadius:6.5,yRadius:6.5).fill()
                label("Leader",in:badge.insetBy(dx:1,dy:1),size:8.5,weight:.bold,center:true,ink:.white)
            }
        }
        if hover {
            let close=closeRect(rect),button=NSBezierPath(ovalIn:close)
            Theme.color("red").setFill(); button.fill(); Theme.color(meeting ? "content" : "card").setStroke(); button.lineWidth=1.5; button.stroke()
            label("×",in:close.insetBy(dx:0,dy:1),size:meeting ? 11 : 10,weight:.bold,center:true,ink:.white)
        }
    }
    private func draw(_ work:Graph.Work,in graph:Graph) {
        let r=body(work),color=Theme.color(tone(work.kind)),meeting=work.kind == .discussion
        if meeting { drawMeeting(work) }
        drawCard(work,color:color)
        if !meeting { drawKind(work,color:color) }
        label(work.name.replacingOccurrences(of:"\n",with:" "),in:nameRect(work),size:meeting ? 13 : 12.5,weight:Self.nameWeight,center:meeting)
        let goal=work.goal.isEmpty ? L("点击设置目标与交付物") : work.goal
        label(goal,in:.init(x:r.minX+11,y:r.minY+(meeting ? 29 : 54),width:r.width-22,height:16),size:11,color:"text2",center:meeting)
        Theme.color("rowLine").setFill()
        CGRect(x:r.minX+11,y:r.minY+(meeting ? 47 : 72),width:r.width-22,height:1).fill()
        if meeting {
            label(work.policy.localizedTitle+" ⌄",in:policyRect(work),size:11,color:"text2",center:true)
            label(String(format:L("最多 %d 轮"),work.roundLimit),in:roundRect(work),size:11,color:"text2",center:true)
            let leader=graph.members.first { $0.id == work.leaderID }?.name ?? L("不指定")
            label("Leader · "+leader+" ⌄",in:leaderRect(work),size:11,color:"text2",center:true)
        } else {
            label(String(format:L("同时 %d 人"),work.concurrency),in:concurrencyRect(work),size:10.5,color:"text2")
            for duty in [Graph.Duty.participant,.onDemand] {
                let count=work.assignments.filter { $0.duty == duty }.count
                let extra=count-(work.kind == .execution ? 3 : 4)
                if extra>0 { label("+\(extra)",in:.init(x:r.minX+122,y:r.minY+(duty == .onDemand ? 131 : 99),width:30,height:16),size:10,color:"text3") }
            }
            if work.kind == .review { label(L("按需"),in:.init(x:r.maxX-44,y:r.minY+131,width:38,height:16),size:10,color:"text3",center:true) }
        }
        if graph.upstream(work.id).isEmpty,graph.edges.allSatisfy({ $0.from != work.id }) {
            let rect=CGRect(x:r.maxX-77,y:meeting ? r.maxY+5 : r.minY+10,width:68,height:17)
            let tag=NSBezierPath(roundedRect:rect,xRadius:8.5,yRadius:8.5)
            Theme.color("workAmberSoft").setFill(); tag.fill(); Theme.color("workAmberBorder").setStroke(); tag.stroke()
            label(L("未连接"),in:rect.insetBy(dx:2,dy:1),size:10,color:"workAmber",center:true)
        }
        for (assignment,rect) in avatars(work) {
            if let member=graph.members.first(where:{ $0.id == assignment.memberID }) {
                drawAvatar(assignment,rect:rect,work:work,member:member)
            }
        }
        for rework in [false,true] {
            let p=port(work,rework:rework),rect=CGRect(x:p.x-4,y:p.y-4,width:8,height:8)
            let dot=rework ? NSBezierPath(roundedRect:rect,xRadius:3,yRadius:3) : NSBezierPath(ovalIn:rect)
            let role=rework ? "workAmber" : "blue"
            fillCard(dot); Theme.color(role).setStroke(); dot.lineWidth=2; dot.stroke()
            if selectedWork == work.id || pending?.0 == work.id {
                label(rework ? L("未通过") : L("通过"),in:.init(x:p.x+9,y:p.y-7,width:60,height:15),size:9.5,color:role,weight:Self.nameWeight)
            }
        }
    }
    func nameRect(_ work:Graph.Work) -> CGRect {
        let r=body(work); return .init(x:r.minX+11,y:r.minY+(work.kind == .discussion ? 8 : 33),width:r.width-22,height:20)
    }
    private func concurrencyRect(_ work:Graph.Work) -> CGRect {
        let r=body(work); return .init(x:r.minX+11,y:r.minY+76,width:110,height:17)
    }
    private func policyRect(_ work:Graph.Work) -> CGRect { let r=body(work);return .init(x:r.minX+10,y:r.minY+53,width:118,height:20) }
    private func roundRect(_ work:Graph.Work) -> CGRect { let r=body(work);return .init(x:r.minX+132,y:r.minY+53,width:92,height:20) }
    private func leaderRect(_ work:Graph.Work) -> CGRect { let r=body(work);return .init(x:r.minX+10,y:r.minY+75,width:r.width-20,height:20) }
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
        guard let value=memberDrag(data),let target=graph.works.reversed().first(where:{ contains($0,viewport.world(point)) }) else { return false }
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
        poolTarget=graph.works.reversed().first { contains($0,point) }?.id; needsDisplay=true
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
    private func clearHover() {
        hoverMember=nil; hoverWork=nil; hoverLink=nil; toolTip=nil
    }
    private func contains(_ work:Graph.Work,_ point:CGPoint) -> Bool {
        if body(work).contains(point) { return true }
        guard work.kind == .discussion else { return false }
        return NSBezierPath(ovalIn:meetingRing(work)).contains(point) || avatars(work).contains { _,rect in
            rect.contains(point) || seatName(rect).contains(point)
        }
    }
    private func hitPort(_ work:Graph.Work,_ point:CGPoint) -> Bool? {
        let pass=port(work,rework:false),back=port(work,rework:true)
        let a=hypot(pass.x-point.x,pass.y-point.y),b=hypot(back.x-point.x,back.y-point.y)
        guard min(a,b)<min(10/viewport.zoom,(back.y-pass.y)/2) else { return nil }
        return b<a
    }
    override func mouseMoved(with event:NSEvent) {
        let point=viewport.world(convert(event.locationInWindow,from:nil)),previous=hoverMember
        hoverMember=nil; hoverWork=nil; hoverLink=nil
        var help:String?
        for work in graph.works.reversed() {
            let seats=avatars(work)
            if previous?.work == work.id,let seat=seats.first(where:{ $0.0.memberID == previous?.member }),closeRect(seat.1).contains(point) {
                hoverMember=previous
            } else if let hit=seats.first(where:{ $0.1.contains(point) || (work.kind == .discussion && seatName($0.1).contains(point)) }) {
                hoverMember=(work.id,hit.0.memberID)
            } else if hitPort(work,point) == nil && !contains(work,point) { continue }
            hoverWork=work.id
            if work.kind == .discussion,NSBezierPath(ovalIn:discussionSymbol(work)).contains(point) { help=discussionCount(work) }
            else if nameRect(work).contains(point) { help=work.name }
            break
        }
        if hoverWork == nil {
            switch returnLabel(at:point) {
            case .work(let id):hoverWork=id
            case .link(let link):hoverLink=link
            case nil:hoverLink=hitLink(point)
            }
        }
        previewPoint=point; updateReturnMotion(); needsDisplay=true
        if let hit=hoverMember { help=graph.members.first { $0.id == hit.member }?.name }
        if toolTip != help { toolTip=help }
    }
    override func mouseExited(with event:NSEvent) { clearHover(); updateReturnMotion(); needsDisplay=true }
    override func mouseDown(with event:NSEvent) {
        defer { updateReturnMotion() }
        window?.makeFirstResponder(self); start=convert(event.locationInWindow,from:nil); let point=viewport.world(start); moved=false
        if let link=selectedLink {
            let points=points(link,in:graph)
            for (endpoint,movingSource) in [(points.first,true),(points.last,false)] {
                guard let endpoint,hypot(endpoint.x-point.x,endpoint.y-point.y)<10/viewport.zoom else { continue }
                // At low zoom a handle can cover both ports. The other port still starts a new wire.
                if movingSource {
                    let source:UUID,isReturn:Bool
                    switch link {
                    case .pass(let edge):source=edge.from; isReturn=false
                    case .rework(let from,_):source=from; isReturn=true
                    }
                    if let work=graph.work(source),let hit=hitPort(work,point),hit != isReturn { continue }
                }
                rewiring=(link,movingSource); dragKind=5; previewPoint=point; needsDisplay=true; return
            }
        }
        if let (source,rework) = pending,let target = graph.works.reversed().first(where:{ contains($0,point) }) {
            change { g in if rework { if let i=g.works.firstIndex(where:{ $0.id == source }) { g.works[i].reworkTarget=target.id } } else { try g.connect(.init(from:source,to:target.id)) } }; pending=nil; return
        }
        for work in graph.works.reversed() {
            if let rework=hitPort(work,point) {
                pending=(work.id,rework); dragKind=4; previewPoint=point; needsDisplay=true; return
            }
            for (assignment,rect) in avatars(work) {
                if hoverMember?.work == work.id, hoverMember?.member == assignment.memberID, closeRect(rect).contains(point) {
                    hoverMember=nil; toolTip=nil
                    change { try $0.unassign(assignment.memberID,from:work.id) }
                    return
                }
                if rect.contains(point) || (work.kind == .discussion && seatName(rect).contains(point)) { dragKind=3; dragMember=assignment.memberID; dragSource=work.id; return }
            }
            if work.kind == .discussion {
                if policyRect(work).contains(point) { ruleMenu(work,leader:false,at:start); return }
                if leaderRect(work).contains(point) { ruleMenu(work,leader:true,at:start); return }
                if roundRect(work).contains(point) { beginInline(work,kind:.rounds); return }
            }
            else if concurrencyRect(work).contains(point) { beginInline(work,kind:.concurrency); return }
            if contains(work,point) {
                selectedWork=work.id; selectedLink=nil; toolTip=nil; needsDisplay=true
                if event.clickCount == 2 { beginInline(work,kind:point.y <= nameRect(work).maxY ? .name : work.kind == .discussion ? .rounds : .concurrency); return }
                dragKind=2; dragWork=work.id; originalPosition=work.position; return
            }
        }
        switch returnLabel(at:point) {
        case .work(let id):select(id); return
        case .link(let link):selectLink(link); return
        case nil:break
        }
        if let link=hitLink(point) { selectLink(link);return }
        dragKind=1; originalPan=viewport.pan
    }
    override func mouseDragged(with event:NSEvent) {
        let current=convert(event.locationInWindow,from:nil),dx=current.x-start.x,dy=current.y-start.y
        if hypot(dx,dy) > 3 { moved=true; clearHover() }; previewPoint=viewport.world(current)
        if dragKind == 3,moved,let point=previewPoint {
            poolTarget=graph.works.reversed().first { contains($0,point) }?.id
        }
        updateReturnMotion()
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
            if moved,let target=graph.works.reversed().first(where:{ contains($0,point) }) {
                let copy=event.modifierFlags.contains(.option),source=dragSource
                let existing=target.assignments.first { $0.memberID == member }
                let original=source.flatMap { graph.work($0)?.assignments.first { $0.memberID == member } }
                let duty=existing?.duty ?? (target.kind == .review ? original?.duty : nil) ?? .participant
                change { try $0.assign(member,to:target.id,duty:duty,from:source,copy:copy) }
            } else if !moved { onSelectMember?(member) }
        }
        if dragKind == 4,moved,let (source,rework)=pending {
            if let target=graph.works.reversed().first(where:{ contains($0,point) }) {
                change { g in if rework { if let i=g.works.firstIndex(where:{ $0.id == source }) { g.works[i].reworkTarget=target.id } } else { try g.connect(.init(from:source,to:target.id)) } }
            }
            pending=nil
        }
        if dragKind == 5,moved,let (link,movingSource)=rewiring,let target=graph.works.reversed().first(where:{ contains($0,point) }) {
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
        poolTarget=nil; dragKind=0; dragWork=nil; dragMember=nil; dragSource=nil; movingPosition=nil; insertion=nil; rewiring=nil; previewPoint=nil; moved=false; updateReturnMotion()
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
        defer { updateReturnMotion() }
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
        let target = kind == .rounds ? roundRect(work) : kind == .name ? nameRect(work) : concurrencyRect(work)
        let anchor=viewport.screen(.init(x:target.midX,y:target.midY))
        let width=max(kind == .name ? 130 : 64,target.width*viewport.zoom)
        inline.frame = .init(x:anchor.x-width/2,y:anchor.y-13,width:width,height:26)
    }
    private func beginInline(_ work:Graph.Work,kind:Inline) {
        inline?.removeFromSuperview(); let field=NSTextField(); field.delegate=self
        field.font = .systemFont(ofSize:kind == .name && work.kind != .discussion ? 12.5 : 13,weight:kind == .name ? Self.nameWeight : .regular)
        field.alignment=work.kind == .discussion ? .center : .left
        field.isBezeled=false; field.isBordered=false; field.drawsBackground=true; field.backgroundColor=Theme.dyn("inputBg"); field.hbText="text"
        field.wantsLayer=true; field.layer?.cornerRadius=4; field.layer?.borderWidth=1; field.layer?.hbBorder="line"
        field.stringValue = kind == .name ? work.name : String(kind == .concurrency ? work.concurrency : kind == .rounds ? work.roundLimit : work.retryLimit)
        field.setAccessibilityIdentifier("collaboration-inline-edit"); addSubview(field); inline=field; inlineTarget=(work.id,kind)
        positionInline(); updateReturnMotion()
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
    private func bindFocus(_ element:CollaborationWorkElement,to item:Focus) {
        element.focus={ [weak self] active in
            if active { self?.focused=item }
            else if self?.focused == item { self?.focused=nil }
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
            bindFocus(element,to:.work(work.id))
            element.press={ [weak self] in self?.select(work.id) }; return element
        }
        let targets=returns(in:graph).compactMap { group -> CollaborationWorkElement? in
            guard let target=graph.work(group.target) else { return nil }
            let element=CollaborationWorkElement(),rect=group.labelRect,origin=viewport.screen(rect.origin)
            let local=CGRect(origin:origin,size:.init(width:rect.width*viewport.zoom,height:rect.height*viewport.zoom))
            element.setAccessibilityRole(.button);element.setAccessibilityParent(self)
            bindFocus(element,to:.work(group.target))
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
            bindFocus(element,to:.link(.rework(work.id,target)))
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
