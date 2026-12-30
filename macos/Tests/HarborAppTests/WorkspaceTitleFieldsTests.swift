import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceTitleFieldsTests:XCTestCase {
    private var ids:[String]=[],leaves:[TermTab]=[]
    override func setUpWithError() throws {
        let env=ProcessInfo.processInfo.environment
        guard let data=env["HARBOR_DATA_DIR"],URL(fileURLWithPath:data).resolvingSymlinksInPath().path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path+"/") else {
            throw XCTSkip("Use the isolated macOS test runner; these fixtures must not write a user Vault")
        }
        _ = NSApplication.shared
    }
    override func tearDownWithError() throws {
        leaves.forEach { $0.kill() };ids.forEach { Vault.shared.delete($0) }
        leaves=[];ids=[]
    }
    private func ssh(name:String="prod-west",user:String="deploy",os:String="ubuntu") throws -> SSHTab {
        var host=HostRec(id:"");host.name=name;host.address="192.0.2.10";host.user=user;host.os=os
        let store=HostStore(),object=try XCTUnwrap(store.apply(host)),id=String(cString:hb_obj_id(object));ids.append(id)
        let tab=SSHTab(hostId:id,quickTarget:nil,window:nil,title:host.label);leaves.append(tab);return tab
    }
    private func pane(_ leaf:TermTab) throws -> (Workspace,WorkspacePaneView) {
        let ws=Workspace(seed:leaf);ws.view.frame=NSRect(x:0,y:0,width:1400,height:848)
        XCTAssertTrue(ws.splitFocused(horizontal:true));ws.layoutNow()
        return (ws,try XCTUnwrap(leaf.view.superview as? WorkspacePaneView))
    }
    func testLocalAndPickerUseTheirCanonicalHeaderGlyphsAndTitles() throws {
        let leaf=TermTab.local(rows:24,cols:80),(_,box)=try pane(leaf)
        let shell=(ProcessInfo.processInfo.environment["SHELL"] as NSString?)?.lastPathComponent ?? "zsh"
        XCTAssertEqual(box.titleLabel?.stringValue,L("Local")+" · "+shell)
        XCTAssertEqual(box.titleGlyph,"terminal");XCTAssertEqual(leaf.wsIconName,"local")
        let picker=WorkspacePickerTab(),(_,choice)=try pane(picker)
        XCTAssertEqual(choice.titleLabel?.stringValue,L("新建分屏 · 选择主机"));XCTAssertEqual(choice.titleGlyph,"plus")
        XCTAssertNil(leaf.session);XCTAssertNil(picker.session)
    }
    func testRenameByDoubleClickAndCancelFromMenu() throws {
        let source = TermTab.local(rows:24,cols:80)
        let (ws,box) = try pane(source)
        let window = NSWindow(contentRect:ws.view.frame,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.contentView = ws.view
        window.alphaValue = 0
        window.orderBack(nil)
        ws.layoutNow()
        defer { ws.killAll(); window.close() }
        let header = try XCTUnwrap(box.subviews.compactMap { $0 as? WorkspacePaneHeader }.first)
        header.permitsPointerTracking = { _ in true }
        header.onSelect = nil
        let point = header.convert(NSPoint(x:20,y:header.bounds.midY),to:nil)
        header.mouseDown(with:try XCTUnwrap(NSEvent.mouseEvent(with:.leftMouseDown,location:point,
            modifierFlags:[],timestamp:1,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:2,pressure:1)))
        func edit(_ draft:String, _ command:Selector, line:UInt = #line) throws {
            let field = try XCTUnwrap(header.subviews.compactMap { $0 as? NSTextField }.first { $0.isEditable }, draft, line:line)
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            editor.string = draft
            XCTAssertTrue(header.control(field,textView:editor,doCommandBy:command))
            XCTAssertNil(field.superview)
        }
        try edit("build",#selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(source.paneDisplayTitle,"build")
        let menu = try XCTUnwrap(header.menu(for:NSEvent.mouseEvent(with:.rightMouseDown,location:point,modifierFlags:[],timestamp:2,windowNumber:window.windowNumber,context:nil,eventNumber:2,clickCount:1,pressure:1)!))
        let item = try XCTUnwrap(menu.items.first)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action),to:item.target,from:item))
        try edit("discard",#selector(NSResponder.cancelOperation(_:)))
        XCTAssertEqual(source.paneDisplayTitle,"build")

    }
    func testPaneRenameIsIndependentAndClearsToHostFields() throws {
        let first = try ssh()
        let second = try XCTUnwrap(first.wsClone())
        let ws = Workspace(seed:first)
        defer { ws.killAll() }
        ws.view.frame = NSRect(x:0,y:0,width:1200,height:700)
        XCTAssertTrue(ws.insertPane(second,beside:first.wsLeafId,zone:.right))
        ws.layoutNow()
        let box = try XCTUnwrap(first.view.superview as? WorkspacePaneView)
        let header = try XCTUnwrap(box.subviews.first as? WorkspacePaneHeader)
        let rename = try XCTUnwrap(header.onRename)
        let original = first.wsHeadTitle
        rename("  build  ")
        first.title = "remote title"
        ws.layoutNow()
        XCTAssertEqual(box.titleLabel?.stringValue,"build")
        XCTAssertEqual(SessionRestoration.capturePane(first)?.customTitle,"build")
        XCTAssertEqual(second.paneDisplayTitle,original)
        XCTAssertEqual(first.wsHeadTitle,original)
        rename("  ")
        ws.layoutNow()
        XCTAssertNil(first.customTitle)
        XCTAssertNil(SessionRestoration.capturePane(first)?.customTitle)
        XCTAssertEqual(box.titleLabel?.stringValue,original)
    }
    func testSavedHostFieldsAppearBeforeConnectionAndDoNotFollowAnOscTitle() throws {
        let leaf=try ssh(),(ws,box)=try pane(leaf)
        XCTAssertEqual(box.titleLabel?.stringValue,"prod-west · ssh, deploy")
        leaf.title="vim /tmp/task"
        XCTAssertEqual(box.titleLabel?.stringValue,"prod-west · ssh, deploy")
        ws.applyChrome(TermTheme.for("paper-warm"))
        XCTAssertEqual(box.titleLabel?.stringValue,"prod-west · ssh, deploy");XCTAssertEqual(box.titleGlyph,"ubuntu")
        XCTAssertNil(leaf.session);XCTAssertNil(leaf.conn.sess)
    }
    func testEmptyUserIsDisplayOnlyAndHeaderSshGlyphDoesNotChangeStandaloneTabOsRouting() throws {
        let leaf=try ssh(user:"",os:"windows"),(_,box)=try pane(leaf)
        XCTAssertEqual(box.titleLabel?.stringValue,"prod-west · ssh, root")
        XCTAssertEqual(box.titleGlyph,"ubuntu")
        XCTAssertEqual(leaf.conn.sshUser,"");XCTAssertEqual(leaf.wsIconName,"server")
        let object=try XCTUnwrap(Vault.shared.get(ids.last!));defer { hb_obj_free(object) }
        XCTAssertEqual(hb_obj_get_str(object,"user").str,"")
        XCTAssertNil(leaf.session)
        let unnamed=try ssh(name:""),(_,fallback)=try pane(unnamed)
        XCTAssertEqual(fallback.titleLabel?.stringValue,"192.0.2.10 · ssh, deploy")
    }
    func testLongTitleKeepsFullAccessibleValueAndExistingDragHintWhileNarrowing() throws {
        let name=String(repeating:"production-west-",count:16),leaf=try ssh(name:name), (ws,box)=try pane(leaf)
        ws.model.root.frac=0.18;ws.layoutNow()
        let full=name+" · ssh, deploy",label=try XCTUnwrap(box.titleLabel),head=try XCTUnwrap(box.subviews.first as? WorkspacePaneHeader)
        XCTAssertEqual(label.stringValue,full);XCTAssertEqual(label.accessibilityValue() as? String,full)
        XCTAssertEqual(label.lineBreakMode,.byTruncatingTail)
        XCTAssertNil(head.toolTip)
        XCTAssertEqual(head.accessibilityHelp(),L("拖动标题栏可调整分屏位置，拖到顶部标签栏可移出为独立 Tab"))
        XCTAssertFalse(label.isSelectable);XCTAssertFalse(head.mouseDownCanMoveWindow)
        XCTAssertNil(leaf.session)
    }
}
