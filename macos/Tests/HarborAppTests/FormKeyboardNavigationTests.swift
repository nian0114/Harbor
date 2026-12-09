import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class FormKeyboardNavigationTests: XCTestCase {
    private final class FormWindow: NSWindow {
        override func sendEvent(_ event: NSEvent) {
            guard KeyboardFocusVisibility.routeEvent(event,in:self) != nil else { return }
            super.sendEvent(event)
        }
    }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func event(in window: NSWindow, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,
            modifierFlags:flags,timestamp:0,windowNumber:window.windowNumber,
            context:nil,characters:"\t",charactersIgnoringModifiers:"\t",isARepeat:false,keyCode:48))
    }
    private func tab(in window: NSWindow, backwards: Bool = false) throws {
        window.sendEvent(try event(in:window,flags:backwards ? .shift : []))
    }
    private func focused(_ control: NSControl, in window: NSWindow) -> Bool {
        window.firstResponder === control ||
            (control.currentEditor() != nil && control.currentEditor() === window.firstResponder)
    }

    func testLoginTabAndShiftTabReachSecurePasswordAndTotpAfterChangingPages() throws {
        _ = NSApplication.shared
        let window = FormWindow(contentRect:NSRect(x:0,y:0,width:900,height:700),
            styleMask:.titled,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.makeKeyAndOrderFront(nil)
        let page = AccountPage(frame:window.contentView!.bounds)
        window.contentView!.addSubview(page)
        for _ in 0..<4 { window.contentView?.layoutSubtreeIfNeeded() }
        let fields = try ["account-email","account-password","account-totp"].map { id in
            try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == id } as? NSTextField)
        }
        fields[0].stringValue = "draft@example.invalid"
        fields[1].stringValue = "local fixture only"
        XCTAssertTrue(window.makeFirstResponder(fields[0]))
        for field in fields.dropFirst() {
            try tab(in:window)
            XCTAssertTrue(focused(field,in:window),"Tab should reach \(field.accessibilityIdentifier())")
        }
        for field in fields.dropLast().reversed() {
            try tab(in:window,backwards:true)
            XCTAssertTrue(focused(field,in:window),"Shift-Tab should reach \(field.accessibilityIdentifier())")
        }
        XCTAssertEqual(fields[0].stringValue,"draft@example.invalid")
        XCTAssertEqual(fields[1].stringValue,"local fixture only")
    }

    func testDynamicHiddenAndDisabledFieldsAreSkippedInBothDirections() throws {
        let window = FormWindow(contentRect:NSRect(x:0,y:0,width:500,height:400),styleMask:.titled,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let fields = (0..<4).map { NSTextField(string:"draft \($0)") }
        for (index,field) in fields.enumerated() {
            let box = formField(field);box.frame = NSRect(x:20,y:330-CGFloat(index)*70,width:300,height:36)
            window.contentView!.addSubview(box)
        }
        fields[1].superview?.isHidden = true;fields[2].isEnabled = false
        window.makeKeyAndOrderFront(nil);window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(window.makeFirstResponder(fields[0]))
        try tab(in:window);XCTAssertTrue(focused(fields[3],in:window))
        try tab(in:window,backwards:true);XCTAssertTrue(focused(fields[0],in:window))
        fields[1].superview?.isHidden = false;fields[2].isEnabled = true
        try tab(in:window);XCTAssertTrue(focused(fields[1],in:window))
        try tab(in:window);XCTAssertTrue(focused(fields[2],in:window))
        XCTAssertEqual(fields.map(\.stringValue),["draft 0","draft 1","draft 2","draft 3"])
        let boxes = fields.compactMap { $0.superview as? ModalFieldBox }
        XCTAssertEqual(boxes.filter(\.isInputFocused).count,1)
        XCTAssertTrue((fields[2].superview as? ModalFieldBox)?.isInputFocused == true)
    }

    func testNativeAlertAccessoryUsesTheSameEventRouteWithoutACustomWindow() throws {
        let alert = NSAlert()
        let email = NSTextField(string:"draft"),password = NSSecureTextField(),code = NSTextField(string:"123456")
        password.stringValue = "local fixture only"
        let stack = NSStackView(views:[email,password,code]);stack.orientation = .vertical
        for field in [email,password,code] { field.widthAnchor.constraint(equalToConstant:240).isActive = true }
        alert.accessoryView = stack;alert.addButton(withTitle:"OK");alert.addButton(withTitle:"Cancel")
        alert.layout();let window = alert.window
        defer { window.orderOut(nil) }
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.makeFirstResponder(email))
        XCTAssertNil(KeyboardFocusVisibility.routeEvent(try event(in:window),in:window))
        XCTAssertTrue(focused(password,in:window))
        XCTAssertNil(KeyboardFocusVisibility.routeEvent(try event(in:window),in:window))
        XCTAssertTrue(focused(code,in:window))
        XCTAssertNil(KeyboardFocusVisibility.routeEvent(try event(in:window,flags:.shift),in:window))
        XCTAssertTrue(focused(password,in:window))
    }

    func testModifiedTabAndIMECompositionRemainWithTheNativeEditor() throws {
        let window = FormWindow(contentRect:NSRect(x:0,y:0,width:400,height:200),styleMask:.titled,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;defer { window.close() }
        let fields = [NSTextField(string:"first"),NSTextField(string:"second")]
        for (index,field) in fields.enumerated() {
            field.frame = NSRect(x:20,y:120-CGFloat(index)*50,width:250,height:24);window.contentView!.addSubview(field)
        }
        window.makeKeyAndOrderFront(nil);XCTAssertTrue(window.makeFirstResponder(fields[0]))
        for flags: NSEvent.ModifierFlags in [.option,.control,.command,[.control,.shift]] {
            XCTAssertFalse(FormKeyboardNavigation.handle(try event(in:window,flags:flags),in:window))
            XCTAssertTrue(focused(fields[0],in:window))
        }
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.setMarkedText("composition",selectedRange:NSRange(location:0,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertFalse(FormKeyboardNavigation.handle(try event(in:window),in:window))
        XCTAssertTrue(editor.hasMarkedText());XCTAssertTrue(window.firstResponder === editor)
        editor.unmarkText()
    }

    private final class Bytes { var data = Data() }
    func testTerminalTabStillReachesTheVTExactlyOnce() throws {
        let vt = try XCTUnwrap(hb_vt_new(24,80,10)),bytes = Bytes()
        hb_vt_set_output_fn(vt,{ data,count,context in
            guard let data,let context else { return }
            Unmanaged<Bytes>.fromOpaque(context).takeUnretainedValue().data.append(Data(bytes:data,count:count))
        },Unmanaged.passUnretained(bytes).toOpaque())
        let terminal = TerminalView();terminal.extVt = vt;terminal.extWritable = true
        let window = FormWindow(contentRect:NSRect(x:0,y:0,width:500,height:300),styleMask:.titled,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        defer { terminal.extVt = nil;window.close();hb_vt_free(vt) }
        window.contentView = terminal;window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.makeFirstResponder(terminal));bytes.data.removeAll()
        try tab(in:window)
        XCTAssertEqual(bytes.data,Data([9]))
        XCTAssertTrue(window.firstResponder === terminal)
    }

    func testRegisterRecoveryPasswordAndServerEditorsTabAcrossTheirActualInputs() throws {
        for (selector,count,inputID) in [("openRegister",3,"register-email"),("openRecover",4,"recover-email"),
                                        ("openChangePw",3,"password-old"),("openServerConfiguration",1,"account-server")] {
            let parent = FormWindow(contentRect:NSRect(x:0,y:0,width:1000,height:800),styleMask:.titled,backing:.buffered,defer:false)
            parent.isReleasedWhenClosed = false
            let page = AccountPage(frame:parent.contentView!.bounds);parent.contentView = page
            parent.makeKeyAndOrderFront(nil)
            XCTAssertTrue(NSApp.sendAction(NSSelectorFromString(selector),to:page,from:nil))
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.02))
            // Headless AppKit can construct a real editor while the native
            // view-bridge refuses sheet attachment. Test its produced controls
            // directly; presentation is covered by separate lifecycle tests.
            let sheet = try XCTUnwrap(parent.attachedSheet ?? NSApp.windows.first { candidate in
                candidate !== parent && candidate.contentView.map {
                    descendants($0).contains { $0.accessibilityIdentifier() == inputID }
                } == true
            },selector)
            defer {
                descendants(sheet.contentView!).compactMap { $0 as? NSButton }
                    .first { $0.accessibilityIdentifier() == "modal-close" }?.performClick(nil)
                sheet.orderOut(nil);parent.close()
            }
            for _ in 0..<4 { sheet.contentView?.layoutSubtreeIfNeeded() }
            let inputs = descendants(sheet.contentView!).compactMap { $0 as? NSTextField }
                .filter { $0.isEditable && $0.isEnabled && !$0.isHiddenOrHasHiddenAncestor }
            XCTAssertEqual(inputs.count,count,selector)
            XCTAssertTrue(sheet.makeFirstResponder(inputs[0]))
            for field in inputs.dropFirst() { try tab(in:sheet);XCTAssertTrue(focused(field,in:sheet),selector) }
            for field in inputs.dropLast().reversed() { try tab(in:sheet,backwards:true);XCTAssertTrue(focused(field,in:sheet),selector) }
            XCTAssertFalse(SyncService.shared.isBusy,"Traversal must not submit \(selector)")
        }
    }

    func testSettingsSftpNewTabAndSSHIncludeEveryVisibleInputInTheirTabLoop() throws {
        var host = HostRec(id:"");host.address = "example.invalid";host.user = "";host.auth = "ask"
        let ssh = SSHOnboardingPage(host:host,persistence:QuickSSHHostStore(vault:nil))
        defer { ssh.invalidate() }
        let pages: [NSView] = [AppearancePanel(),SftpView(),NewTabPage(),ssh]
        for page in pages {
            let window = FormWindow(contentRect:NSRect(x:0,y:0,width:1000,height:800),styleMask:.titled,backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false;defer { window.close() }
            window.contentView = page;window.makeKeyAndOrderFront(nil)
            for _ in 0..<5 { page.layoutSubtreeIfNeeded() }
            let inputs = descendants(page).compactMap { $0 as? NSTextField }
                .filter { $0.isEditable && $0.isEnabled && !$0.isHiddenOrHasHiddenAncestor }
            let first = try XCTUnwrap(inputs.first,"Expected inputs in \(type(of:page))")
            XCTAssertTrue(window.makeFirstResponder(first))
            var reached = Set<ObjectIdentifier>()
            for _ in 0...descendants(page).count {
                for field in inputs where focused(field,in:window) { reached.insert(ObjectIdentifier(field)) }
                guard FormKeyboardNavigation.handle(try event(in:window),in:window) else {
                    XCTFail("Tab stopped in \(type(of:page)) at \(String(describing:window.firstResponder))");break
                }
                if focused(first,in:window) { break }
            }
            XCTAssertEqual(reached,Set(inputs.map(ObjectIdentifier.init)),"All visible inputs in \(type(of:page)) must be reachable")
        }
    }

    func testCustomHostSortSelectParticipatesWithoutChangingItsSelection() throws {
        let window = FormWindow(contentRect:NSRect(x:0,y:0,width:450,height:300),styleMask:.titled,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;defer { window.close() }
        let first = NSTextField(string:"first"),last = NSTextField(string:"last")
        first.frame = NSRect(x:20,y:230,width:150,height:20)
        last.frame = NSRect(x:20,y:160,width:150,height:20)
        let sort = SortSel(frame:NSRect(x:200,y:225,width:160,height:30))
        sort.items = ["Name","Protocol"];sort.selected = 1
        var picks = 0;sort.onPick = { _ in picks += 1 }
        [first,sort,last].forEach { window.contentView!.addSubview($0) }
        window.makeKeyAndOrderFront(nil);XCTAssertTrue(window.makeFirstResponder(first))
        try tab(in:window);XCTAssertTrue(window.firstResponder === sort)
        try tab(in:window);XCTAssertTrue(focused(last,in:window))
        try tab(in:window,backwards:true);XCTAssertTrue(window.firstResponder === sort)
        try tab(in:window,backwards:true);XCTAssertTrue(focused(first,in:window))
        XCTAssertEqual(sort.selected,1);XCTAssertEqual(picks,0)
    }
}
