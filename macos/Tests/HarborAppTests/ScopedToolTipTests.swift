import AppKit
import XCTest
@testable import Harbor

final class ScopedToolTipTests:XCTestCase {
    private final class PointerWindow:NSWindow {
        var pointer:NSPoint = .zero,shown = true,mini = false
        override var isVisible:Bool { shown }
        override var isMiniaturized:Bool { mini }
        override var mouseLocationOutsideOfEventStream:NSPoint { pointer }
    }
    private final class GatedButton:FocusVisibleButton {
        var allowsInteraction = true
        override func hitTest(_ point:NSPoint) -> NSView? { allowsInteraction ? super.hitTest(point) : nil }
    }
    private func fixture(_ body:(PointerWindow,NSView)throws->Void) rethrows {
        let window = PointerWindow(contentRect:NSRect(x:0,y:0,width:600,height:400),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        let root = NSView(frame:NSRect(x:0,y:0,width:600,height:400));window.contentView = root
        defer { window.close() }
        try body(window,root)
    }
    private func point(_ view:NSView) -> NSPoint { view.convert(NSPoint(x:10,y:10),to:nil) }
    private func hint(_ owner:ScopedToolTip,_ host:NSView,_ window:PointerWindow,at point:NSPoint,tag:NSView.ToolTipTag? = nil) throws -> String {
        window.pointer = point
        return owner.view(host,stringForToolTip:try XCTUnwrap(tag ?? owner.tag),point:host.convert(point,from:nil),userData:nil)
    }
    func testSharedViewControlAndButtonBasesRetainValuesAndOnlyAnswerTheirOwnTargets() throws {
        try fixture { window,root in
            let view = ScopedToolTipView(),control = VSwitch(),button = FocusVisibleButton()
            let hosts:[(NSView,ScopedToolTip)] = [(view,view.scopedToolTip),(control,control.scopedToolTip),(button,button.scopedToolTip)]
            for (index,pair) in hosts.enumerated() {
                let (host,owner) = pair
                host.frame = NSRect(x:CGFloat(index)*160,y:40,width:140,height:60);root.addSubview(host)
                host.toolTip = "Target \(index)";host.updateTrackingAreas()
                XCTAssertEqual(try hint(owner,host,window,at:point(host)),host.toolTip)
                XCTAssertEqual(host.accessibilityHelp(),host.toolTip)
                let tag = owner.tag
                for _ in 0..<10 { host.updateTrackingAreas();host.layoutSubtreeIfNeeded() }
                XCTAssertEqual(owner.tag,tag)
                XCTAssertEqual(try hint(owner,host,window,at:NSPoint(x:590,y:390)),"")
                XCTAssertEqual(owner.view(root,stringForToolTip:try XCTUnwrap(tag),point:NSPoint(x:10,y:10),userData:nil),"")
            }
        }
    }
    func testAncestorHintYieldsToButtonsSelectableFieldsAndSpecificChildHints() throws {
        try fixture { window,root in
            let card = ScopedToolTipView(frame:NSRect(x:20,y:20,width:400,height:200));root.addSubview(card)
            card.toolTip = "Card action"
            let label = NSTextField(labelWithString:"Label"),button = FocusVisibleButton(),field = NSTextField(string:"Editable")
            let icon = NSImageView()
            for (index,child) in [label,button,field,icon].enumerated() {
                child.frame = NSRect(x:CGFloat(index)*90+10,y:50,width:70,height:30);card.addSubview(child)
            }
            button.toolTip = "Button action";card.updateTrackingAreas();button.updateTrackingAreas()
            XCTAssertEqual(try hint(card.scopedToolTip,card,window,at:point(label)),"Card action")
            XCTAssertEqual(try hint(card.scopedToolTip,card,window,at:point(icon)),"Card action")
            XCTAssertEqual(try hint(card.scopedToolTip,card,window,at:point(button)),"")
            XCTAssertEqual(try hint(button.scopedToolTip,button,window,at:point(button)),"Button action")
            XCTAssertEqual(try hint(card.scopedToolTip,card,window,at:point(field)),"")
            label.toolTip = "Full label"
            XCTAssertEqual(try hint(card.scopedToolTip,card,window,at:point(label)),"")
            label.toolTip = nil;label.isSelectable = true
            XCTAssertEqual(try hint(card.scopedToolTip,card,window,at:point(label)),"")
        }
    }
    func testDelayedCallbacksRejectPointerMovesOverlaysAndControlsDuringFadeOut() throws {
        try fixture { window,root in
            let button = GatedButton(frame:NSRect(x:20,y:20,width:100,height:40));root.addSubview(button)
            button.toolTip = "Action";button.updateTrackingAreas()
            let tag = try XCTUnwrap(button.scopedToolTip.tag),callback = NSPoint(x:10,y:10)
            window.pointer = NSPoint(x:400,y:300)
            XCTAssertEqual(button.scopedToolTip.view(button,stringForToolTip:tag,point:callback,userData:nil),"")
            button.allowsInteraction = false
            XCTAssertEqual(try hint(button.scopedToolTip,button,window,at:point(button)),"")
            button.allowsInteraction = true;button.alphaValue = 0
            XCTAssertEqual(try hint(button.scopedToolTip,button,window,at:point(button)),"")
            button.alphaValue = 1
            let overlay = NSView(frame:button.frame);root.addSubview(overlay)
            XCTAssertEqual(try hint(button.scopedToolTip,button,window,at:point(button)),"")
            overlay.removeFromSuperview()
            XCTAssertEqual(try hint(button.scopedToolTip,button,window,at:point(button)),"Action")
        }
    }
    func testContentReuseNilProvidersAndMovedGeometryRejectStaleRegistrations() throws {
        try fixture { window,root in
            let cell = SftpFileCell(icon:true);cell.frame = NSRect(x:20,y:20,width:200,height:32);root.addSubview(cell)
            cell.l.stringValue = "first";cell.toolTip = "/first";cell.layoutSubtreeIfNeeded();cell.updateTrackingAreas()
            let first = try XCTUnwrap(cell.scopedToolTip.tag)
            cell.l.stringValue = "second";cell.toolTip = "/second"
            XCTAssertEqual(try hint(cell.scopedToolTip,cell,window,at:point(cell),tag:first),"")
            XCTAssertEqual(try hint(cell.scopedToolTip,cell,window,at:point(cell)),"/second")
            let tag = try XCTUnwrap(cell.scopedToolTip.tag)
            cell.setFrameOrigin(NSPoint(x:40,y:20))
            XCTAssertEqual(try hint(cell.scopedToolTip,cell,window,at:point(cell),tag:tag),"")
            cell.updateTrackingAreas()
            cell.scopedToolTip.textAt = { _ in nil }
            XCTAssertEqual(try hint(cell.scopedToolTip,cell,window,at:point(cell)),"","A dynamic provider's nil must never fall back to cached text")
            cell.toolTip = nil;XCTAssertNil(cell.scopedToolTip.tag)
        }
    }
    func testScrollClippingHiddenAncestorsAndDetachmentRetireRegions() throws {
        try fixture { window,root in
            let scroll = NSScrollView(frame:NSRect(x:20,y:20,width:220,height:120));root.addSubview(scroll)
            let document = NSView(frame:NSRect(x:0,y:0,width:500,height:300));scroll.documentView = document
            let cell = ScopedToolTipView(frame:NSRect(x:0,y:0,width:400,height:80));document.addSubview(cell)
            cell.toolTip = "Clipped";cell.updateTrackingAreas()
            let tag = try XCTUnwrap(cell.scopedToolTip.tag)
            XCTAssertEqual(try hint(cell.scopedToolTip,cell,window,at:cell.convert(NSPoint(x:350,y:10),to:nil)),"")
            scroll.contentView.scroll(to:NSPoint(x:150,y:0));cell.updateTrackingAreas()
            XCTAssertEqual(try hint(cell.scopedToolTip,cell,window,at:cell.convert(NSPoint(x:170,y:10),to:nil),tag:tag),"")
            root.isHidden = true;XCTAssertNil(cell.scopedToolTip.tag)
            root.isHidden = false;cell.updateTrackingAreas();XCTAssertNotNil(cell.scopedToolTip.tag)
            cell.removeFromSuperview();XCTAssertNil(cell.scopedToolTip.tag)
        }
    }
    func testWindowLifecycleCancelsAndRestoresRegistrationsWithoutWindowUpdatePolling() throws {
        try fixture { window,root in
            let view = ScopedToolTipView(frame:NSRect(x:20,y:20,width:100,height:40));root.addSubview(view)
            view.toolTip = "Window hint";view.updateTrackingAreas()
            for event in [NSWindow.didResignKeyNotification,NSWindow.didMiniaturizeNotification,NSWindow.willBeginSheetNotification] {
                let old = try XCTUnwrap(view.scopedToolTip.tag)
                NotificationCenter.default.post(name:event,object:window)
                XCTAssertNil(view.scopedToolTip.tag)
                view.updateTrackingAreas();view.layoutSubtreeIfNeeded()
                XCTAssertNil(view.scopedToolTip.tag,"Layout cannot revive a tooltip while its window is suspended")
                XCTAssertEqual(try hint(view.scopedToolTip,view,window,at:point(view),tag:old),"")
                NotificationCenter.default.post(name:NSWindow.didBecomeKeyNotification,object:window)
                XCTAssertNotNil(view.scopedToolTip.tag)
            }
            window.shown = false
            XCTAssertEqual(try hint(view.scopedToolTip,view,window,at:point(view)),"")
            window.shown = true;window.mini = true
            XCTAssertEqual(try hint(view.scopedToolTip,view,window,at:point(view)),"")
        }
    }
    func testActualSnippetAndKnownHostCardsNeverOverrideEmbeddedActions() throws {
        try fixture { window,root in
            let snippet = SnippetCard(title:"Snippet",body:"pwd",scope:"global")
            snippet.frame = NSRect(x:0,y:0,width:400,height:160);root.addSubview(snippet);snippet.layoutSubtreeIfNeeded()
            snippet.updateTrackingAreas();snippet.editBtn.updateTrackingAreas()
            XCTAssertEqual(try hint(snippet.scopedToolTip,snippet,window,at:point(snippet.editBtn)),"")
            XCTAssertEqual(try hint(snippet.editBtn.scopedToolTip,snippet.editBtn,window,at:point(snippet.editBtn)),snippet.editBtn.toolTip)
            let known = KnownHostCard(id:"fixture",host:"example.test",onDelete:{})
            known.frame = NSRect(x:0,y:200,width:400,height:80);root.addSubview(known);known.layoutSubtreeIfNeeded()
            known.updateTrackingAreas();known.deleteButton.alphaValue = 1;known.deleteButton.updateTrackingAreas()
            XCTAssertEqual(try hint(known.scopedToolTip,known,window,at:point(known.deleteButton)),"")
            XCTAssertEqual(try hint(known.deleteButton.scopedToolTip,known.deleteButton,window,at:point(known.deleteButton)),known.deleteButton.toolTip)
        }
    }
    func testTabTitleYieldsToItsActualRenameEditorAndRemoteCanvasYieldsToAnOverlay() throws {
        try fixture { window,root in
            let strip = TabStrip(),tab = TermTab(title:"Tab title",view:NSView()),cell = TabCell(tab:tab,strip:strip)
            _ = cell.configure(tab:tab,selected:true,collapsed:false,terminal:true,dot:nil,actions:[])
            cell.frame = NSRect(x:20,y:20,width:250,height:40);root.addSubview(cell);cell.updateTrackingAreas()
            XCTAssertEqual(try hint(cell.scopedToolTip,cell,window,at:point(cell)),"Tab title")
            cell.beginRename()
            let editor = try XCTUnwrap(cell.renameField)
            XCTAssertEqual(try hint(cell.scopedToolTip,cell,window,at:point(editor)),"")
            cell.finishRename(commit:false)
            let canvas = RdCanvasView(frame:NSRect(x:20,y:100,width:300,height:200),composited:false,metal:false)
            root.addSubview(canvas);canvas.updateTrackingAreas()
            XCTAssertEqual(try hint(canvas.scopedToolTip,canvas,window,at:point(canvas)),canvas.toolTip)
            root.addSubview(NSView(frame:canvas.frame))
            XCTAssertEqual(try hint(canvas.scopedToolTip,canvas,window,at:point(canvas)),"")
        }
    }
}
