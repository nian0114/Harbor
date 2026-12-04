import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class ModalCloseGeometryTests:AppControllerTestCase {
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    func testAllPublicConsumersKeepMeasuredTargetsHeaderCentersAndCancelRoutes() throws {
        let old=Theme.appThemeID,mode=Theme.mode,reduce=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply();ViewEntrance.devReduceMotion=reduce }
        let record=try XCTUnwrap(hb_obj_new("host"));defer { hb_obj_free(record) }
        hb_obj_set_str(record,"name","Close target fixture");hb_obj_set_str(record,"proto","local");hb_obj_set_str(record,"os","local")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,record),HB_OK)
        let hostID=String(cString:hb_obj_id(record));defer { _ = hb_vault_delete(Vault.shared.vault,hostID) }
        for kind in ["host","key","drawer"] {
            let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900));window.alphaValue=0;window.orderBack(nil)
            defer { if let sheet=window.attachedSheet { window.endSheet(sheet) };window.close() }
            let root=try XCTUnwrap(window.contentView)
            window.showSectionByName(kind=="key" ? "keychain":"hosts");for _ in 0..<4 { root.layoutSubtreeIfNeeded() }
            if kind=="drawer" {
                let page=try XCTUnwrap(all(root).compactMap { $0 as? HostsPage }.first)
                XCTAssertTrue(page.devSelect(id:hostID))
            } else {
                try XCTUnwrap(all(root).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier()==(kind=="key" ? "kc-gen":"hosts-new") }).performClick(nil)
            }
            let container=try XCTUnwrap(kind=="drawer" ? all(root).compactMap { $0 as? HostDrawer }.first : window.attachedSheet?.contentView)
            for _ in 0..<4 { container.layoutSubtreeIfNeeded() }
            let close=try XCTUnwrap(all(container).compactMap { $0 as? ModalCloseButton }.first),target=close.target,action=close.action
            let field=all(container).compactMap { $0 as? NSTextField }.first { $0.isEditable }
            field?.stringValue="target-size-draft"
            if let field { XCTAssertTrue(field.window!.makeFirstResponder(field)) }
            for skin in ["harbor-light","midnight-slate"] {
                Theme.appThemeID=skin;Theme.mode=AppTheme.for(skin).isDark ? .dark:.light;Theme.reapply()
                for width:CGFloat in [1400,640,1400] {
                    window.setContentSize(NSSize(width:width,height:900))
                    for _ in 0..<4 { root.layoutSubtreeIfNeeded();container.layoutSubtreeIfNeeded() }
                    XCTAssertEqual(close.bounds.size,NSSize(width:29,height:26),kind)
                    XCTAssertEqual(close.layer?.cornerRadius,6)
                    XCTAssertEqual(close.image?.size,NSSize(width:13,height:13))
                    let imageRect=try XCTUnwrap(close.cell as? NSButtonCell).imageRect(forBounds:close.bounds)
                    XCTAssertEqual(imageRect.minX,8,accuracy:0.01)
                    XCTAssertEqual(close.isFlipped ? imageRect.minY:close.bounds.maxY-imageRect.maxY,7,accuracy:0.01)
                    XCTAssertEqual(imageRect.size,NSSize(width:13,height:13))
                    XCTAssertTrue(close.target === target);XCTAssertEqual(close.action,action)
                    XCTAssertEqual(close.keyEquivalent,"\u{1b}")
                    if kind=="host" {
                        let head=try XCTUnwrap(close.superview),title=try XCTUnwrap(all(head).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier()=="modal-title" })
                        XCTAssertEqual(head.bounds.height,50,accuracy:0.01)
                        XCTAssertEqual(head.bounds.maxY-close.frame.maxY,18,accuracy:0.01)
                        XCTAssertEqual(close.frame.midY,title.frame.midY,accuracy:0.01)
                    } else if kind=="drawer" {
                        let title=try XCTUnwrap(all(container).first { $0.accessibilityIdentifier()=="drawer-title" })
                        XCTAssertEqual(close.frame.midY,title.frame.midY,accuracy:0.01)
                    } else if let modal=container as? HModal {
                        XCTAssertEqual(modal.headRow.bounds.height,26,accuracy:0.01)
                        XCTAssertEqual(modal.bounds.maxY-modal.headRow.frame.maxY,19,accuracy:0.01)
                    }
                    if let field {
                        XCTAssertEqual(field.stringValue,"target-size-draft")
                        XCTAssertTrue((field.window!.firstResponder as? NSTextView)?.delegate === field)
                    }
                }
            }
            close.performClick(nil)
            if kind=="drawer" { XCTAssertTrue(all(root).compactMap { $0 as? HostDrawer }.isEmpty) }
            else { XCTAssertNil(window.attachedSheet) }
        }
    }
}
