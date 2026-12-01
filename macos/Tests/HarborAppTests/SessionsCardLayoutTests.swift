import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SessionsCardLayoutTests: XCTestCase {
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func entry(shared:Bool = false) -> SessionListItem {
        SessionListItem(id:UUID(),title:L("很长的共享会话名称 · production database terminal"),
            detail:L("4 分屏 · 广播 开 · 任务运行中"),icon:"ubuntu",state:.busy,shared:shared)
    }
    func testCompactSharedCardKeepsCloseIndependentAndKeyboardActivationSingle() throws {
        let card=SessionCard(entry:entry(shared:true))
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:300,height:66),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=card;defer { window.close() }
        card.layoutSubtreeIfNeeded()
        let close=try XCTUnwrap(descendants(card).first { $0.accessibilityIdentifier().hasPrefix("session-close-") } as? VIconBtn)
        XCTAssertEqual(close.frame.size,NSSize(width:26,height:26))
        XCTAssertEqual(close.frame.midY,card.bounds.midY,accuracy:0.01)
        XCTAssertEqual(close.frame.maxX,card.bounds.width-10,accuracy:0.01)
        var activated=0,closed=0;card.onActivate={ activated += 1 };card.onClose={ closed += 1 }
        close.performClick(nil);XCTAssertEqual(closed,1);XCTAssertEqual(activated,0)
        for (key,chars):(UInt16,String) in [(36,"\r"),(76,"\r"),(49," ")] {
            let event=try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
                windowNumber:window.windowNumber,context:nil,characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:key))
            card.keyDown(with:event)
        }
        XCTAssertEqual(activated,3);XCTAssertEqual(closed,1)
    }
    func testHostCardFeedbackPreservesHitRectsAndHonorsReducedMotion() throws {
        let reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=false
        defer { ViewEntrance.devReduceMotion=reduced;TactileFeedback.finishAll() }
        let card=SessionCard(entry:entry())
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:360,height:66),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=card;window.orderFrontRegardless();defer { window.close() }
        card.layoutSubtreeIfNeeded();let frame=card.frame
        var actions=0;card.onActivate={ actions += 1 }
        let feedback=try XCTUnwrap(TactileFeedback.forView(card))
        feedback.update(hovered:true,pressed:false)
        XCTAssertEqual(card.layer?.transform.m42 ?? 0,-1.5,accuracy:0.01)
        feedback.update(hovered:true,pressed:true)
        XCTAssertEqual(card.layer?.transform.m11 ?? 0,0.986,accuracy:0.01)
        XCTAssertEqual(card.frame,frame);XCTAssertEqual(actions,0)
        feedback.update(hovered:false,pressed:false)
        ViewEntrance.devReduceMotion=true
        XCTAssertTrue(CATransform3DIsIdentity(card.layer?.transform ?? CATransform3DIdentity))
        XCTAssertEqual(card.frame,frame)
    }
    func testSessionsUseTheHostGridMinimumAndRenderLongSharedRowsAtBothWidths() throws {
        let entries=(0..<5).map { SessionListItem(id:UUID(),title:"fixture \($0)",detail:"Connecting",icon:"local",state:.connecting,shared:false) }
        let page=SessionsPage(frame:.zero,owner:nil,entries:{ entries })
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:500),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=page;defer { window.close() }
        for width:CGFloat in [1000,640] {
            window.setContentSize(NSSize(width:width,height:500));page.layoutSubtreeIfNeeded()
            let cards=descendants(page).compactMap { $0 as? SessionCard }
            XCTAssertEqual(cards.count,5)
            XCTAssertEqual(Set(cards.prefix(width==1000 ? 3 : 1).map { $0.frame.minY }).count,1)
            XCTAssertTrue(cards.allSatisfy { $0.frame.height==66 && $0.frame.minX>=18 && $0.frame.maxX<=width-18+0.5 })
        }
        guard let folder=ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] else { return }
        try FileManager.default.createDirectory(atPath:folder,withIntermediateDirectories:true)
        let surface=NSView(frame:NSRect(x:0,y:0,width:1400,height:900))
        let renderWindow=NSWindow(contentRect:surface.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        renderWindow.isReleasedWhenClosed=false;renderWindow.contentView=surface;defer { renderWindow.close() }
        surface.wantsLayer=true;surface.layer?.backgroundColor=Theme.content.color.cgColor
        for (i,width) in [CGFloat(300),CGFloat(640)].enumerated() {
            let card=SessionCard(entry:entry(shared:true));card.frame=NSRect(x:24,y:700-CGFloat(i)*90,width:width,height:66);surface.addSubview(card)
        }
        surface.layoutSubtreeIfNeeded()
        let bitmap=try XCTUnwrap(UICaptureBitmap(width:1400,height:900));bitmap.paint(surface,in:surface.bounds)
        try XCTUnwrap(bitmap.png).write(to:URL(fileURLWithPath:folder).appendingPathComponent("sessions-long-shared-rows.png"))
    }
}
