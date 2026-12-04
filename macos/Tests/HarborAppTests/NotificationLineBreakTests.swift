import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class NotificationLineBreakTests: AppControllerTestCase {
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    private func lines(_ label:NotificationTextLabel)->[String] {
        let layout=label.textLayout(width:label.bounds.width)
        return layout.lines.map { (layout.text as NSString).substring(with:NSRange(location:$0.range.location,length:$0.range.length)).trimmingCharacters(in:.whitespacesAndNewlines) }
    }
    private func fixture(title:String,body:String,_ check:(NotifyPanel,NotificationTextLabel,NotificationTextLabel)throws->Void) throws {
        let center=NotifyCenter(system:NoopSystemNotifier())
        center.post(kind:"info",title:title,body:body,targetID:nil)
        let panel=NotifyPanel(center:center)
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;defer { window.close() }
        window.contentView!.addSubview(panel)
        panel.frame.size=panel.fittedSize(width:380,maximumHeight:480)
        panel.layoutSubtreeIfNeeded()
        let labels=all(panel).compactMap { $0 as? NotificationTextLabel }
        try check(panel,try XCTUnwrap(labels.first { $0.accessibilityIdentifier()=="notif-row-title" }),try XCTUnwrap(labels.first { $0.accessibilityIdentifier()=="notif-row-body" }))
    }
    func testNumericFilenameInCJKTitleUsesTheRemainingSpaceBeforeAHyphen() throws {
        try fixture(title:"\u{4f20}\u{8f93}\u{5b8c}\u{6210} \u{b7} A90B66F0-4758-49F7-A858-0D4F735863F6.json",body:"Message body") { _,title,body in
            XCTAssertEqual(lines(title),["\u{4f20}\u{8f93}\u{5b8c}\u{6210} \u{b7} A90B66F0-4758-49F7-A858-","0D4F735863F6.json"])
            XCTAssertEqual(title.stringValue,"\u{4f20}\u{8f93}\u{5b8c}\u{6210} \u{b7} A90B66F0-4758-49F7-A858-0D4F735863F6.json")
            XCTAssertEqual(title.frame.width,302)
        }
    }
    func testNumericFilenameInBodyUsesVisibleHyphensWithoutChangingTheOriginalText() throws {
        try fixture(title:"Import warning",body:"\u{672a}\u{8bc6}\u{522b}\u{5230}\u{6709}\u{6548}\u{6761}\u{76ee}\u{ff1a}A90B66F0-4758-49F7-A858-0D4F735863F6.json\n\u{6709} 1 \u{6761}\u{5bfc}\u{5165}\u{8b66}\u{544a}") { _,title,body in
            XCTAssertEqual(lines(body),["\u{672a}\u{8bc6}\u{522b}\u{5230}\u{6709}\u{6548}\u{6761}\u{76ee}\u{ff1a}A90B66F0-4758-49F7-A858-","0D4F735863F6.json \u{6709} 1 \u{6761}\u{5bfc}\u{5165}\u{8b66}\u{544a}"])
            XCTAssertEqual(body.stringValue,"\u{672a}\u{8bc6}\u{522b}\u{5230}\u{6709}\u{6548}\u{6761}\u{76ee}\u{ff1a}A90B66F0-4758-49F7-A858-0D4F735863F6.json\n\u{6709} 1 \u{6761}\u{5bfc}\u{5165}\u{8b66}\u{544a}")
            XCTAssertEqual(body.frame.width,302)
        }
    }
    func testExistingLatinTitleBreaksRemainStableAfterNarrowingAndRestoringThePanel() throws {
        try fixture(title:"Transfer complete \u{b7} A90B66F0-4758-49F7-A858-0D4F735863F6.json",body:"Message body") { panel,title,_ in
            let expected=["Transfer complete \u{b7} A90B66F0-4758-49F7-","A858-0D4F735863F6.json"]
            XCTAssertEqual(lines(title),expected)
            panel.frame.size=panel.fittedSize(width:260,maximumHeight:480)
            panel.needsLayout=true;panel.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(lines(title).count,expected.count)
            panel.frame.size=panel.fittedSize(width:380,maximumHeight:480)
            panel.needsLayout=true;panel.layoutSubtreeIfNeeded()
            XCTAssertEqual(lines(title),expected)
        }
    }
}
