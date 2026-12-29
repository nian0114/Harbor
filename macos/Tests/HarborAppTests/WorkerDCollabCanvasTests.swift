import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkerDCollabCanvasTests:XCTestCase {
    typealias Graph = CollaborationGraph
    // Simulate visibility without ordering a window on screen.
    private final class MotionWindow:NSWindow {
        var covered=false
        override var isVisible:Bool { true }
        override var occlusionState:NSWindow.OcclusionState { covered ? [] : .visible }
    }
    private func mouse(_ canvas:CollaborationCanvas,_ type:NSEvent.EventType,_ point:CGPoint) throws {
        let local=canvas.viewport.screen(point)
        let event=try XCTUnwrap(NSEvent.mouseEvent(with:type,location:canvas.convert(local,to:nil),modifierFlags:[],timestamp:0,
            windowNumber:canvas.window?.windowNumber ?? 0,context:nil,eventNumber:1,clickCount:1,pressure:0))
        switch type {
        case .leftMouseDown:canvas.mouseDown(with:event)
        case .leftMouseDragged:canvas.mouseDragged(with:event)
        case .leftMouseUp:canvas.mouseUp(with:event)
        default:canvas.mouseMoved(with:event)
        }
    }
    private func drag(_ canvas:CollaborationCanvas,_ a:CGPoint,_ b:CGPoint) throws {
        try mouse(canvas,.leftMouseDown,a)
        try mouse(canvas,.leftMouseDragged,b)
        try mouse(canvas,.leftMouseUp,b)
    }
    func testScopedAvatarAndReturnColorsAcrossSkins() throws {
        let original=(Theme.mode,Theme.appThemeID)
        defer { (Theme.mode,Theme.appThemeID)=original }
        var graph=Graph()
        let ids=try (0..<6).map { digit in
            try XCTUnwrap(UUID(uuidString:"00000000-0000-0000-0000-00000000000\(digit)"))
        }
        for id in ids.reversed() {
            var work=Graph.Work(id:id,name:"Loop"); work.reworkTarget=id; graph.works.append(work)
        }
        let canvas=CollaborationCanvas(editor:try CollaborationEditor(graph))
        let avatarRoles=["blue","greenPillFg","workAmber","workViolet","workCobalt","pillErrFg"]
        for theme in AppTheme.all {
            Theme.mode=theme.isDark ? .dark : .light; Theme.appThemeID=theme.id
            for (i,id) in ids.enumerated() {
                let member=Graph.Member(id:id,name:"Name")
                XCTAssertEqual(canvas.avatarColor(member),theme.color(avatarRoles[i]).color)
                XCTAssertEqual(canvas.returnTone(.rework(id,id)),"workReturn\(i%5)")
            }
        }
    }
    func testRoundtableSeatsPortsAndRemovalAtZoom() throws {
        var graph=Graph(),work=Graph.Work(name:"Discussion",kind:.discussion,position:.init(x:60,y:70))
        graph.members=(1...8).map { Graph.Member(name:"Seat \($0)") }
        graph.works=[work]
        let canvas=CollaborationCanvas(editor:try CollaborationEditor(graph))
        let ring=canvas.meetingRing(work),card=canvas.body(work)
        XCTAssertEqual(CollaborationCanvas.rect(work).width,304)
        XCTAssertEqual(ring.size,.init(width:300,height:228))
        XCTAssertEqual(card.width,234); XCTAssertEqual(card.midX,ring.midX)
        XCTAssertEqual(canvas.port(work,rework:false).y,ring.midY)
        XCTAssertEqual(canvas.port(work,rework:true).y,ring.midY+24)
        for count in 1...8 {
            work.assignments=graph.members.prefix(count).map { .init(memberID:$0.id) }
            let seats=canvas.avatars(work)
            XCTAssertEqual(seats.count,count)
            for (_,rect) in seats {
                XCTAssertEqual(rect.size,.init(width:38,height:38))
                let x=(rect.midX-ring.midX)/150,y=(rect.midY-ring.midY)/114
                XCTAssertEqual(x*x+y*y,1,accuracy:0.0001)
                if count == 2 { XCTAssertLessThan(y,0) }
                if count == 4 { XCTAssertEqual(abs(x),sqrt(0.5),accuracy:0.0001) }
                XCTAssertLessThan(canvas.seatName(rect).maxY,card.minY)
                for rework in [false,true] {
                    let port=canvas.port(work,rework:rework)
                    XCTAssertFalse(rect.insetBy(dx:-9,dy:-9).contains(port))
                    XCTAssertFalse(canvas.closeRect(rect).contains(port))
                    let clearance=CGRect(x:port.x-10,y:port.y-10,width:20,height:20)
                    XCTAssertFalse(canvas.seatName(rect).intersects(clearance),"seats: \(count)")
                }
            }
        }
        work.leaderID=graph.members[0].id; graph.works=[work]
        canvas.editor=try CollaborationEditor(graph); canvas.zoom(0.65,at:.zero)
        let seat=try XCTUnwrap(canvas.avatars(work).first?.1),close=canvas.closeRect(seat)
        try mouse(canvas,.mouseMoved,.init(x:seat.midX,y:seat.midY))
        XCTAssertEqual(canvas.toolTip,graph.members[0].name)
        let p=CGPoint(x:close.maxX-2,y:close.midY)
        try mouse(canvas,.mouseMoved,p); try mouse(canvas,.leftMouseDown,p); try mouse(canvas,.leftMouseUp,p)
        XCTAssertEqual(canvas.editor.graph.works[0].assignments,Array(work.assignments.dropFirst()))
        XCTAssertNil(canvas.editor.graph.works[0].leaderID)
        canvas.undo(nil); XCTAssertEqual(canvas.editor.graph,graph)
    }
    func testCompactPortHitRoutesAndInsertionAtSmallZoom() throws {
        var graph=Graph()
        let a=Graph.Work(name:"A"),b=Graph.Work(name:"B",kind:.review,position:.init(x:520,y:0))
        let c=Graph.Work(name:"C",kind:.audit,position:.init(x:240,y:240))
        graph.works=[a,b,c]
        let canvas=CollaborationCanvas(editor:try CollaborationEditor(graph))
        canvas.zoom(0.25,at:.zero)
        for work in graph.works {
            let r=canvas.body(work)
            XCTAssertEqual(r.width,196)
            XCTAssertEqual(canvas.port(work,rework:false),.init(x:r.maxX,y:r.minY+18+8))
            XCTAssertEqual(canvas.port(work,rework:true),.init(x:r.maxX,y:r.minY+50+8))
        }
        let pass=canvas.port(a,rework:false),back=canvas.port(a,rework:true),edge=Graph.Edge(from:a.id,to:b.id)
        try drag(canvas,pass,.init(x:550,y:32))
        XCTAssertEqual(canvas.flowStyle(edge),.init("lineStrong",1.85))
        let middle=CGPoint(x:350,y:pass.y)
        try mouse(canvas,.mouseMoved,middle); XCTAssertEqual(canvas.flowStyle(edge),.init("grad2",2.2))
        try mouse(canvas,.leftMouseDown,middle); try mouse(canvas,.leftMouseUp,middle)
        XCTAssertEqual(canvas.flowStyle(edge),.init("blue",3))
        // The selected flow handle must not steal a drag from the return port at 25%.
        try drag(canvas,back,.init(x:550,y:32))
        XCTAssertEqual(canvas.editor.graph.edges,[edge])
        XCTAssertEqual(canvas.editor.graph.work(a.id)?.reworkTarget,b.id)
        let path=canvas.connectionPoints(.rework(a.id,b.id))
        XCTAssertEqual(path.first,back); XCTAssertGreaterThan(path[1].x,back.x); XCTAssertEqual(path[1].y,back.y)
        XCTAssertEqual(canvas.connectionPoints(.pass(edge)).first,pass)
        let before=canvas.editor.graph
        try mouse(canvas,.leftMouseDown,.init(x:300,y:260))
        try mouse(canvas,.leftMouseDragged,middle)
        XCTAssertEqual(canvas.flowStyle(edge),.init("green",3.6,[6,4]))
        try mouse(canvas,.leftMouseUp,middle)
        let result=canvas.editor.graph
        XCTAssertEqual(result.edges,[.init(from:a.id,to:c.id),.init(from:c.id,to:b.id)])
        XCTAssertEqual(result.work(a.id)?.reworkTarget,b.id)
        let rects=result.works.map(CollaborationCanvas.rect)
        XCTAssertEqual(rects[2].minX-rects[0].maxX,70)
        XCTAssertEqual(rects[1].minX-rects[2].maxX,70)
        canvas.undo(nil); XCTAssertEqual(canvas.editor.graph,before)
    }
    func testLongNamesKeepFullTextAndStayInsideCards() throws {
        var graph=Graph()
        graph.works=Graph.WorkKind.allCases.map { .init(name:String(repeating:"Long name ",count:40),kind:$0) }
        try graph.arrange()
        let canvas=CollaborationCanvas(editor:try CollaborationEditor(graph))
        for work in graph.works {
            let name=canvas.nameRect(work),body=canvas.body(work)
            XCTAssertTrue(body.contains(name)); XCTAssertEqual(name.midX,body.midX)
            try mouse(canvas,.mouseMoved,.init(x:name.midX,y:name.midY))
            XCTAssertEqual(canvas.toolTip,work.name)
        }
    }
    func testSharedReturnLabelsAndBranchSpecificFocus() throws {
        var graph=Graph()
        let target=Graph.Work(name:"Destination")
        var a=Graph.Work(name:"A",position:.init(x:300,y:0)),b=Graph.Work(name:"B",position:.init(x:600,y:0))
        a.reworkTarget=target.id; b.reworkTarget=target.id; graph.works=[target,a,b]
        let canvas=CollaborationCanvas(editor:try CollaborationEditor(graph))
        let group=try XCTUnwrap(canvas.returnGroups().first)
        XCTAssertEqual(group.branches.count,2); XCTAssertFalse(group.junctions.isEmpty)
        let source=canvas.returnSourceLabel(canvas.port(a,rework:true)),p=CGPoint(x:source.maxX-1,y:source.midY)
        try mouse(canvas,.mouseMoved,p)
        XCTAssertTrue(canvas.tracesReturn(from:a.id,to:target.id)); XCTAssertFalse(canvas.tracesReturn(from:b.id,to:target.id))
        try mouse(canvas,.leftMouseDown,p); try mouse(canvas,.leftMouseUp,p)
        XCTAssertEqual(canvas.selectedLink,.rework(a.id,target.id))
        try mouse(canvas,.mouseMoved,.init(x:400,y:500))
        canvas.select(nil)
        let children=try XCTUnwrap(canvas.accessibilityChildren() as? [NSAccessibilityElement])
        let branch=try XCTUnwrap(children.first { $0.accessibilityIdentifier()=="collaboration-return-source-"+b.id.uuidString })
        branch.setAccessibilityFocused(true)
        XCTAssertTrue(canvas.tracesReturn(from:b.id,to:target.id)); XCTAssertFalse(canvas.tracesReturn(from:a.id,to:target.id))
        branch.setAccessibilityFocused(false); XCTAssertFalse(canvas.tracesReturn(from:b.id,to:target.id))
        let label=CGPoint(x:group.labelRect.midX,y:group.labelRect.midY)
        try mouse(canvas,.leftMouseDown,label); try mouse(canvas,.leftMouseUp,label)
        XCTAssertEqual(canvas.selectedWork,target.id)
        XCTAssertTrue(canvas.tracesReturn(from:a.id,to:target.id)); XCTAssertTrue(canvas.tracesReturn(from:b.id,to:target.id))
        XCTAssertFalse(canvas.returnMotionActive)
    }
    func testIdleHoverSelectionOcclusionAndReducedMotion() throws {
        _=NSApplication.shared
        var reduced=false
        var graph=Graph(),source=Graph.Work(name:"Return")
        let unrelated=Graph.Work(name:"Other",position:.init(x:500,y:50))
        source.reworkTarget=source.id; graph.works=[source,unrelated]
        let canvas=CollaborationCanvas(editor:try CollaborationEditor(graph),reduceMotion:{ reduced })
        let host=MotionWindow(contentRect:.init(x:0,y:0,width:800,height:500),styleMask:.borderless,backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false; host.contentView=canvas; defer { host.close() }
        func idle() { XCTAssertFalse(canvas.returnMotionActive); XCTAssertEqual(canvas.dashPhase,0) }
        canvas.updateReturnMotion(); idle(); canvas.select(unrelated.id); idle()
        try mouse(canvas,.mouseMoved,.init(x:80,y:15)); XCTAssertTrue(canvas.returnMotionActive)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.12))
        XCTAssertLessThan(canvas.dashPhase,0)
        try mouse(canvas,.mouseMoved,.init(x:400,y:350)); idle()
        canvas.select(source.id); XCTAssertTrue(canvas.returnMotionActive)
        host.covered=true; NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification,object:host); idle()
        host.covered=false; canvas.updateReturnMotion(); XCTAssertTrue(canvas.returnMotionActive)
        reduced=true
        NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil); idle()
        reduced=false; canvas.updateReturnMotion(); canvas.select(nil); idle()
        canvas.select(source.id); canvas.isHidden=true; idle()
        canvas.isHidden=false; canvas.updateReturnMotion(); XCTAssertTrue(canvas.returnMotionActive)
        host.contentView=nil; idle()
        let production=CollaborationCanvas(editor:canvas.editor)
        host.contentView=production; production.select(source.id)
        XCTAssertEqual(production.returnMotionActive,!ViewEntrance.reduceMotion)
        production.select(nil); XCTAssertFalse(production.returnMotionActive)
    }
}
