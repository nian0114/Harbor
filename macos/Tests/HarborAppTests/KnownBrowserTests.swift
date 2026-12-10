import AppKit
import CHarbor
import HarborKit
import SQLite3
import XCTest
@testable import Harbor

final class KnownBrowserTests: XCTestCase {
    private var ids: [String] = []
    private var key = ""
    override func setUpWithError() throws {
        let blob = Data([0,0,0,11])+Data("ssh-ed25519".utf8)+Data([0,0,0,32])+Data(repeating: 7, count: 32)
        key = blob.base64EncodedString()
        for (i, host) in ["10.10.21.82", "10.10.21.84", "10.88.2.11", "10.87.102.179"].enumerated() {
            let o = try XCTUnwrap(Vault.shared.newObj("known")); defer { hb_obj_free(o) }
            hb_obj_set_str(o, "host", host); hb_obj_set_str(o, "keytype", "ssh-ed25519")
            hb_obj_set_str(o, "fingerprint", "SHA256:fixture-\(i)"); hb_obj_set_str(o, "key", key)
            hb_obj_set_int(o, "added", Int64(1790000000000+i*86400000)); hb_obj_set_int(o, "port", 22)
            XCTAssertEqual(hb_vault_put(Vault.shared.vault,o),HB_OK); ids.append(hb_obj_id(o).str)
        }
    }
    override func tearDown() { ids.forEach { Vault.shared.delete($0) }; ids=[] }
    private func views(_ v: NSView) -> [NSView] { [v]+v.subviews.flatMap(views) }
    private func open(width: CGFloat = 1200) -> (NSWindow, KnownPage) {
        let w = NSWindow(contentRect: NSRect(x: 0,y: 0,width: width,height: 800),styleMask: [.borderless,.resizable],backing: .buffered,defer: false)
        w.isReleasedWhenClosed=false
        let p=KnownPage(frame:w.contentView!.bounds); w.contentView=p
        settle(p); return (w,p)
    }
    private func settle(_ v: NSView) { for _ in 0..<5 { v.needsLayout=true;v.layoutSubtreeIfNeeded() } }
    private func button(_ id: String, in view: NSView) throws -> NSButton { try XCTUnwrap(views(view).first { $0.accessibilityIdentifier()==id } as? NSButton) }
    private func state(_ p: KnownPage) throws -> [[String:Any]] { try XCTUnwrap(try JSONSerialization.jsonObject(with:Data(p.devState.utf8)) as? [[String:Any]]) }
    private func cards(_ p: KnownPage) -> [KnownHostCard] { views(p).compactMap { $0 as? KnownHostCard } }
    private func close(_ w: NSWindow) {
        if let m=w.attachedSheet?.contentView as? HModal { m.dismiss(false) }
        w.close()
    }
    func testDetailPrioritizesFingerprintAndKeepsDeleteAtTheLeadingFooterEdge() throws {
        _ = NSApplication.shared
        let (window, page) = open(); defer { close(window) }
        XCTAssertTrue(try XCTUnwrap(cards(page).first).accessibilityPerformPress())
        let sheet = try XCTUnwrap(NSApp.windows.first { $0.sheetParent === window })
        let modal = try XCTUnwrap(sheet.contentView as? HModal); defer { modal.dismiss(false) }
        for _ in 0..<6 { modal.layoutSubtreeIfNeeded() }
        let fingerprint = try XCTUnwrap(views(modal).first { $0.accessibilityIdentifier() == "known-detail-fingerprint" })
        let rows = try XCTUnwrap(fingerprint.superview?.superview as? NSStackView)
        let captions = rows.arrangedSubviews.compactMap { row in row.subviews.compactMap { $0 as? NSTextField }.first?.stringValue }
        XCTAssertEqual(Array(captions.prefix(4)), [L("主机"), L("指纹 (SHA256)"), L("密钥类型"), L("状态")])
        let hint = try XCTUnwrap(modal.body.arrangedSubviews.last)
        XCTAssertEqual(hint.frame.minY-rows.frame.maxY, 13, accuracy: 0.5)
        let delete = try button("known-detail-delete", in: modal), copy = try button("known-detail-copy", in: modal)
        XCTAssertTrue(modal.foot.arrangedSubviews.first === delete)
        XCTAssertLessThan(delete.frame.maxX, copy.frame.minX)
        XCTAssertEqual(sheet.frame.width, 540, accuracy: 0.01)
    }
    func testDefaultCardsReflowWithoutResizingTheirParentWindow() throws {
        let (w,p)=open();defer { close(w) }
        let c=cards(p);XCTAssertEqual(c.count,4)
        XCTAssertEqual(Set(c.map { $0.frame.minY }).count,2)
        XCTAssertEqual(c[0].frame.height,66);XCTAssertEqual(c[0].tile.frame.size,NSSize(width:42,height:42))
        XCTAssertTrue(views(p).first { $0.accessibilityIdentifier()=="known-table" }!.isHiddenOrHasHiddenAncestor)
        for width:CGFloat in [640,440,1200] {
            w.setContentSize(NSSize(width:width,height:480));settle(p)
            XCTAssertEqual(w.frame.width,width,accuracy:0.5);XCTAssertEqual(w.frame.height,480,accuracy:0.5)
            for card in cards(p) { XCTAssertGreaterThanOrEqual(card.frame.minX,18);XCTAssertLessThanOrEqual(card.frame.maxX,p.bounds.width-18+0.5) }
        }
    }
    func testZeroSizedConstructionWaitsForAnAttachedViewport() {
        let page=KnownPage(frame:.zero)
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1200,height:800),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=page;defer { close(window) }
        settle(page)
        XCTAssertEqual(window.frame.size,NSSize(width:1200,height:800))
        XCTAssertEqual(cards(page).count,4)
        XCTAssertTrue(cards(page).allSatisfy { $0.frame.width > 300 && $0.frame.height == 66 })
    }
    func testSearchIncludesKeyTypeAndDateAndEscapeClearsOnlyTheFilter() throws {
        let (w,p)=open();defer { close(w) }
        try button("known-search-toggle",in:p).performClick(nil);settle(p)
        let field=try XCTUnwrap(views(p).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier()=="known-search" })
        field.stringValue=" 10.88 \n";NotificationCenter.default.post(name:NSControl.textDidChangeNotification,object:field)
        XCTAssertEqual(try state(p).map { $0["host"] as! String },["10.88.2.11"]);XCTAssertEqual(field.stringValue," 10.88 \n")
        field.stringValue=" SSH-ED25519 ";NotificationCenter.default.post(name:NSControl.textDidChangeNotification,object:field);XCTAssertEqual(try state(p).count,4)
        field.stringValue=LogFormat.dateOnly(1790000000000);NotificationCenter.default.post(name:NSControl.textDidChangeNotification,object:field);XCTAssertEqual(try state(p).count,1)
        let container=try XCTUnwrap(views(p).compactMap { $0 as? VField }.first)
        XCTAssertTrue(container.control(field,textView:NSTextView(),doCommandBy:#selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(field.stringValue,"");XCTAssertTrue(container.isHidden);XCTAssertEqual(try state(p).count,4)
    }
    func testViewAndThreeWayDateSortKeepTheSameRecords() throws {
        let (w,p)=open();defer { close(w) }
        let initial=try state(p).map { $0["id"] as! String }
        try button("known-sort",in:p).performClick(nil)
        XCTAssertEqual(try state(p).map { $0["id"] as! String },Array(ids.reversed()))
        try button("known-sort",in:p).performClick(nil);XCTAssertEqual(try state(p).map { $0["id"] as! String },ids)
        try button("known-sort",in:p).performClick(nil);XCTAssertEqual(try state(p).map { $0["id"] as! String },initial)
        try button("known-view-toggle",in:p).performClick(nil);settle(p)
        let table=try XCTUnwrap(views(p).first { $0.accessibilityIdentifier()=="known-table" } as? NSTableView)
        XCTAssertEqual(table.rowHeight,52);XCTAssertEqual(table.headerView?.frame.height,39.5)
        XCTAssertEqual(try XCTUnwrap(table.enclosingScrollView?.superview?.superview).frame.height,247.5,accuracy:0.5)
        XCTAssertFalse(views(p).first { $0.accessibilityIdentifier()=="known-table" }!.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(cards(p).allSatisfy(\.isHidden));XCTAssertEqual(Set(try state(p).map { $0["id"] as! String }),Set(initial))
    }
    func testVaultNavigationRetainsKnownBrowserStateAndWipeResetsIt() throws {
        let window = NSWindow(contentRect: NSRect(x:0,y:0,width:1400,height:900),
                              styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        let vault = VaultTab(); window.contentView = vault.view
        defer { close(window) }
        settle(vault.view); vault.showSection(4)
        let initial = try XCTUnwrap(vault.knownRef)
        try button("known-view-toggle",in:initial).performClick(nil)
        try button("known-search-toggle",in:initial).performClick(nil)
        let field = try XCTUnwrap(views(initial).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier()=="known-search" })
        field.stringValue = " 10.88 \n"
        NotificationCenter.default.post(name:NSControl.textDidChangeNotification,object:field)
        try button("known-sort",in:initial).performClick(nil)
        XCTAssertEqual(try state(initial).map { $0["id"] as! String },[ids[2]])

        vault.showSection(0); vault.showSection(4)
        let restored = try XCTUnwrap(vault.knownRef); settle(restored)
        // Navigation may retain the browser; its query and presentation state
        // must survive regardless of whether the view object is reused.
        let query = try XCTUnwrap(views(restored).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier()=="known-search" })
        XCTAssertEqual(query.stringValue," 10.88 \n"); XCTAssertFalse(query.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(try state(restored).map { $0["id"] as! String },[ids[2]])
        XCTAssertFalse(try XCTUnwrap(views(restored).first { $0.accessibilityIdentifier()=="known-table" }).isHiddenOrHasHiddenAncestor)
        let viewButton = try XCTUnwrap(try button("known-view-toggle",in:restored) as? KnownToolButton)
        XCTAssertEqual(viewButton.iconName,"list"); XCTAssertFalse(viewButton.selected)
        XCTAssertEqual(viewButton.accessibilityLabel(),L("切换卡片视图"))
        let sort = try XCTUnwrap(try button("known-sort",in:restored) as? KnownToolButton)
        XCTAssertTrue(sort.selected); XCTAssertEqual(sort.toolTip,L("日期：最新优先"))
        XCTAssertEqual(try button("known-search-toggle",in:restored).accessibilityLabel(),L("关闭搜索"))

        // A separate VaultTab owns a separate state, even in the same process.
        let other = VaultTab()
        let otherWindow = NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:[.borderless],backing:.buffered,defer:false)
        otherWindow.isReleasedWhenClosed=false; otherWindow.contentView=other.view
        defer { close(otherWindow) }
        settle(other.view); other.showSection(4)
        let fresh = try XCTUnwrap(other.knownRef); settle(fresh)
        XCTAssertEqual(try state(fresh).count,4)
        XCTAssertTrue(try XCTUnwrap(views(fresh).first { $0.accessibilityIdentifier()=="known-table" }).isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(try XCTUnwrap(views(fresh).first { $0.accessibilityIdentifier()=="known-search" }).isHiddenOrHasHiddenAncestor)

        try button("known-clear",in:restored).performClick(nil)
        vault.showSection(0); vault.showSection(4)
        let cleared = try XCTUnwrap(vault.knownRef); settle(cleared)
        XCTAssertEqual(try state(cleared).count,4)
        XCTAssertFalse(try XCTUnwrap(views(cleared).first { $0.accessibilityIdentifier()=="known-table" }).isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(try XCTUnwrap(views(cleared).first { $0.accessibilityIdentifier()=="known-search" }).isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(try XCTUnwrap(try button("known-sort",in:cleared) as? KnownToolButton).selected)

        vault.resetBrowserStateAfterVaultWipe(); vault.showSection(4)
        let reset = try XCTUnwrap(vault.knownRef); settle(reset)
        XCTAssertTrue(try XCTUnwrap(views(reset).first { $0.accessibilityIdentifier()=="known-table" }).isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(try XCTUnwrap(views(reset).first { $0.accessibilityIdentifier()=="known-search" }).isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(try XCTUnwrap(try button("known-sort",in:reset) as? KnownToolButton).selected)
        // Merely browsing must not alter or replace trusted records.
        XCTAssertEqual(Set(try state(reset).map { $0["id"] as! String }),Set(ids))
    }
    func testEmptyClearReturnsToTheWholeCollection() throws {
        let (w,p)=open();defer { close(w) }
        let field=try XCTUnwrap(views(p).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier()=="known-search" })
        field.stringValue="no-such-host";NotificationCenter.default.post(name:NSControl.textDidChangeNotification,object:field);settle(p)
        XCTAssertTrue(try state(p).isEmpty);XCTAssertFalse(views(p).first { $0.accessibilityIdentifier()=="known-empty" }!.isHidden)
        let tile=try XCTUnwrap(views(p).first { $0.accessibilityIdentifier()=="empty-state-tile" })
        XCTAssertEqual(tile.frame.size,NSSize(width:58,height:58))
        XCTAssertEqual(tile.subviews.first?.frame.size,NSSize(width:24,height:24))
        try button("known-clear",in:p).performClick(nil);XCTAssertEqual(try state(p).count,4);XCTAssertEqual(field.stringValue,"")
    }
    func testDetailCopiesTheExactFingerprintAndUsesActualAccountState() throws {
        let (w,p)=open();defer { close(w) }
        let pb=NSPasteboard(name:.init("KnownBrowserTests-"+UUID().uuidString));defer { pb.releaseGlobally() }
        p.copyFingerprint={ ClipboardCopy.write($0,to:pb) };p.showDetails(id:ids[2])
        let modal=try XCTUnwrap(w.attachedSheet?.contentView as? HModal);settle(modal)
        XCTAssertEqual(w.attachedSheet?.frame.width,540)
        let text=views(modal).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertTrue(text.contains("10.88.2.11"));XCTAssertTrue(text.contains(L("已信任")));XCTAssertTrue(text.contains(L("未登录，未同步")))
        let copy=try button("known-detail-copy",in:modal);copy.performClick(nil)
        XCTAssertEqual(pb.string(forType:.string),"SHA256:fixture-2");XCTAssertEqual((copy as? HBtn)?.titleText,L("已复制 ✓"))
    }
    func testDetailFailedCopyDoesNotShowSuccess() throws {
        let (w,p)=open();defer { close(w) };p.copyFingerprint={ _ in false };p.showDetails(id:ids[0])
        let modal=try XCTUnwrap(w.attachedSheet?.contentView as? HModal)
        let b=try button("known-detail-copy",in:modal);b.performClick(nil);XCTAssertEqual((b as? HBtn)?.titleText,L("复制指纹"))
    }
    func testListCopyAcknowledgesTheRealWriteWithoutMovingDeleteOrOpeningDetail() throws {
        let (w,p)=open(width:1400);defer { close(w) }
        w.setContentSize(NSSize(width:1400,height:900));settle(p)
        func snapshot(_ name:String) throws {
            guard let folder=ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] else { return }
            try FileManager.default.createDirectory(atPath:folder,withIntermediateDirectories:true)
            let bitmap=try XCTUnwrap(UICaptureBitmap(width:1400,height:900))
            bitmap.paint(p,in:p.bounds)
            try XCTUnwrap(bitmap.png).write(to:URL(fileURLWithPath:folder).appendingPathComponent(name+".png"))
        }
        let pb=NSPasteboard(name:.init("KnownListCopyTests-"+UUID().uuidString));defer { pb.releaseGlobally() }
        p.copyFingerprint={ ClipboardCopy.write($0,to:pb) }
        try button("known-view-toggle",in:p).performClick(nil);settle(p)
        let copy=try XCTUnwrap(views(p).first { $0.accessibilityIdentifier()=="known-copy-"+ids[0] } as? VIconBtn)
        let row=try XCTUnwrap(copy.superview),rowFrame=row.frame,copyFrame=copy.frame
        let delete=try XCTUnwrap(row.subviews.first { $0.accessibilityIdentifier()=="known-del" }),deleteFrame=delete.frame
        try snapshot("known-list-copy-initial")
        copy.performClick(nil)
        XCTAssertEqual(pb.string(forType:.string),"SHA256:fixture-0")
        XCTAssertTrue(copy.showsCopySuccess);XCTAssertEqual(copy.toolTip,L("已复制 ✓"))
        XCTAssertNil(w.attachedSheet);XCTAssertEqual(copy.frame,copyFrame)
        XCTAssertEqual(row.frame,rowFrame);XCTAssertEqual(delete.frame,deleteFrame)
        try snapshot("known-list-copy-success")
        let until=Date(timeIntervalSinceNow:2)
        while copy.showsCopySuccess && Date()<until { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02)) }
        XCTAssertFalse(copy.showsCopySuccess)
        try snapshot("known-list-copy-reset")
        copy.performClick(nil);XCTAssertTrue(copy.showsCopySuccess)
        p.copyFingerprint={ _ in false };copy.performClick(nil)
        XCTAssertFalse(copy.showsCopySuccess);XCTAssertEqual(copy.toolTip,L("复制指纹"))
        XCTAssertEqual(delete.frame,deleteFrame)
        try snapshot("known-list-copy-write-rejected")
    }
    func testCardKeyboardAndAccessibilityOpenDetailWhileDeleteCancellationKeepsTrust() throws {
        let (w,p)=open();defer { close(w) }
        let card=try XCTUnwrap(cards(p).first);XCTAssertEqual(card.deleteButton.alphaValue,0)
        XCTAssertEqual(card.deleteButton.image?.size, NSSize(width: 13, height: 13))
        XCTAssertEqual(card.nameLabel.font?.pointSize, 13.5)
        let axis = CTFontCopyVariation(try XCTUnwrap(card.nameLabel.font)) as? [NSNumber: NSNumber]
        XCTAssertEqual(axis?[NSNumber(value: 0x77676874)]?.doubleValue, 600)
        w.makeFirstResponder(card);XCTAssertEqual(card.deleteButton.alphaValue,1)
        XCTAssertTrue(card.accessibilityPerformPress());XCTAssertNotNil(w.attachedSheet)
        let modal=try XCTUnwrap(w.attachedSheet?.contentView as? HModal);modal.dismiss(false)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.03))
        card.deleteButton.performClick(nil)
        let confirm=try XCTUnwrap(w.attachedSheet?.contentView as? HModal);confirm.dismiss(false)
        XCTAssertEqual(try state(p).count,4);XCTAssertNotNil(Vault.shared.get(ids[0]))
    }
    func testCardFeedbackDoesNotMoveItsHitRectsOrInvokeActionsAndRestoresOnClose() throws {
        let (window,page)=open();window.orderFrontRegardless()
        defer { TactileFeedback.finishAll();close(window) }
        TactileFeedback.install()
        let card=try XCTUnwrap(cards(page).first),frame=try XCTUnwrap(cards(page).first?.frame)
        var opens=0;card.onOpen={ opens += 1 }
        let feedback=try XCTUnwrap(TactileFeedback.forView(card)),idle=card.shadow?.shadowBlurRadius
        feedback.update(hovered:true,pressed:false)
        XCTAssertEqual(card.frame,frame);XCTAssertEqual(opens,0)
        XCTAssertEqual(card.layer?.transform.m42 ?? 0,-1.5,accuracy:0.01)
        feedback.update(hovered:true,pressed:true)
        XCTAssertEqual(card.frame,frame);XCTAssertEqual(opens,0)
        XCTAssertTrue(window.makeFirstResponder(card))
        feedback.update(hovered:false,pressed:false)
        XCTAssertEqual(card.shadow?.shadowBlurRadius,idle)
        XCTAssertTrue(window.firstResponder === card)
        XCTAssertTrue(card.accessibilityPerformPress());XCTAssertEqual(opens,1)
        feedback.update(hovered:true,pressed:false)
        window.close()
        XCTAssertTrue(CATransform3DIsIdentity(card.layer!.transform))
        XCTAssertEqual(card.shadow?.shadowBlurRadius,idle)
    }
    func testPasteImportSkipsDuplicateAndKeepsDraftOnActualDatabaseFailure() throws {
        let (w,p)=open();defer { close(w) }
        try button("known-import",in:p).performClick(nil)
        let modal=try XCTUnwrap(w.attachedSheet?.contentView as? HModal)
        let editor=try XCTUnwrap(views(modal).compactMap { $0 as? NSTextView }.first { $0.accessibilityIdentifier()=="known-import-text" })
        settle(modal)
        XCTAssertEqual(w.attachedSheet?.frame.width,420)
        XCTAssertTrue(w.attachedSheet?.firstResponder === editor)
        let field=try XCTUnwrap(views(modal).first { $0.accessibilityIdentifier()=="known-import-text-box" })
        XCTAssertEqual(field.frame.height,36)
        editor.string="new-import.invalid ssh-ed25519 "+key
        var db:OpaquePointer?;XCTAssertEqual(sqlite3_open(Vault.shared.dataDir.appendingPathComponent("vault.db").path,&db),SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db,"CREATE TRIGGER known_browser_deny BEFORE INSERT ON objects BEGIN SELECT RAISE(ABORT,'test denied'); END",nil,nil,nil),SQLITE_OK)
        editor.insertNewline(nil)
        XCTAssertTrue(w.attachedSheet?.contentView === modal);XCTAssertTrue(editor.string.contains("new-import.invalid"))
        settle(modal)
        let error=try XCTUnwrap(views(modal).first { $0.accessibilityIdentifier()=="known-import-error" })
        let clip=try XCTUnwrap(views(modal).first { $0.accessibilityIdentifier()=="modal-body-scroll" } as? NSScrollView).contentView
        let visible=error.convert(error.bounds,to:clip)
        XCTAssertGreaterThanOrEqual(visible.minY,clip.bounds.minY)
        XCTAssertLessThanOrEqual(visible.maxY,clip.bounds.maxY)
        XCTAssertEqual(sqlite3_exec(db,"DROP TRIGGER known_browser_deny",nil,nil,nil),SQLITE_OK)
        editor.insertNewline(nil)
        let rows=try state(p);let added=try XCTUnwrap(rows.first { $0["host"] as? String == "new-import.invalid" }?["id"] as? String);ids.append(added)
        XCTAssertEqual(rows.count,5)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.03));try button("known-import",in:p).performClick(nil)
        let duplicate=try XCTUnwrap(w.attachedSheet?.contentView as? HModal)
        let input=try XCTUnwrap(views(duplicate).compactMap { $0 as? NSTextView }.first { $0.accessibilityIdentifier()=="known-import-text" });input.string=editor.string
        try button("known-import-submit",in:duplicate).performClick(nil);XCTAssertEqual(try state(p).count,5)
    }
}
