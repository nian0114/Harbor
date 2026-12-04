import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ModalCloseHoverTests:AppControllerTestCase {
    private final class Target:NSObject { var calls=0;@objc func close() { calls+=1 } }
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    private func event(_ button:NSButton)->NSEvent {
        NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:1,
            windowNumber:button.window?.windowNumber ?? 0,context:nil,eventNumber:4,clickCount:0,pressure:0)!
    }
    private func pixels(_ image:NSImage?) throws -> Data {
        let image=try XCTUnwrap(image),view=NSImageView(image:image);view.frame=NSRect(origin:.zero,size:image.size)
        let bitmap=try XCTUnwrap(UICaptureBitmap(width:13,height:13));bitmap.paint(view,in:view.bounds)
        return try XCTUnwrap(bitmap.png)
    }
    private func alpha(_ button:NSButton)->CGFloat { button.layer?.backgroundColor?.alpha ?? 0 }
    private func fixture(reduce:Bool=true,_ body:(NSWindow,ModalCloseButton,Target)throws->Void) throws {
        let old=Theme.appThemeID,mode=Theme.mode,reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=reduce
        Theme.appThemeID="harbor-light";Theme.mode = .light;Theme.reapply()
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:200,height:100),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.alphaValue=0;window.orderBack(nil)
        let target=Target(),button=ModalCloseButton(target:target,action:#selector(Target.close))
        button.frame.origin=NSPoint(x:20,y:20);window.contentView!.addSubview(button)
        defer { window.close();Theme.appThemeID=old;Theme.mode=mode;Theme.reapply();ViewEntrance.devReduceMotion=reduced }
        try body(window,button,target)
    }
    func testAllSkinsPaintTheActualHoverForegroundAndRetainTheNativeAction() throws {
        try fixture { _,button,target in
            let action=button.action,frame=button.frame
            for (index,skin) in AppTheme.all.enumerated() {
                Theme.appThemeID=skin.id;Theme.mode=skin.isDark ? .dark:.light;Theme.reapply()
                if index>0 {
                    XCTAssertEqual(button.layer?.backgroundColor,Theme.btn.color.cgColor)
                    XCTAssertEqual(try pixels(button.image),try pixels(hbIcon("x",size:13,tint:Theme.c("text").color)))
                }
                button.mouseExited(with:event(button))
                XCTAssertEqual(try pixels(button.image),try pixels(hbIcon("x",size:13,tint:Theme.c("text3").color)))
                button.mouseEntered(with:event(button))
                XCTAssertEqual(button.layer?.backgroundColor,Theme.btn.color.cgColor)
                XCTAssertEqual(try pixels(button.image),try pixels(hbIcon("x",size:13,tint:Theme.c("text").color)),skin.id)
                XCTAssertEqual(button.layer?.cornerRadius,6);XCTAssertEqual(button.frame,frame)
                XCTAssertTrue(button.target === target);XCTAssertEqual(button.action,action)
                XCTAssertEqual(button.keyEquivalent,"\u{1b}");XCTAssertEqual(button.keyEquivalentModifierMask,[])
                button.performClick(nil)
            }
            XCTAssertEqual(target.calls,6)
        }
    }
    func testDisabledHiddenAndDetachedButtonsCannotRetainOrReviveHover() throws {
        try fixture { window,button,target in
            for state in ["disabled","hidden","detached"] {
                button.mouseEntered(with:event(button))
                switch state {
                case "disabled":button.isEnabled=false;button.mouseEntered(with:event(button));button.performClick(nil);XCTAssertEqual(target.calls,0);button.isEnabled=true
                case "hidden":button.isHidden=true;button.isHidden=false
                default:button.removeFromSuperview();window.contentView!.addSubview(button)
                }
                XCTAssertEqual(alpha(button),0,accuracy:0.001,state)
                XCTAssertEqual(try pixels(button.image),try pixels(hbIcon("x",size:13,tint:Theme.c("text3").color)),state)
            }
        }
    }
    func testHoverInterpolatesFor160msAndReversesWithoutMovingTheTarget() throws {
        try fixture(reduce:false) { _,button,_ in
            let frame=button.frame,rest=try pixels(button.image)
            button.mouseEntered(with:event(button));XCTAssertLessThan(alpha(button),0.2)
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.045))
            XCTAssertGreaterThan(alpha(button),0);XCTAssertLessThan(alpha(button),1)
            XCTAssertNotEqual(try pixels(button.image),rest)
            // Image capture may outlast a presentation tick. Retarget from
            // the continuous color used by drawing rather than a stale layer frame.
            let last=button.displayedColors[0].alphaComponent;button.mouseExited(with:event(button))
            XCTAssertEqual(alpha(button),last,accuracy:0.08)
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.19))
            XCTAssertEqual(alpha(button),0,accuracy:0.001);XCTAssertEqual(button.frame,frame)
            ViewEntrance.devReduceMotion=true;button.mouseEntered(with:event(button))
            XCTAssertEqual(alpha(button),1,accuracy:0.001)
            XCTAssertEqual(try pixels(button.image),try pixels(hbIcon("x",size:13,tint:Theme.c("text").color)))
        }
    }
    func testPublicHostEditorKeepsItsDraftFocusAndCancelRouteWhileChangingSkin() throws {
        let old=Theme.appThemeID,mode=Theme.mode,reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply();ViewEntrance.devReduceMotion=reduced }
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900));window.alphaValue=0;window.orderBack(nil)
        defer { if let sheet=window.attachedSheet { window.endSheet(sheet) };window.close() }
        window.showSectionByName("hosts");window.contentView!.layoutSubtreeIfNeeded()
        let create=try XCTUnwrap(all(window.contentView!).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier()=="hosts-new" });create.performClick(nil)
        let sheet=try XCTUnwrap(window.attachedSheet),form=try XCTUnwrap(sheet.contentView),button=try XCTUnwrap(all(form).compactMap { $0 as? ModalCloseButton }.first)
        for _ in 0..<4 { form.layoutSubtreeIfNeeded() }
        let field=try XCTUnwrap(all(form).compactMap { $0 as? NSTextField }.first { $0.isEditable });field.stringValue="hover-draft.example.invalid";XCTAssertTrue(sheet.makeFirstResponder(field))
        let target=button.target,action=button.action,frame=button.frame
        for skin in ["harbor-light","midnight-slate"] {
            Theme.appThemeID=skin;Theme.mode=AppTheme.for(skin).isDark ? .dark:.light;Theme.reapply()
            form.layoutSubtreeIfNeeded();button.mouseEntered(with:event(button))
            XCTAssertEqual(try pixels(button.image),try pixels(hbIcon("x",size:13,tint:Theme.c("text").color)))
            XCTAssertEqual(button.frame,frame);XCTAssertTrue(button.target === target);XCTAssertEqual(button.action,action)
            XCTAssertEqual(field.stringValue,"hover-draft.example.invalid");XCTAssertTrue((sheet.firstResponder as? NSTextView)?.delegate === field)
        }
        button.performClick(nil);XCTAssertNil(window.attachedSheet)
    }
}
