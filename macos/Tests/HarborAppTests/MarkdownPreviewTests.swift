import AppKit
import CHarbor
import HarborKit
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class MarkdownPreviewTests:AppControllerTestCase {
    private var window:MainWindow!
    private var leaf:TermTab!
    override func setUpWithError() throws {
        try super.setUpWithError()
        window = MainWindow(startServices:false)
        leaf = TermTab.local(rows:24,cols:80)
        window.appendTransferredTab(WsTab(leaf:leaf)); window.makeKeyAndOrderFront(nil)
        (window.tabs.last as? WsTab)?.ws.layoutNow(); leaf.startSession()
    }
    override func tearDownWithError() throws { window.close(); leaf = nil; window = nil; try super.tearDownWithError() }
    private func descendants(_ v:NSView) -> [NSView] { [v]+v.subviews.flatMap(descendants) }
    func testDrawerDoesNotResizeTheWindowWhenItsWidthIsCapped() throws {
        window.setFrame(NSRect(x:40,y:50,width:1400,height:900),display:true)
        let initial = window.frame.size
        leaf.markdown.offer("# Preview\n\nBody\n")
        leaf.markdown.open()
        defer { leaf.markdown.close() }
        let drawer = try XCTUnwrap(leaf.markdown.drawer)
        func check(_ size:NSSize) {
            window.content.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            XCTAssertEqual(window.frame.size,size)
            XCTAssertEqual(drawer.frame.width,min(500,window.content.bounds.width*0.54),accuracy:1)
        }
        check(initial)
        drawer.selectRaw(true)
        check(initial)
        drawer.togglePin()
        for size in [NSSize(width:900,height:900),NSSize(width:1400,height:600)] {
            window.setFrame(NSRect(origin:window.frame.origin,size:size),display:true)
            check(size)
        }
    }
    func testDrawerAndRawRenderAcrossThemesAndWindowSizes() throws {
        try checkDrawer(prefix:"")
    }
    func testEnglishDrawerAcrossThemesAndWindowSizes() throws {
        let saved = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        defer { Lang.apply(saved.0.rawValue,preferredLanguages:[saved.1],enTable:saved.2) }
        let root = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        Lang.apply("en",bundle:try XCTUnwrap(Bundle(url:root.appendingPathComponent("Harbor.app"))))
        XCTAssertEqual(L("只读"),"Read-only")
        try checkDrawer(prefix:"en-")
    }
    private func checkDrawer(prefix:String) throws {
        let source = "# Native preview\n\n\u{4e2d}\u{6587}\u{4e0e} English\n\n| Left | Right |\n| --- | --- |\n| one | two |\n\n```swift\nlet value = 42\n```\n"
        try ThemeCapture.run(in:window,widths:[1200,800]) { name in
            leaf.markdown.offer(source)
            leaf.markdown.open()
            defer { leaf.markdown.close() }
            window.content.layoutSubtreeIfNeeded()
            let drawer = try XCTUnwrap(leaf.markdown.drawer)
            XCTAssertGreaterThan(drawer.bounds.width,0)
            XCTAssertEqual(drawer.frame.maxX,window.content.bounds.maxX,accuracy:0.5)
            let table = try XCTUnwrap(descendants(drawer).first { $0 is NSGridView } as? NSGridView)
            let rightCell = try XCTUnwrap(table.cell(atColumnIndex:1,rowIndex:0).contentView)
            XCTAssertEqual(rightCell.frame.width,table.bounds.width/2,accuracy:1)
            XCTAssertGreaterThanOrEqual(rightCell.frame.height,28)
            for id in ["markdown-heading-rule","markdown-code-rule"] {
                let rule = try XCTUnwrap(descendants(drawer).first { $0.accessibilityIdentifier() == id })
                XCTAssertGreaterThanOrEqual(rule.bounds.width,table.bounds.width-24)
            }
            func checkTop(_ field:NSTextField) {
                drawer.layoutSubtreeIfNeeded()
                let clip = drawer.scroll.contentView
                let rect = field.convert(field.bounds,to:clip)
                let inset = clip.isFlipped ? rect.minY-clip.bounds.minY : clip.bounds.maxY-rect.maxY
                XCTAssertEqual(inset,18,accuracy:1)
            }
            checkTop(try XCTUnwrap(descendants(drawer).compactMap { $0 as? NSTextField }.first { $0.stringValue=="Native preview" }))
            var right: CGFloat = 0
            for id in ["markdown-title","markdown-read-only","markdown-mode","markdown-pin","markdown-close"] {
                let item = try XCTUnwrap(descendants(drawer).first { $0.accessibilityIdentifier() == id })
                let rect = item.convert(item.bounds,to:drawer)
                XCTAssertFalse(item.visibleRect.isEmpty,id)
                XCTAssertGreaterThanOrEqual(rect.minX,right,id)
                XCTAssertLessThanOrEqual(rect.maxX,drawer.bounds.width,id)
                right = rect.maxX
            }
            try ThemeCapture.snapshot(drawer,name:"markdown-"+prefix+name)
            drawer.togglePin()
            drawer.selectRaw(true)
            let raw = try XCTUnwrap(descendants(drawer).first { $0.accessibilityIdentifier() == "markdown-raw" } as? NSTextField)
            XCTAssertEqual(raw.stringValue,source)
            checkTop(raw)
            try ThemeCapture.snapshot(drawer,name:"raw-"+prefix+name)
            drawer.togglePin()
        }
    }
    private func terminalText() throws -> String {
        let vt = try XCTUnwrap(leaf.session?.vt)
        let raw = try XCTUnwrap(hb_vt_get_text(vt,0,0,23,79,false)); defer { free(raw) }; return String(cString:raw)
    }
    func testLongDocumentStartsAtTopAfterSwitchingModes() throws {
        let source = "# Start\n\n" + String(repeating:"Paragraph with text.\n\n",count:120)
            + String(repeating:"abcdef",count:250) + "\n\nEnd"
        leaf.markdown.offer(source)
        leaf.markdown.open()
        let drawer = try XCTUnwrap(leaf.markdown.drawer)
        let clip = drawer.scroll.contentView
        let body = try XCTUnwrap(drawer.scroll.documentView)
        for raw in [true,false] {
            window.content.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(body.bounds.height,clip.bounds.height)
            clip.scroll(to:NSPoint(x:0,y:body.bounds.height-clip.bounds.height))
            XCTAssertGreaterThan(clip.bounds.minY,0)
            drawer.selectRaw(raw)
            window.content.layoutSubtreeIfNeeded()
            XCTAssertEqual(clip.bounds.minY,0,accuracy:1)
            XCTAssertLessThanOrEqual(body.bounds.width,clip.bounds.width+1)
        }
    }

    func testFooterCopiesExactSourceAcrossModesAndTracksPin() throws {
        let source = "# Header\r\n\r\n  indentation\n"
        leaf.markdown.offer(source)
        leaf.markdown.open()
        let drawer = try XCTUnwrap(leaf.markdown.drawer)
        let copy = try XCTUnwrap(descendants(drawer).first { $0.accessibilityIdentifier()=="markdown-copy-source" } as? HBtn)
        let status = try XCTUnwrap(descendants(drawer).first { $0.accessibilityIdentifier()=="markdown-status" } as? NSTextField)
        for raw in [false,true] {
            drawer.selectRaw(raw)
            window.content.layoutSubtreeIfNeeded()
            XCTAssertFalse(copy.visibleRect.isEmpty)
            XCTAssertEqual(status.stringValue,(raw ? L("已置顶") : L("未置顶"))+" · "+String(format:L("行数 %d"),4))
            copy.onTap?()
            XCTAssertEqual(NSPasteboard.general.string(forType:.string),source)
            drawer.togglePin()
        }
    }
    func testPillAndDrawerDoNotMutateTerminalOrStealFocusAndRawCodeCopyAreExact() throws {
        let source = "# Native preview\n\n- item\n\n| Left | Right |\n| --- | --- |\n| one | two |\n\n```swift\nlet x = 1\n  print(x)\n```\n"
        window.makeFirstResponder(leaf.term)
        // Wait for the shell to finish startup and block on input. Otherwise
        // its initial prompt can arrive between the two terminal snapshots.
        let session = try XCTUnwrap(leaf.session?.sess)
        let command = "printf 'preview-%s\\n' ready; read reply\n"
        hb_session_write(session,command,command.utf8.count)
        let deadline = Date(timeIntervalSinceNow:5)
        while try !terminalText().contains("preview-ready"), Date() < deadline {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02))
        }
        let before = try terminalText()
        XCTAssertTrue(before.contains("preview-ready"))
        leaf.markdown.offer(source)
        XCTAssertNotNil(leaf.markdown.pill); XCTAssertTrue(window.firstResponder === leaf.term)
        leaf.markdown.open(); window.content.layoutSubtreeIfNeeded()
        let drawer = try XCTUnwrap(leaf.markdown.drawer)
        XCTAssertLessThanOrEqual(drawer.frame.width,500.5)
        XCTAssertEqual(drawer.frame.maxX,window.content.bounds.maxX,accuracy:0.5)
        XCTAssertLessThanOrEqual(drawer.frame.maxY,window.content.bounds.height)
        let table = try XCTUnwrap(descendants(drawer).compactMap { $0 as? NSGridView }.first)
        XCTAssertEqual(table.numberOfRows,2); XCTAssertEqual(table.numberOfColumns,2)
        let copy = try XCTUnwrap(descendants(drawer).first { $0.accessibilityIdentifier() == "markdown-copy-code" } as? HBtn)
        copy.onTap?()
        XCTAssertEqual(NSPasteboard.general.string(forType:.string),"let x = 1\n  print(x)")
        drawer.selectRaw(true)
        let raw = try XCTUnwrap(descendants(drawer).first { $0.accessibilityIdentifier() == "markdown-raw" } as? NSTextField)
        XCTAssertEqual(raw.stringValue,source)
        XCTAssertEqual(try terminalText(),before)
        leaf.markdown.close(); XCTAssertNil(leaf.markdown.drawer)
        XCTAssertTrue(window.firstResponder === leaf.term)
        leaf.markdown.hidePill(); XCTAssertNil(leaf.markdown.pill)
    }
    func testPageSwitchDismissesPinnedDrawerAndClosingLeafCleansUpPill() throws {
        leaf.markdown.offer("# A\n- one"); leaf.markdown.open()
        let drawer = try XCTUnwrap(leaf.markdown.drawer); drawer.togglePin(); XCTAssertTrue(drawer.pinned)
        window.select(0); XCTAssertNil(leaf.markdown.drawer)
        window.select(window.tabs.count-1)
        leaf.markdown.open()
        let reopened = try XCTUnwrap(leaf.markdown.drawer)
        XCTAssertTrue(reopened.pinned)
        reopened.togglePin()
        XCTAssertFalse(window.markdownPinned)
        drawer.togglePin()
        drawer.togglePin()
        drawer.onClose?()
        XCTAssertTrue(leaf.markdown.drawer === reopened)
        XCTAssertFalse(window.markdownPinned)
        leaf.markdown.close()
        leaf.markdown.open()
        XCTAssertFalse(try XCTUnwrap(leaf.markdown.drawer).pinned)
        window.closeTabNow(window.selTab)
        XCTAssertNil(leaf.markdown.drawer); XCTAssertNil(leaf.markdown.pill)
    }
    func testRealPTYCommandCompletionOffersPreviewWhileFollowingLsDoesNot() throws {
        let session = try XCTUnwrap(leaf.session),native = try XCTUnwrap(session.sess)
        let offered = expectation(description:"real command completion")
        let script = "printf '\\033]133;A\\007\\033]133;B\\007cat notes.md\\033]133;C\\007\\r\\n# Hello\\r\\n- item\\r\\n\\033]133;D;0\\007';\n"
        hb_session_write(native,script,script.utf8.count)
        let timer = Timer.scheduledTimer(withTimeInterval:0.02,repeats:true) { [weak self] timer in
            if self?.leaf.markdown.pill != nil { timer.invalidate(); offered.fulfill() }
        }
        defer { timer.invalidate() }; wait(for:[offered],timeout:5)
        XCTAssertTrue(leaf.markdown.document?.source.contains("# Hello") == true)
        XCTAssertEqual(leaf.markdown.candidatePath,"notes.md")
        let script2 = "printf '\\033]133;A\\007\\033]133;B\\007ls\\033]133;C\\007\\r\\none.md  two.md\\r\\n\\033]133;D;0\\007';\n"
        hb_session_write(native,script2,script2.utf8.count)
        let completed = expectation(description:"ordinary command completion")
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4) { completed.fulfill() }
        wait(for:[completed],timeout:2)
        XCTAssertNil(leaf.markdown.pill); XCTAssertNil(leaf.markdown.document)
    }
    func testCommandRegionRetainsItsFinalCharacterAndExcludesFollowingPrompt() throws {
        let native = try XCTUnwrap(leaf.session?.sess)
        let script = "printf '\\033]133;A\\007\\033]133;B\\007cat notes.md\\033]133;C\\007\\r\\n# Heading\\r\\n- item!\\033]133;D;0\\007UNRELATED PROMPT';\n"
        hb_session_write(native,script,script.utf8.count)
        let offered = expectation(description:"command region read")
        let timer = Timer.scheduledTimer(withTimeInterval:0.02,repeats:true) { [weak self] timer in
            if self?.leaf.markdown.document != nil { timer.invalidate(); offered.fulfill() }
        }
        defer { timer.invalidate() }; wait(for:[offered],timeout:5)
        XCTAssertEqual(leaf.markdown.document?.source.trimmingCharacters(in:.newlines),"# Heading\n- item!")
    }
    func testPageSwitchDiscardsPendingReadAndAllowsNewFileImmediately() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let first = dir.appendingPathComponent("first.md"), second = dir.appendingPathComponent("second.md")
        try "# First".write(to:first,atomically:true,encoding:.utf8)
        try "# Second".write(to:second,atomically:true,encoding:.utf8)
        leaf.markdown.openPath(first.path)
        window.select(0)
        window.select(window.tabs.count-1)
        leaf.markdown.openPath(second.path)
        let shown = expectation(description:"next preview opened")
        let timer = Timer.scheduledTimer(withTimeInterval:0.02,repeats:true) { [weak self] timer in
            if self?.leaf.markdown.drawer != nil {
                timer.invalidate()
                shown.fulfill()
            }
        }
        defer { timer.invalidate() }
        wait(for:[shown],timeout:3)
        XCTAssertEqual(leaf.markdown.drawer?.document.source,"# Second")
    }
    func testRelativePreviewAfterShellChangesDirectoryWithoutOSC7() throws {
        let session = try XCTUnwrap(leaf.session), native = try XCTUnwrap(session.sess)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let source = "# Relative preview\n"
        try source.write(to:dir.appendingPathComponent("notes.md"),atomically:true,encoding:.utf8)
        let script = "cd '\(dir.path)'\n"
        hb_session_write(native,script,script.utf8.count)
        let shown = expectation(description:"relative file loaded from shell directory")
        var opened = false
        let timer = Timer.scheduledTimer(withTimeInterval:0.05,repeats:true) { [weak self] timer in
            guard let self else { return }
            if !opened, session.shellDirectory?.hasSuffix(dir.lastPathComponent) == true {
                opened = true
                self.leaf.markdown.openPath("notes.md")
            }
            if self.leaf.markdown.drawer != nil { timer.invalidate(); shown.fulfill() }
        }
        defer { timer.invalidate() }
        wait(for:[shown],timeout:5)
        XCTAssertEqual(leaf.markdown.drawer?.document.source,source)
    }
    func testExplicitLocalPathLoadsExactFileAndOversizedOrBinaryFilesFail() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let url = dir.appendingPathComponent("quoted ' note.md"),source = "# Exact file\n\n- Native UTF-8 ✓\n"
        try source.write(to:url,atomically:true,encoding:.utf8)
        let loaded = expectation(description:"file loaded")
        MarkdownFileReader.local(url.path) { result in XCTAssertEqual(try? result.get(),source); loaded.fulfill() }
        wait(for:[loaded],timeout:3)
        leaf.markdown.openPath(url.path)
        let shown = expectation(description:"drawer opened")
        DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { shown.fulfill() }
        wait(for:[shown],timeout:3)
        XCTAssertEqual(leaf.markdown.drawer?.document.source,source)
        try Data(repeating:0x61,count:MarkdownDocument.maximumBytes+1).write(to:url)
        let rejected = expectation(description:"large file rejected")
        MarkdownFileReader.local(url.path) { result in if case .success = result { XCTFail("Oversized content must not become a preview") }; rejected.fulfill() }
        wait(for:[rejected],timeout:3)
        try Data([0xff,0xfe,0]).write(to:url)
        let binary = expectation(description:"binary file rejected")
        MarkdownFileReader.local(url.path) { result in if case .success = result { XCTFail("Binary content must not become a preview") }; binary.fulfill() }
        wait(for:[binary],timeout:3)
    }
    func testMarkdownPathHintsUsePrivateRoutingWithoutReplacingOSC8WebLinks() throws {
        let term = try XCTUnwrap(leaf.term),vt = try XCTUnwrap(leaf.session?.vt)
        hb_vt_hard_reset(vt)
        let source = "/tmp/notes.md"
        source.withCString { hb_vt_feed(vt,$0,source.utf8.count) }
        let url = try XCTUnwrap(term.hyperlink(at:NSPoint(x:term.padX+3,y:term.padY+3)))
        XCTAssertEqual(url.scheme,"harbor-markdown")
        XCTAssertEqual(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first?.value,source)
        XCTAssertEqual(try terminalText().trimmingCharacters(in:.whitespacesAndNewlines),source)
    }
    func testRemoteFilePreviewUsesVerifiedSftpAndLoadsNoTemporaryFile() throws {
        var status:Int32 = 0
        guard let fixture = hb_test_sshd_start(&status) else {
            if status == 77 { throw XCTSkip("Isolated sshd unavailable") }
            return XCTFail("Could not start isolated sshd: \(status)")
        }
        defer { hb_test_sshd_stop(fixture) }
        var options = hb_ssh_opts(); hb_test_sshd_options(fixture,&options)
        let key = try XCTUnwrap(hb_obj_new("key")),host = try XCTUnwrap(hb_obj_new("host")),known = try XCTUnwrap(hb_obj_new("known"))
        defer { hb_obj_free(key); hb_obj_free(host); hb_obj_free(known) }
        hb_obj_set_str(key,"name","Preview integration"); hb_obj_set_str(key,"kind","ed25519")
        XCTAssertEqual(hb_vault_create_key(Vault.shared.vault,key,options.target.privkey,nil),HB_OK)
        let keyID = hb_obj_id(key).str
        hb_obj_set_str(host,"name","Preview integration"); hb_obj_set_str(host,"proto","ssh")
        hb_obj_set_str(host,"address",options.target.host); hb_obj_set_str(host,"user",options.target.user)
        hb_obj_set_int(host,"port",Int64(options.target.port)); hb_obj_set_str(host,"auth","key"); hb_obj_set_str(host,"key_id",keyID)
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK)
        hb_obj_set_str(known,"line",options.known_lines?[0]); XCTAssertEqual(hb_vault_put(Vault.shared.vault,known),HB_OK)
        let hostID = hb_obj_id(host).str,knownID = hb_obj_id(known).str
        defer { Vault.shared.delete(hostID); Vault.shared.delete(keyID); Vault.shared.delete(knownID) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let path = root.appendingPathComponent("SSH ' path.md"),source = "# Remote file\n\n- SFTP over the verified endpoint\n"
        try source.write(to:path,atomically:true,encoding:.utf8)
        let ssh = SSHTab(hostId:hostID,quickTarget:nil,window:window,title:"Preview integration")
        window.appendTransferredTab(WsTab(leaf:ssh)); (window.tabs.last as? WsTab)?.ws.layoutNow(); ssh.startSession()
        func settle(_ condition:()->Bool) {
            let deadline = Date(timeIntervalSinceNow:12)
            while !condition(),Date()<deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01)) }
            XCTAssertTrue(condition())
        }
        settle { !ssh.conn.verifiedEndpointIdentity.isEmpty && ssh.session?.alive == true && ssh.onboarding == nil }
        XCTAssertNil(window.attachedSheet)
        let cancelled = root.appendingPathComponent("cancelled.md")
        try "# Cancelled".write(to:cancelled,atomically:true,encoding:.utf8)
        let names = try FileManager.default.contentsOfDirectory(atPath:root.path)
        ssh.markdown.openPath(cancelled.path)
        ssh.markdown.close(restoreFocus:false)
        ssh.markdown.openPath(path.path)
        settle { ssh.markdown.drawer != nil }
        XCTAssertEqual(ssh.markdown.drawer?.document.source,source)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),names)
        XCTAssertTrue(ssh.session?.alive == true)
        XCTAssertNil(window.attachedSheet)
    }
    func testMarkdownShortcutOverrideAndConflictRefreshVisiblePill() throws {
        let kit = ShortcutKit.shared
        let previous = WatchSettings.strv("shortcuts_macos")
        defer {
            WatchSettings.save("shortcuts_macos",strv:previous)
            kit.reload()
        }
        kit.resetAll()
        let preview = try XCTUnwrap(kit.rows.firstIndex { $0.id == "markdown-preview" })
        let palette = try XCTUnwrap(kit.rows.firstIndex { $0.id == "palette" })
        leaf.markdown.offer("# Read\n\n- example")
        let pill = try XCTUnwrap(leaf.markdown.pill)
        let button = try XCTUnwrap(descendants(pill).first { $0.accessibilityIdentifier() == "markdown-preview-pill" })
        leaf.view.layoutSubtreeIfNeeded()
        let dismiss = try XCTUnwrap(descendants(pill).first { $0.accessibilityIdentifier() == "markdown-pill-dismiss" })
        XCTAssertEqual(dismiss.bounds.size,NSSize(width:20,height:20))
        XCTAssertEqual(dismiss.layer?.cornerRadius,10)
        XCTAssertEqual(button.bounds.height+8,pill.bounds.height,accuracy:0.5)
        XCTAssertEqual(pill.layer?.cornerRadius,pill.bounds.height/2)
        let original = try XCTUnwrap(button.toolTip)
        kit.commit(preview,accel:"cmd+opt+m")
        XCTAssertTrue(button.toolTip?.hasSuffix("⌥⌘M") == true)
        kit.commit(palette,accel:"cmd+opt+m")
        XCTAssertNil(button.toolTip)
        kit.apply(preview,accel:nil)
        XCTAssertEqual(button.toolTip,original)
        XCTAssertTrue(leaf.markdown.pill === pill)
    }
    func testMarkdownMenuShortcutAndPinnedRawEscapeRestoreTerminalFocus() throws {
        let previous = NSApp.delegate, menu = NSApp.mainMenu
        let app = App()
        app.win = window
        NSApp.delegate = app
        defer { NSApp.delegate = previous; NSApp.mainMenu = menu }
        app.buildMenus()
        let main = try XCTUnwrap(NSApp.mainMenu)
        func shortcuts(_ menu:NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { item -> [NSMenuItem] in
                if let child = item.submenu { return shortcuts(child) }
                return item.keyEquivalent.lowercased() == "m" && item.keyEquivalentModifierMask == [.command,.shift] ? [item] : []
            }
        }
        XCTAssertEqual(shortcuts(main).compactMap { $0.identifier?.rawValue },["markdown-preview"])
        window.makeFirstResponder(leaf.term)
        leaf.markdown.offer("# Shortcut\n\n- local")
        XCTAssertTrue(NSApp.target(forAction:#selector(App.openMarkdown)) as? App === app)
        let key = try XCTUnwrap(CGEvent(keyboardEventSource:nil,virtualKey:46,keyDown:true))
        key.flags = [.maskCommand,.maskShift]
        let preview = try XCTUnwrap(NSEvent(cgEvent:key))
        XCTAssertTrue(main.performKeyEquivalent(with:preview))
        let drawer = try XCTUnwrap(leaf.markdown.drawer)
        drawer.selectRaw(true)
        drawer.togglePin()
        let escape = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,
            characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53))
        NSApp.sendEvent(escape)
        XCTAssertNil(leaf.markdown.drawer)
        XCTAssertTrue(window.firstResponder === leaf.term)
    }
    func testUnpinnedOutsideClickClosesAndPinnedDrawerConsumesEscape() throws {
        leaf.markdown.offer("# Reading\n- stays plain"); leaf.markdown.open()
        func deliver(_ event:NSEvent) {
            NSApp.postEvent(event,atStart:true)
            if let next = NSApp.nextEvent(matching:.any,until:Date(timeIntervalSinceNow:0.1),inMode:.default,dequeue:true) { NSApp.sendEvent(next) }
        }
        let point = window.content.convert(NSPoint(x:25,y:100),to:nil)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with:.leftMouseDown,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
        deliver(click)
        XCTAssertNil(leaf.markdown.drawer)
        leaf.markdown.open(); let drawer = try XCTUnwrap(leaf.markdown.drawer); drawer.togglePin()
        deliver(click); XCTAssertTrue(leaf.markdown.drawer === drawer)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53))
        deliver(escape); XCTAssertNil(leaf.markdown.drawer)
        XCTAssertTrue(window.firstResponder === leaf.term)
    }

}
